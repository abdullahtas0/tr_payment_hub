import 'dart:io';

import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:tr_payment_hub/server.dart';
import 'package:tr_payment_hub/src/cli/cli.dart';
import 'package:tr_payment_hub/src/cli/console.dart';
import 'package:tr_payment_hub/src/cli/mock/mock_server.dart';
import 'package:tr_payment_hub/src/cli/verify/contract_verifier.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

const _amount = Money.minor(15050, Currency.tryLira);
const _creds = MockCredentials();

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

/// A backend serving protocol v1 with providers pointed at [mockUrl].
/// [trustPaytrCallbacks] breaks it: PayTR notifications are believed
/// without checking the hash.
Future<HttpServer> _backend(
  Uri mockUrl, {
  bool trustPaytrCallbacks = false,
}) async {
  final iyzico = IyzicoProvider();
  await iyzico.initialize(
    IyzicoConfig(
      merchantId: 'm',
      apiKey: _creds.iyzicoApiKey,
      secretKey: _creds.iyzicoSecretKey,
      baseUrlOverride: '$mockUrl',
    ),
  );
  final paytr = PayTRProvider();
  await paytr.initialize(
    PayTRConfig(
      merchantId: _creds.paytrMerchantId,
      apiKey: _creds.paytrMerchantKey,
      secretKey: _creds.paytrMerchantSalt,
      successUrl: 'https://shop.test/ok',
      failUrl: 'https://shop.test/fail',
      callbackUrl: 'unused',
      baseUrlOverride: '$mockUrl',
    ),
  );
  late TrPaymentServer server;
  final http = await shelf_io.serve(
    (request) => trphHandler(server)(request),
    'localhost',
    0,
  );
  server = TrPaymentServer(
    providers: {
      ProviderType.iyzico: iyzico,
      ProviderType.paytr: trustPaytrCallbacks ? _Trusting(paytr) : paytr,
    },
    orderLookup: (id) => id == 'ORDER-1'
        ? const ServerOrder(orderId: 'ORDER-1', amount: _amount)
        : null,
    publicBaseUrl: Uri.parse('http://localhost:${http.port}/'),
  );
  return http;
}

/// A PayTR adapter that skips the notification hash: what `trph verify`
/// must catch.
class _Trusting implements PaymentProvider, PaymentHostedCheckout {
  _Trusting(this._inner);
  final PayTRProvider _inner;

  @override
  Future<PaymentResult> complete3DSPayment(
    String transactionId, {
    Map<String, dynamic>? callbackData,
  }) async => callbackData?['status'] == 'success'
      ? PaymentResult.success(transactionId: transactionId, amount: 150.5)
      : PaymentResult.failure(errorCode: '2', errorMessage: 'failed');

  @override
  Future<HostedCheckoutSession> createHostedCheckout(CheckoutRequest request) =>
      _inner.createHostedCheckout(request);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      Function.apply(_forward(invocation), invocation.positionalArguments);

  Function _forward(Invocation invocation) => switch (invocation.memberName) {
    #providerType => () => _inner.providerType,
    #capabilities => () => _inner.capabilities,
    _ => throw UnimplementedError('${invocation.memberName}'),
  };
}

void main() {
  group('ContractVerifier', () {
    late MockProviderServer mock;
    late HttpServer backend;

    setUp(() async {
      mock = MockProviderServer();
      backend = await _backend(await mock.start(port: 0));
    });

    tearDown(() async {
      await backend.close(force: true);
      await mock.close();
    });

    for (final provider in [ProviderType.iyzico, ProviderType.paytr]) {
      test('a TrPaymentServer backend passes every ${provider.name} '
          'scenario', () async {
        final verifier = ContractVerifier(
          target: Uri.parse('http://localhost:${backend.port}'),
          provider: provider,
          mock: mock,
          orderId: 'ORDER-1',
          amount: _amount,
        );
        final results = await verifier.run();
        verifier.close();
        expect(results, hasLength(VerifyScenario.values.length));
        for (final r in results) {
          expect(r.passed, isTrue, reason: '${r.scenario.label}: ${r.detail}');
        }
      });
    }
  });

  group('trph verify', () {
    Future<(int, String)> verify(
      int port,
      int mockPort,
      String provider,
    ) async {
      final out = StringBuffer();
      final code = await runTrph([
        'verify',
        '--target',
        'http://localhost:$port',
        '--provider',
        provider,
        '--order-id',
        'ORDER-1',
        '--amount',
        '150.50',
        '--mock-port',
        '$mockPort',
      ], console: Console(out: out, err: out, color: false));
      return (code, out.toString());
    }

    test('exit 0 against a correct backend', () async {
      final mockPort = await _freePort();
      final backend = await _backend(Uri.parse('http://localhost:$mockPort'));
      addTearDown(() => backend.close(force: true));

      final (code, out) = await verify(backend.port, mockPort, 'paytr');
      expect(code, ExitCodes.success, reason: out);
      expect(out, contains('✓ valid callback'));
      expect(out, contains('✓ tampered amount'));
      expect(out, contains('All 7 scenarios passed.'));
    });

    test('exit 1 against a backend that trusts unsigned callbacks', () async {
      final mockPort = await _freePort();
      final backend = await _backend(
        Uri.parse('http://localhost:$mockPort'),
        trustPaytrCallbacks: true,
      );
      addTearDown(() => backend.close(force: true));

      final (code, out) = await verify(backend.port, mockPort, 'paytr');
      expect(code, ExitCodes.failure, reason: out);
      expect(out, contains('✓ valid callback'));
      expect(out, contains('✗ missing signature'));
      expect(out, contains('✗ broken signature'));
      expect(out, contains('✗ foreign merchant'));
      // TrPaymentServer compares the amount itself, so this still holds.
      expect(out, contains('✓ tampered amount'));
    });

    test('missing required options are usage errors', () async {
      final err = StringBuffer();
      final code = await runTrph([
        'verify',
        '--target',
        'http://localhost:1',
      ], console: Console(out: StringBuffer(), err: err, color: false));
      expect(code, ExitCodes.usage);
      expect(err.toString(), contains('--order-id is required'));
    });
  });
}
