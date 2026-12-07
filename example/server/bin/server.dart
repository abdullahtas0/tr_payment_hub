// Reference merchant backend. Configure it with environment variables
// (or a .env file loaded by your process manager):
//
//   TRPH_PUBLIC_BASE_URL   public URL of this server, e.g. https://api.shop.com/
//   TRPH_WEBHOOK_SECRET    at least 32 random bytes
//   TRPH_SANDBOX           true (default) or false
//   TRPH_IYZICO_API_KEY, TRPH_IYZICO_SECRET_KEY
//   TRPH_PAYTR_MERCHANT_ID, TRPH_PAYTR_MERCHANT_KEY, TRPH_PAYTR_MERCHANT_SALT
//   TRPH_RETURN_URL        where the hosted page sends the customer back
//   TRPH_BASE_URL_OVERRIDE send provider calls to `trph mock` instead
//   PORT                   default 8080
//
// Try it without provider accounts:
//
//   dart run tr_payment_hub:trph mock \
//       --paytr-callback-url http://localhost:8080/pay/v1/providers/paytr/callback
//   TRPH_BASE_URL_OVERRIDE=http://localhost:8787 \
//   TRPH_IYZICO_API_KEY=mock-iyzico-api-key \
//   TRPH_IYZICO_SECRET_KEY=mock-iyzico-secret-key \
//   TRPH_WEBHOOK_SECRET=$(openssl rand -hex 32) dart run bin/server.dart

import 'dart:io';

import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:tr_payment_hub/tr_payment_hub.dart';
import 'package:trph_example_server/shop.dart';

Future<void> main() async {
  final env = Platform.environment;
  String? get(String key) {
    final v = env[key]?.trim();
    return v == null || v.isEmpty ? null : v;
  }

  final port = int.parse(get('PORT') ?? '8080');
  final publicBaseUrl = Uri.parse(
    get('TRPH_PUBLIC_BASE_URL') ?? 'http://localhost:$port/',
  );
  final secret = get('TRPH_WEBHOOK_SECRET');
  if (secret == null || secret.length < 32) {
    stderr.writeln('TRPH_WEBHOOK_SECRET must be at least 32 characters.');
    exitCode = 64;
    return;
  }
  final sandbox = get('TRPH_SANDBOX') != 'false';
  final override = get('TRPH_BASE_URL_OVERRIDE');
  final returnUrl = get('TRPH_RETURN_URL') ?? '${publicBaseUrl}return';

  final providers = <ProviderType, PaymentProvider>{};
  final iyzicoKey = get('TRPH_IYZICO_API_KEY');
  final iyzicoSecret = get('TRPH_IYZICO_SECRET_KEY');
  if (iyzicoKey != null && iyzicoSecret != null) {
    final iyzico = IyzicoProvider();
    await iyzico.initialize(
      IyzicoConfig(
        merchantId: 'shop',
        apiKey: iyzicoKey,
        secretKey: iyzicoSecret,
        isSandbox: sandbox,
        baseUrlOverride: override,
      ),
    );
    providers[ProviderType.iyzico] = iyzico;
  }
  final paytrId = get('TRPH_PAYTR_MERCHANT_ID');
  final paytrKey = get('TRPH_PAYTR_MERCHANT_KEY');
  final paytrSalt = get('TRPH_PAYTR_MERCHANT_SALT');
  if (paytrId != null && paytrKey != null && paytrSalt != null) {
    final paytr = PayTRProvider();
    await paytr.initialize(
      PayTRConfig(
        merchantId: paytrId,
        apiKey: paytrKey,
        secretKey: paytrSalt,
        successUrl: '$returnUrl?result=ok',
        failUrl: '$returnUrl?result=fail',
        callbackUrl: '${publicBaseUrl}pay/v1/providers/paytr/callback',
        isSandbox: sandbox,
        baseUrlOverride: override,
      ),
    );
    providers[ProviderType.paytr] = paytr;
  }
  if (providers.isEmpty) {
    stderr.writeln('Configure iyzico and/or PayTR credentials.');
    exitCode = 64;
    return;
  }

  final shop = Shop(
    providers: providers,
    publicBaseUrl: publicBaseUrl,
    webhookSecret: secret,
  );
  final server = await shelf_io.serve(
    shop.handler,
    InternetAddress.anyIPv4,
    port,
  );
  stdout.writeln(
    'Shop on http://localhost:${server.port}/ '
    '(${providers.keys.map((p) => p.name).join(', ')}'
    '${override != null ? ', mock: $override' : ''})',
  );
}
