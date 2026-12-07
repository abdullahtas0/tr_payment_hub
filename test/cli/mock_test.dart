import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:tr_payment_hub/server.dart';
import 'package:tr_payment_hub/src/cli/cli.dart';
import 'package:tr_payment_hub/src/cli/console.dart';
import 'package:tr_payment_hub/src/cli/mock/mock_server.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

const _amount = Money.minor(15050, Currency.tryLira);
const _creds = MockCredentials();

/// A merchant backend (TrPaymentServer over HTTP) wired to the emulator.
class _Shop {
  _Shop._(this.mock, this.server, this._http, this.webhooks);

  final MockProviderServer mock;
  final TrPaymentServer server;
  final HttpServer _http;
  final List<WebhookEvent> webhooks;
  final client = http.Client();

  static Future<_Shop> start(MockScenario scenario) async {
    final mock = MockProviderServer(scenario: scenario);
    final mockUrl = await mock.start(port: 0);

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

    final webhooks = <WebhookEvent>[];
    late TrPaymentServer server;
    final http = await shelf_io.serve(
      (request) => trphHandler(server)(request),
      'localhost',
      0,
    );
    server = TrPaymentServer(
      providers: {ProviderType.iyzico: iyzico, ProviderType.paytr: paytr},
      orderLookup: (id) => ServerOrder(orderId: id, amount: _amount),
      publicBaseUrl: Uri.parse('http://localhost:${http.port}/'),
      webhooks: _Recorder(webhooks),
    );
    mock.paytrCallbackUrl = server.callbackUrl(ProviderType.paytr);
    return _Shop._(mock, server, http, webhooks);
  }

  Future<CheckoutSession> checkout(ProviderType provider) =>
      server.createSession(
        CreateSessionRequest(
          orderId: 'ORDER-${provider.name}',
          amount: _amount,
          buyer: FakeBuyerInfo.standard(),
          basket: const [
            BasketItem(
              id: 'I1',
              name: 'Kitap',
              category: 'Books',
              unitPrice: _amount,
              itemType: ItemType.physical,
            ),
          ],
          returnUrl: 'https://shop.test/return',
          idempotencyKey: 'key-${provider.name}',
          providerHint: provider,
        ),
      );

  /// Opens the hosted page like a browser and submits the form.
  Future<http.Response> pay(
    CheckoutSession session, {
    String action = 'approve',
    String card = '4242424242424242',
  }) async {
    var page = Uri.parse(session.nextAction.url!);
    var response = await _get(page);
    while (response.isRedirect) {
      page = page.resolve(response.headers['location']!);
      response = await _get(page);
    }
    expect(response.statusCode, 200);
    expect(response.body, contains('3DS onayla'));
    final token = RegExp(
      'name="token" value="([^"]+)"',
    ).firstMatch(response.body)!.group(1)!;
    final submit = http.Request('POST', page.resolve('/mock/complete'))
      ..followRedirects = false
      ..bodyFields = {'token': token, 'card': card, 'action': action};
    return http.Response.fromStream(await client.send(submit));
  }

  Future<http.Response> _get(Uri url) async {
    final request = http.Request('GET', url)..followRedirects = false;
    return http.Response.fromStream(await client.send(request));
  }

  Future<void> close() async {
    client.close();
    await _http.close(force: true);
    await mock.close();
  }
}

class _Recorder implements WebhookSender {
  _Recorder(this.events);
  final List<WebhookEvent> events;

  @override
  Future<void> send(WebhookEvent event) async => events.add(event);
}

void main() {
  late _Shop shop;

  Future<void> open(MockScenario scenario) async =>
      shop = await _Shop.start(scenario);

  tearDown(() => shop.close());

  for (final provider in [ProviderType.iyzico, ProviderType.paytr]) {
    group(provider.name, () {
      test('a successful payment makes the session succeeded', () async {
        await open(MockScenario.success);
        final session = await shop.checkout(provider);
        expect(session.status, PaymentStatus.requiresAction);

        final browser = await shop.pay(session);
        expect(browser.statusCode, 303);
        expect(
          browser.headers['location'],
          provider == ProviderType.iyzico
              ? 'https://shop.test/return?session=${session.id}'
              : 'https://shop.test/ok',
        );

        final after = (await shop.server.getSession(session.id))!;
        expect(after.status, PaymentStatus.succeeded);
        expect(shop.webhooks.map((e) => e.type), [
          WebhookEventType.sessionSucceeded,
        ]);

        // Refunds go through the emulator too.
        final refunded = await shop.server.refund(
          session.id,
          const CreateRefundRequest(idempotencyKey: 'r1'),
        );
        expect(refunded.status, PaymentStatus.refunded);
      });

      test('insufficient funds fails with a canonical reason', () async {
        await open(MockScenario.insufficientFunds);
        final session = await shop.checkout(provider);
        await shop.pay(session);
        final after = (await shop.server.getSession(session.id))!;
        expect(after.status, PaymentStatus.failed);
        expect(after.failureCode, 'insufficient_funds');
      });

      test('the reject button fails 3D Secure', () async {
        await open(MockScenario.success);
        final session = await shop.checkout(provider);
        await shop.pay(session, action: 'reject');
        expect(
          (await shop.server.getSession(session.id))!.status,
          PaymentStatus.failed,
        );
      });

      test('a duplicate callback sends one webhook', () async {
        await open(MockScenario.duplicateCallback);
        final session = await shop.checkout(provider);
        await shop.pay(session);
        expect(
          (await shop.server.getSession(session.id))!.status,
          PaymentStatus.succeeded,
        );
        expect(shop.webhooks, hasLength(1));
      });

      test('out-of-order callbacks keep the final state', () async {
        await open(MockScenario.outOfOrder);
        final session = await shop.checkout(provider);
        await shop.pay(session);
        expect(
          (await shop.server.getSession(session.id))!.status,
          PaymentStatus.succeeded,
        );
        expect(shop.webhooks, hasLength(1));
      });

      test('a provider timeout is resolved later', () async {
        await open(MockScenario.timeout);
        final session = await shop.checkout(provider);
        await shop.pay(session);
        final first = (await shop.server.getSession(session.id))!;
        expect(
          first.status,
          provider == ProviderType.iyzico
              // The signed retrieve timed out: outcome unknown.
              ? PaymentStatus.unknown
              // No notification arrived yet.
              : PaymentStatus.requiresAction,
        );
        if (provider == ProviderType.paytr) {
          // The first status query times out too.
          expect(
            (await shop.server.resolve(session.id)).status,
            PaymentStatus.requiresAction,
          );
        }
        expect(
          (await shop.server.resolve(session.id)).status,
          PaymentStatus.succeeded,
        );
      });
    });
  }

  test('forged iyzico requests are refused', () async {
    await open(MockScenario.success);
    final forged = IyzicoProvider();
    await forged.initialize(
      IyzicoConfig(
        merchantId: 'm',
        apiKey: _creds.iyzicoApiKey,
        secretKey: 'wrong-secret',
        baseUrlOverride: '${shop.mock.baseUrl}',
      ),
    );
    await expectLater(
      forged.getPaymentStatus('1'),
      throwsA(isA<PaymentException>()),
    );
    forged.dispose();
  });

  test('trph mock cards lists the test cards', () async {
    shop = await _Shop.start(MockScenario.success);
    final out = StringBuffer();
    final code = await runTrph([
      'mock',
      'cards',
    ], console: Console(out: out, err: StringBuffer(), color: false));
    expect(code, ExitCodes.success);
    for (final card in mockCards) {
      expect(out.toString(), contains(card.number));
    }
  });
}
