import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tr_payment_hub/server.dart';
import 'package:tr_payment_hub/src/providers/iyzico/iyzico_auth.dart';
import 'package:tr_payment_hub/src/providers/iyzico/iyzico_mapper.dart';
import 'package:tr_payment_hub/src/providers/paytr/paytr_auth.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

const _paytrConfig = PayTRConfig(
  merchantId: '123456',
  apiKey: 'test-merchant-key',
  secretKey: 'test-merchant-salt',
  successUrl: 'https://shop.test/ok',
  failUrl: 'https://shop.test/fail',
  callbackUrl: 'https://shop.test/cb',
);
final _paytrAuth = PayTRAuth(
  merchantId: '123456',
  merchantKey: 'test-merchant-key',
  merchantSalt: 'test-merchant-salt',
);

const _iyzicoSecret = 'server-test-secret';
const _iyzicoConfig = IyzicoConfig(
  merchantId: 'm',
  apiKey: 'a',
  secretKey: _iyzicoSecret,
);
final _iyzicoAuth = IyzicoAuth(apiKey: 'a', secretKey: _iyzicoSecret);

const _amount = Money.minor(15050, Currency.tryLira);
const _basket = [
  BasketItem(
    id: 'I1',
    name: 'Kitap',
    category: 'Books',
    unitPrice: Money.minor(5025, Currency.tryLira),
    itemType: ItemType.physical,
    quantity: 2,
  ),
  BasketItem(
    id: 'I2',
    name: 'Kalem',
    category: 'Office',
    unitPrice: Money.minor(5000, Currency.tryLira),
    itemType: ItemType.physical,
  ),
];

CreateSessionRequest _request({
  String orderId = 'ORDER-1',
  Money amount = _amount,
  String key = 'idem-1',
  ProviderType? provider,
}) => CreateSessionRequest(
  orderId: orderId,
  amount: amount,
  buyer: FakeBuyerInfo.standard(),
  basket: _basket,
  returnUrl: 'https://shop.test/return',
  idempotencyKey: key,
  providerHint: provider,
);

Map<String, String> _paytrCallback(
  String oid, {
  String status = 'success',
  String amount = '15050',
  String? hash,
}) => {
  'merchant_oid': oid,
  'status': status,
  'total_amount': amount,
  'payment_amount': amount,
  'hash':
      hash ??
      _paytrAuth.calculateCallbackHash(
        merchantOid: oid,
        status: status,
        totalAmount: amount,
      ),
};

Map<String, dynamic> _signed(
  Map<String, dynamic> response,
  List<String> Function(Map<String, dynamic>) params,
) => {
  ...response,
  'signature': _iyzicoAuth.calculateResponseSignature(params(response)),
};

void main() {
  late _PaytrClient paytrClient;
  late _IyzicoClient iyzicoClient;
  late PayTRProvider paytr;
  late IyzicoProvider iyzico;
  late _Webhooks webhooks;
  late TrPaymentServer server;

  setUp(() async {
    paytrClient = _PaytrClient()
      ..responses['/odeme/api/get-token'] = '{"status":"success","token":"t1"}';
    iyzicoClient = _IyzicoClient();
    paytr = PayTRProvider(networkClient: paytrClient);
    iyzico = IyzicoProvider(networkClient: iyzicoClient);
    await paytr.initialize(_paytrConfig);
    await iyzico.initialize(_iyzicoConfig);
    webhooks = _Webhooks();
    server = TrPaymentServer(
      providers: {ProviderType.paytr: paytr, ProviderType.iyzico: iyzico},
      orderLookup: (id) => id == 'ORDER-1'
          ? const ServerOrder(orderId: 'ORDER-1', amount: _amount)
          : null,
      publicBaseUrl: Uri.parse('https://api.shop.test/pay/'),
      webhooks: webhooks,
    );
  });

  tearDown(() {
    paytr.dispose();
    iyzico.dispose();
  });

  void scriptIyzicoInit() {
    iyzicoClient
            .handlers['/payment/iyzipos/checkoutform/initialize/auth/ecom'] =
        (body) => _signed({
          'status': 'success',
          'conversationId': body['conversationId'],
          'token': 'cf-token',
          'paymentPageUrl': 'https://sandbox-cpp.iyzipay.com?token=cf-token',
        }, IyzicoMapper.checkoutInitSignatureParams);
  }

  void scriptIyzicoRetrieve({String status = 'SUCCESS', num price = 150.5}) {
    iyzicoClient.handlers['/payment/iyzipos/checkoutform/auth/ecom/detail'] =
        (body) => _signed({
          'status': 'success',
          'paymentStatus': status,
          'paymentId': '22416035',
          'currency': 'TRY',
          'basketId': 'x',
          'conversationId': body['conversationId'],
          'price': price,
          'paidPrice': price,
          'token': 'cf-token',
        }, IyzicoMapper.checkoutRetrieveSignatureParams);
  }

  group('createSession', () {
    test('returns the PayTR hosted URL with a server-side amount', () async {
      final session = await server.createSession(_request());
      expect(session.status, PaymentStatus.requiresAction);
      expect(session.provider, ProviderType.paytr);
      expect(session.amount, _amount);
      expect(session.nextAction.url, 'https://www.paytr.com/odeme/guvenli/t1');
      final fields = paytrClient.fields['/odeme/api/get-token']!;
      expect(fields['payment_amount'], '15050');
      expect(fields['merchant_oid'], session.id);
      expect(
        fields['merchant_ok_url'] ?? fields['merchant_fail_url'],
        isNotNull,
      );
    });

    test('returns the iyzico hosted URL for an iyzico hint', () async {
      scriptIyzicoInit();
      final session = await server.createSession(
        _request(provider: ProviderType.iyzico),
      );
      expect(session.provider, ProviderType.iyzico);
      expect(
        session.nextAction.url,
        'https://sandbox-cpp.iyzipay.com?token=cf-token',
      );
      expect(
        iyzicoClient.bodies.single['callbackUrl'],
        'https://api.shop.test/pay/v1/providers/iyzico/callback',
      );
    });

    test('the same idempotency key returns the same session', () async {
      final a = await server.createSession(_request());
      final b = await server.createSession(_request());
      expect(b.id, a.id);
      expect(paytrClient.calls, 1);
    });

    test('an idempotency key reused for another order is a conflict', () async {
      await server.createSession(_request());
      await expectLater(
        server.createSession(_request(orderId: 'ORDER-2')),
        throwsA(
          isA<TrServerException>().having(
            (e) => e.code,
            'code',
            'idempotency_conflict',
          ),
        ),
      );
    });

    test('a client amount that differs from the order is rejected', () {
      expect(
        server.createSession(
          _request(amount: const Money.minor(1, Currency.tryLira)),
        ),
        throwsA(
          isA<TrServerException>()
              .having((e) => e.statusCode, 'status', 409)
              .having((e) => e.code, 'code', 'amount_mismatch'),
        ),
      );
    });

    test('an unknown order is 404', () {
      expect(
        server.createSession(_request(orderId: 'NOPE', key: 'k2')),
        throwsA(isA<TrServerException>().having((e) => e.statusCode, 's', 404)),
      );
    });
  });

  group('PayTR callback', () {
    test('a verified callback succeeds once with one webhook', () async {
      final session = await server.createSession(_request());
      final outcome = await server.handleCallback(
        ProviderType.paytr,
        _paytrCallback(session.id),
      );
      expect(outcome.session.status, PaymentStatus.succeeded);
      expect(outcome.redirectTo, isNull);
      expect(webhooks.events, hasLength(1));
      expect(webhooks.events.single.type, WebhookEventType.sessionSucceeded);
      expect(webhooks.events.single.data.id, session.id);
    });

    test('a duplicate callback changes nothing and sends no webhook', () async {
      final session = await server.createSession(_request());
      final fields = _paytrCallback(session.id);
      await server.handleCallback(ProviderType.paytr, fields);
      final again = await server.handleCallback(ProviderType.paytr, fields);
      expect(again.session.status, PaymentStatus.succeeded);
      expect(webhooks.events, hasLength(1));
    });

    test('concurrent duplicate callbacks send one webhook', () async {
      final session = await server.createSession(_request());
      final fields = _paytrCallback(session.id);
      await Future.wait([
        server.handleCallback(ProviderType.paytr, fields),
        server.handleCallback(ProviderType.paytr, fields),
      ]);
      expect(webhooks.events, hasLength(1));
    });

    test('a forged callback is rejected and changes nothing', () async {
      final session = await server.createSession(_request());
      await expectLater(
        server.handleCallback(
          ProviderType.paytr,
          _paytrCallback(session.id, hash: 'Zm9yZ2Vk'),
        ),
        throwsA(isA<TrServerException>().having((e) => e.statusCode, 's', 400)),
      );
      expect(
        (await server.getSession(session.id))!.status,
        PaymentStatus.requiresAction,
      );
      expect(webhooks.events, isEmpty);
    });

    test('a validly signed callback for another amount is rejected', () async {
      final session = await server.createSession(_request());
      await expectLater(
        server.handleCallback(
          ProviderType.paytr,
          _paytrCallback(session.id, amount: '100'),
        ),
        throwsA(
          isA<TrServerException>().having(
            (e) => e.code,
            'code',
            'amount_mismatch',
          ),
        ),
      );
      expect(
        (await server.getSession(session.id))!.status,
        PaymentStatus.requiresAction,
      );
      expect(webhooks.events, isEmpty);
    });

    test('a failed payment moves the session to failed', () async {
      final session = await server.createSession(_request());
      final outcome = await server.handleCallback(
        ProviderType.paytr,
        _paytrCallback(session.id, status: 'failed'),
      );
      expect(outcome.session.status, PaymentStatus.failed);
      expect(webhooks.events.single.type, WebhookEventType.sessionFailed);
    });

    test('a callback for an unknown order is rejected', () {
      expect(
        server.handleCallback(ProviderType.paytr, _paytrCallback('csnope')),
        throwsA(isA<TrServerException>()),
      );
    });
  });

  group('iyzico callback', () {
    test('retrieves the signed result and redirects to returnUrl', () async {
      scriptIyzicoInit();
      final session = await server.createSession(
        _request(provider: ProviderType.iyzico),
      );
      scriptIyzicoRetrieve();
      final outcome = await server.handleCallback(ProviderType.iyzico, {
        'token': 'cf-token',
      });
      expect(outcome.session.status, PaymentStatus.succeeded);
      expect(
        outcome.redirectTo,
        Uri.parse('https://shop.test/return?session=${session.id}'),
      );
      expect(webhooks.events, hasLength(1));
    });

    test('a charged amount that differs is rejected', () async {
      scriptIyzicoInit();
      final session = await server.createSession(
        _request(provider: ProviderType.iyzico),
      );
      scriptIyzicoRetrieve(price: 1);
      await expectLater(
        server.handleCallback(ProviderType.iyzico, {'token': 'cf-token'}),
        throwsA(
          isA<TrServerException>().having(
            (e) => e.code,
            'code',
            'amount_mismatch',
          ),
        ),
      );
      expect(
        (await server.getSession(session.id))!.status,
        PaymentStatus.requiresAction,
      );
    });

    test('a forged retrieve signature is rejected', () async {
      scriptIyzicoInit();
      final session = await server.createSession(
        _request(provider: ProviderType.iyzico),
      );
      iyzicoClient.handlers['/payment/iyzipos/checkoutform/auth/ecom/detail'] =
          (body) => {
            'status': 'success',
            'paymentStatus': 'SUCCESS',
            'paymentId': '1',
            'currency': 'TRY',
            'basketId': 'x',
            'conversationId': body['conversationId'],
            'price': 150.5,
            'paidPrice': 150.5,
            'token': 'cf-token',
            'signature': 'deadbeef',
          };
      await expectLater(
        server.handleCallback(ProviderType.iyzico, {'token': 'cf-token'}),
        throwsA(isA<TrServerException>()),
      );
      expect(
        (await server.getSession(session.id))!.status,
        PaymentStatus.requiresAction,
      );
      expect(webhooks.events, isEmpty);
    });

    test(
      'a network error makes the session unknown, resolve fixes it',
      () async {
        scriptIyzicoInit();
        final session = await server.createSession(
          _request(provider: ProviderType.iyzico),
        );
        iyzicoClient.failPaths.add(
          '/payment/iyzipos/checkoutform/auth/ecom/detail',
        );
        final outcome = await server.handleCallback(ProviderType.iyzico, {
          'token': 'cf-token',
        });
        expect(outcome.session.status, PaymentStatus.unknown);
        expect(webhooks.events.single.type, WebhookEventType.sessionUnknown);

        iyzicoClient.failPaths.clear();
        scriptIyzicoRetrieve();
        final resolved = await server.resolve(session.id);
        expect(resolved.status, PaymentStatus.succeeded);
        expect(webhooks.events.last.type, WebhookEventType.sessionSucceeded);
      },
    );
  });

  group('resolve', () {
    test('an unknown PayTR session queries the provider', () async {
      final session = await server.createSession(_request());
      final stored = (await server.store.byId(session.id))!
        ..session = session.copyWith(status: PaymentStatus.unknown);
      await server.store.save(stored);

      paytrClient.responses['/odeme/durum-sorgu'] =
          '{"status":"success","payment_amount":"150.50"}';
      final resolved = await server.resolve(session.id);
      expect(resolved.status, PaymentStatus.succeeded);
      expect(
        paytrClient.fields['/odeme/durum-sorgu']!['merchant_oid'],
        session.id,
      );
      expect(webhooks.events.single.type, WebhookEventType.sessionSucceeded);
    });

    test('a final session is not queried again', () async {
      final session = await server.createSession(_request());
      await server.handleCallback(
        ProviderType.paytr,
        _paytrCallback(session.id),
      );
      final calls = paytrClient.calls;
      await server.resolve(session.id);
      expect(paytrClient.calls, calls);
    });
  });

  group('refund', () {
    Future<CheckoutSession> paid() async {
      final session = await server.createSession(_request());
      await server.handleCallback(
        ProviderType.paytr,
        _paytrCallback(session.id),
      );
      paytrClient.responses['/odeme/iade'] =
          '{"status":"success","is_test":1,"merchant_oid":"${session.id}",'
          '"return_amount":"50.00"}';
      return session;
    }

    test('partial then full refund with idempotent keys', () async {
      final session = await paid();
      final partial = await server.refund(
        session.id,
        const CreateRefundRequest(
          idempotencyKey: 'r1',
          amount: Money.minor(5000, Currency.tryLira),
        ),
      );
      expect(partial.status, PaymentStatus.partiallyRefunded);
      expect(partial.refundedAmount, const Money.minor(5000, Currency.tryLira));
      expect(paytrClient.fields['/odeme/iade']!['return_amount'], '50.00');

      final repeated = await server.refund(
        session.id,
        const CreateRefundRequest(
          idempotencyKey: 'r1',
          amount: Money.minor(5000, Currency.tryLira),
        ),
      );
      expect(repeated.refundedAmount, partial.refundedAmount);

      final full = await server.refund(
        session.id,
        const CreateRefundRequest(idempotencyKey: 'r2'),
      );
      expect(full.status, PaymentStatus.refunded);
      expect(full.refundedAmount, _amount);
      expect(webhooks.events.map((e) => e.type), [
        WebhookEventType.sessionSucceeded,
        WebhookEventType.sessionRefunded,
        WebhookEventType.sessionRefunded,
      ]);
    });

    test('an unpaid session cannot be refunded', () async {
      final session = await server.createSession(_request());
      expect(
        server.refund(
          session.id,
          const CreateRefundRequest(idempotencyKey: 'x'),
        ),
        throwsA(isA<TrServerException>().having((e) => e.statusCode, 's', 409)),
      );
    });

    test('more than the remaining amount is rejected', () async {
      final session = await paid();
      expect(
        server.refund(
          session.id,
          const CreateRefundRequest(
            idempotencyKey: 'x',
            amount: Money.minor(99999, Currency.tryLira),
          ),
        ),
        throwsA(
          isA<TrServerException>().having((e) => e.code, 'c', 'invalid_amount'),
        ),
      );
    });
  });

  group('trphHandler', () {
    late Handler handler;
    setUp(() => handler = trphHandler(server));

    Request req(String method, String path, {String? body, String? type}) =>
        Request(
          method,
          Uri.parse('https://api.shop.test/pay/$path'),
          handlerPath: '/pay/',
          body: body,
          headers: {'content-type': ?type},
        );

    test('POST /v1/sessions and GET /v1/sessions/{id}', () async {
      final created = await handler(
        req(
          'POST',
          'v1/sessions',
          body: jsonEncode(_request().toJson()),
          type: 'application/json',
        ),
      );
      expect(created.statusCode, 200);
      final json =
          jsonDecode(await created.readAsString()) as Map<String, dynamic>;
      expect(json['status'], 'requiresAction');

      final fetched = await handler(req('GET', 'v1/sessions/${json['id']}'));
      expect(fetched.statusCode, 200);
      expect(
        (jsonDecode(await fetched.readAsString()) as Map)['id'],
        json['id'],
      );
    });

    test('PayTR callback answers the text OK', () async {
      final session = await server.createSession(_request());
      final response = await handler(
        req(
          'POST',
          'v1/providers/paytr/callback',
          body: Uri(queryParameters: _paytrCallback(session.id)).query,
          type: 'application/x-www-form-urlencoded',
        ),
      );
      expect(response.statusCode, 200);
      expect(await response.readAsString(), 'OK');
    });

    test('a forged PayTR callback is 400', () async {
      final session = await server.createSession(_request());
      final response = await handler(
        req(
          'POST',
          'v1/providers/paytr/callback',
          body: Uri(
            queryParameters: _paytrCallback(session.id, hash: 'x'),
          ).query,
        ),
      );
      expect(response.statusCode, 400);
    });

    test('iyzico callback redirects with 303', () async {
      scriptIyzicoInit();
      await server.createSession(_request(provider: ProviderType.iyzico));
      scriptIyzicoRetrieve();
      final response = await handler(
        req('POST', 'v1/providers/iyzico/callback', body: 'token=cf-token'),
      );
      expect(response.statusCode, 303);
      expect(response.headers['location'], startsWith('https://shop.test/'));
    });

    test('errors are protocol JSON', () async {
      final missing = await handler(req('GET', 'v1/sessions/nope'));
      expect(missing.statusCode, 404);
      expect(
        ((jsonDecode(await missing.readAsString()) as Map)['error']
            as Map)['code'],
        'session_not_found',
      );
      final bad = await handler(req('POST', 'v1/sessions', body: '{'));
      expect(bad.statusCode, 400);
      final wrong = await handler(req('POST', 'v1/sessions', body: '{"a":1}'));
      expect(wrong.statusCode, 400);
    });

    test('authorize guards client routes but not callbacks', () async {
      final guarded = trphHandler(server, authorize: (_) => false);
      expect((await guarded(req('GET', 'v1/capabilities'))).statusCode, 401);
      final session = await server.createSession(_request());
      final cb = await guarded(
        req(
          'POST',
          'v1/providers/paytr/callback',
          body: Uri(queryParameters: _paytrCallback(session.id)).query,
        ),
      );
      expect(cb.statusCode, 200);
    });

    test('GET /v1/capabilities lists the providers', () async {
      final response = await handler(req('GET', 'v1/capabilities'));
      final json =
          jsonDecode(await response.readAsString()) as Map<String, dynamic>;
      expect((json['providers'] as Map).keys, containsAll(['paytr', 'iyzico']));
    });
  });
}

class _Webhooks implements WebhookSender {
  final events = <WebhookEvent>[];

  @override
  Future<void> send(WebhookEvent event) async => events.add(event);
}

class _PaytrClient implements NetworkClient {
  final responses = <String, String>{};
  final fields = <String, Map<String, String>>{};
  int calls = 0;

  @override
  Future<NetworkResponse> postForm(
    String url, {
    Map<String, String>? headers,
    Map<String, String>? fields,
    Duration? timeout,
  }) async {
    calls++;
    final path = Uri.parse(url).path;
    this.fields[path] = fields ?? {};
    final body = responses[path];
    if (body == null) throw StateError('no scripted response for $path');
    return NetworkResponse.success(body);
  }

  @override
  Future<NetworkResponse> get(
    String url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) => throw UnimplementedError();

  @override
  Future<NetworkResponse> post(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) => throw UnimplementedError();

  @override
  Future<NetworkResponse> put(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) => throw UnimplementedError();

  @override
  Future<NetworkResponse> delete(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) => throw UnimplementedError();

  @override
  void dispose() {}
}

class _IyzicoClient implements NetworkClient {
  final handlers =
      <String, Map<String, dynamic> Function(Map<String, dynamic>)>{};
  final failPaths = <String>{};
  final bodies = <Map<String, dynamic>>[];

  @override
  Future<NetworkResponse> post(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) async {
    final path = Uri.parse(url).path;
    if (failPaths.contains(path)) {
      throw const PaymentNetworkException(
        code: 'timeout',
        message: 'timed out',
        provider: ProviderType.iyzico,
      );
    }
    final decoded = jsonDecode(body as String) as Map<String, dynamic>;
    bodies.add(decoded);
    final handler = handlers[path];
    if (handler == null) throw StateError('no scripted response for $path');
    return NetworkResponse.success(jsonEncode(handler(decoded)));
  }

  @override
  Future<NetworkResponse> get(
    String url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) => throw UnimplementedError();

  @override
  Future<NetworkResponse> put(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) => throw UnimplementedError();

  @override
  Future<NetworkResponse> postForm(
    String url, {
    Map<String, String>? headers,
    Map<String, String>? fields,
    Duration? timeout,
  }) => throw UnimplementedError();

  @override
  Future<NetworkResponse> delete(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) => throw UnimplementedError();

  @override
  void dispose() {}
}
