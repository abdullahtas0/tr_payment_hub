// Hosted checkout end to end, without provider accounts:
//
//   dart run example/main.dart
//
// A local iyzico emulator (`trph mock`) plays the provider, TrPaymentServer
// plays your backend. Card data never reaches your code: the customer pays
// on the provider's page, and the result comes from a signed provider
// response, compared with the amount your server charged.
//
// A complete shop backend is in example/server, the Flutter app side
// (TrCheckout) in packages/tr_payment_hub_flutter/example.

import 'package:http/http.dart' as http;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:tr_payment_hub/mock.dart';
import 'package:tr_payment_hub/server.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

Future<void> main() async {
  // 1. The provider: a local emulator instead of sandbox-api.iyzipay.com.
  final mock = MockProviderServer();
  final mockUrl = await mock.start(port: 0);
  const creds = MockCredentials();
  final iyzico = IyzicoProvider();
  await iyzico.initialize(
    IyzicoConfig(
      merchantId: 'shop',
      apiKey: creds.iyzicoApiKey,
      secretKey: creds.iyzicoSecretKey,
      baseUrlOverride: '$mockUrl',
    ),
  );

  // 2. Your backend: the amount comes from your order, never from the app.
  const price = Money.minor(24650, Currency.tryLira);
  late TrPaymentServer payments;
  final backend = await shelf_io.serve(
    (request) => trphHandler(payments)(request),
    'localhost',
    0,
  );
  payments = TrPaymentServer(
    providers: {ProviderType.iyzico: iyzico},
    orderLookup: (id) => ServerOrder(orderId: id, amount: price),
    publicBaseUrl: Uri.parse('http://localhost:${backend.port}/'),
  );

  // 3. The app asks for a session and opens its hosted page.
  final session = await payments.createSession(
    CreateSessionRequest(
      orderId: 'ORDER-1001',
      amount: price,
      buyer: FakeBuyerInfo.standard(),
      basket: const [
        BasketItem(
          id: 'book',
          name: 'Kitap',
          category: 'Books',
          unitPrice: price,
          itemType: ItemType.physical,
        ),
      ],
      returnUrl: 'https://shop.example/return',
      idempotencyKey: 'checkout-ORDER-1001',
    ),
  );
  print('Session ${session.id}: ${session.status.name}');
  print('Hosted page: ${session.nextAction.url}');

  // 4. The customer approves 3D Secure on the (emulated) page.
  final page = Uri.parse(session.nextAction.url!);
  final token = page.queryParameters['token']!;
  final submit = http.Request('POST', page.resolve('/mock/complete'))
    // The page redirects the browser to your returnUrl; stop there.
    ..followRedirects = false
    ..bodyFields = {
      'token': token,
      'card': mockCards.first.number,
      'action': 'approve',
    };
  await (await submit.send()).stream.drain<void>();

  // 5. The backend verified the callback; the app reads the result.
  final paid = await payments.getSession(session.id);
  print('Session ${paid!.id}: ${paid.status.name}');

  iyzico.dispose();
  await backend.close();
  await mock.close();
}
