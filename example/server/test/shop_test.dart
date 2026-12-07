import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:tr_payment_hub/mock.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';
import 'package:trph_example_server/shop.dart';

const _secret = 'example-webhook-secret-0123456789abcdef';
const _creds = MockCredentials();

/// The shop wired to a running `trph mock`, both over real HTTP.
class _Running {
  _Running._(this.mock, this.shop, this.server);

  final MockProviderServer mock;
  final Shop shop;
  final HttpServer server;
  final client = http.Client();

  Uri get base => Uri.parse('http://localhost:${server.port}/');

  static Future<_Running> start() async {
    final mock = MockProviderServer();
    final mockUrl = await mock.start(port: 0);
    final iyzico = IyzicoProvider();
    await iyzico.initialize(
      IyzicoConfig(
        merchantId: 'shop',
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
        successUrl: 'https://shop.test/return?result=ok',
        failUrl: 'https://shop.test/return?result=fail',
        callbackUrl: 'unused',
        baseUrlOverride: '$mockUrl',
      ),
    );
    late Shop shop;
    final server = await shelf_io.serve(
      (request) => shop.handler(request),
      'localhost',
      0,
    );
    final publicBaseUrl = Uri.parse('http://localhost:${server.port}/');
    shop = Shop(
      providers: {ProviderType.iyzico: iyzico, ProviderType.paytr: paytr},
      publicBaseUrl: publicBaseUrl,
      webhookSecret: _secret,
    );
    mock.paytrCallbackUrl = publicBaseUrl.resolve(
      'pay/v1/providers/paytr/callback',
    );
    return _Running._(mock, shop, server);
  }

  Future<Map<String, dynamic>> post(String path, Object body) async {
    final response = await client.post(
      base.resolve(path),
      headers: {'content-type': 'application/json'},
      body: jsonEncode(body),
    );
    expect(
      response.statusCode,
      inInclusiveRange(200, 201),
      reason: response.body,
    );
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> get(String path) async =>
      jsonDecode((await client.get(base.resolve(path))).body)
          as Map<String, dynamic>;

  /// What the customer's browser does on the hosted page.
  Future<http.Response> pay(String pageUrl) async {
    var page = Uri.parse(pageUrl);
    var response = await _send(http.Request('GET', page));
    while (response.isRedirect) {
      page = page.resolve(response.headers['location']!);
      response = await _send(http.Request('GET', page));
    }
    final token = RegExp(
      'name="token" value="([^"]+)"',
    ).firstMatch(response.body)!.group(1)!;
    return _send(
      http.Request('POST', page.resolve('/mock/complete'))
        ..bodyFields = {
          'token': token,
          'card': mockCards.first.number,
          'action': 'approve',
        },
    );
  }

  Future<http.Response> _send(http.Request request) async {
    request.followRedirects = false;
    return http.Response.fromStream(await client.send(request));
  }

  Future<void> close() async {
    client.close();
    await server.close(force: true);
    await mock.close();
  }
}

void main() {
  late _Running app;

  setUp(() async => app = await _Running.start());
  tearDown(() => app.close());

  for (final provider in ['iyzico', 'paytr']) {
    test(
      'order -> $provider hosted checkout -> webhook marks it paid',
      () async {
        final order = await app.post('orders', {
          'items': [
            {'productId': 'book', 'quantity': 1},
            {'productId': 'pen', 'quantity': 2},
          ],
        });
        // 180.00 + 2 x 33.25, computed on the server.
        expect(order['amount'], {'minor': 24650, 'currency': 'TRY'});
        final id = order['orderId'] as String;

        final session = await app.post('orders/$id/checkout', {
          'provider': provider,
          'returnUrl': 'https://shop.test/return',
          'idempotencyKey': 'checkout-$id',
        });
        expect(session['status'], 'requiresAction');
        expect(await app.get('orders/$id'), containsPair('paid', false));

        final browser = await app.pay(
          (session['nextAction'] as Map)['url'] as String,
        );
        expect(browser.statusCode, 303);
        expect(
          browser.headers['location'],
          startsWith('https://shop.test/return'),
        );

        // The app reads the session; the order is paid by the webhook.
        final after = await app.get('pay/v1/sessions/${session['id']}');
        expect(after['status'], 'succeeded');
        expect(await app.get('orders/$id'), containsPair('paid', true));

        // A paid order cannot be checked out again.
        final again = await app.client.post(
          app.base.resolve('orders/$id/checkout'),
          body: jsonEncode({
            'returnUrl': 'https://shop.test/return',
            'idempotencyKey': 'again',
          }),
        );
        expect(again.statusCode, 409);
      },
    );
  }

  test('the app cannot set prices', () async {
    final order = await app.post('orders', {
      'items': [
        {'productId': 'book', 'quantity': 1, 'price': 1},
      ],
      'amount': {'minor': 1, 'currency': 'TRY'},
    });
    expect(order['amount'], {'minor': 18000, 'currency': 'TRY'});
  });

  test('a forged merchant webhook is rejected', () async {
    final order = await app.post('orders', {
      'items': [
        {'productId': 'pen', 'quantity': 1},
      ],
    });
    final body = jsonEncode({
      'id': 'evt1',
      'type': 'session.succeeded',
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'data': {'orderId': order['orderId']},
    });
    final response = await app.client.post(
      app.base.resolve('webhooks/trph'),
      headers: {
        WebhookSignature.header: WebhookSignature.sign(
          secret: 'not-the-secret',
          body: body,
          timestamp: DateTime.now(),
        ),
      },
      body: body,
    );
    expect(response.statusCode, 400);
    expect(
      await app.get('orders/${order['orderId']}'),
      containsPair('paid', false),
    );
  });

  for (final provider in [ProviderType.iyzico, ProviderType.paytr]) {
    test('trph verify passes against the example (${provider.name})', () async {
      final order = await app.post('orders', {
        'items': [
          {'productId': 'book', 'quantity': 1},
        ],
      });
      final verifier = ContractVerifier(
        target: app.base.resolve('pay/'),
        provider: provider,
        mock: app.mock,
        orderId: order['orderId'] as String,
        amount: const Money.minor(18000, Currency.tryLira),
      );
      final results = await verifier.run();
      verifier.close();
      for (final r in results) {
        expect(r.passed, isTrue, reason: '${r.scenario.label}: ${r.detail}');
      }
    });
  }
}
