import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tr_payment_hub/src/providers/iyzico/iyzico_auth.dart';
import 'package:tr_payment_hub/src/providers/iyzico/iyzico_mapper.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

const _secret = 'sandbox-kat-secret-key';
const _config = IyzicoConfig(merchantId: 'm', apiKey: 'a', secretKey: _secret);
final _auth = IyzicoAuth(apiKey: 'a', secretKey: _secret);

final _uuidV4 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

CheckoutRequest _checkout({String? callbackUrl = 'https://shop.test/cb'}) =>
    CheckoutRequest(
      orderId: 'ORDER-1',
      total: const Money.minor(15050, Currency.tryLira),
      buyer: FakeBuyerInfo.standard(),
      basketItems: const [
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
      ],
      callbackUrl: callbackUrl,
      maxInstallment: 3,
    );

/// Signs [response] like iyzico does for [params].
Map<String, dynamic> _signed(
  Map<String, dynamic> response,
  List<String> Function(Map<String, dynamic>) params,
) => {
  ...response,
  'signature': _auth.calculateResponseSignature(params(response)),
};

void main() {
  late _Recorder client;
  late IyzicoProvider provider;

  setUp(() async {
    client = _Recorder();
    provider = IyzicoProvider(networkClient: client);
    await provider.initialize(_config);
  });

  tearDown(() => provider.dispose());

  group('Checkout Form', () {
    test('initialize maps the request and verifies the signature', () async {
      client.next = (body) => _signed({
        'status': 'success',
        'conversationId': body['conversationId'],
        'token': 'cf-token',
        'paymentPageUrl': 'https://sandbox-cpp.iyzipay.com?token=cf-token',
      }, IyzicoMapper.checkoutInitSignatureParams);

      final session = await provider.createHostedCheckout(_checkout());
      expect(session.url, 'https://sandbox-cpp.iyzipay.com?token=cf-token');
      expect(session.token, 'cf-token');
      expect(session.provider, ProviderType.iyzico);

      final sent = client.bodies.single;
      expect(
        client.paths.single,
        '/payment/iyzipos/checkoutform/initialize/auth/ecom',
      );
      expect(sent['price'], '150.5');
      expect(sent['paidPrice'], '150.5');
      expect(sent['conversationId'], matches(_uuidV4));
      expect(sent['enabledInstallments'], [1, 2, 3]);
      expect(sent['callbackUrl'], 'https://shop.test/cb');
      // Basket item price is the line total.
      expect((sent['basketItems'] as List).map((i) => (i as Map)['price']), [
        '100.5',
        '50',
      ]);
      expect((sent['buyer'] as Map)['identityNumber'], '10000000146');
    });

    test('initialize rejects a forged signature', () async {
      client.next = (body) => {
        'status': 'success',
        'conversationId': body['conversationId'],
        'token': 'cf-token',
        'paymentPageUrl': 'https://x',
        'signature': 'deadbeef',
      };
      await expectLater(
        provider.createHostedCheckout(_checkout()),
        throwsA(isA<PaymentSecurityException>()),
      );
    });

    test('initialize needs a callbackUrl', () {
      expect(
        () => provider.createHostedCheckout(_checkout(callbackUrl: null)),
        throwsA(isA<ValidationException>()),
      );
    });

    test('retrieve verifies the signature and maps the result', () async {
      client.next = (body) => _signed({
        'status': 'success',
        'paymentStatus': 'SUCCESS',
        'paymentId': '22416035',
        'currency': 'TRY',
        'basketId': 'ORDER-1',
        'conversationId': body['conversationId'],
        'price': 150.5,
        'paidPrice': 150.5,
        'token': 'cf-token',
      }, IyzicoMapper.checkoutRetrieveSignatureParams);
      final result = await provider.retrieveHostedCheckout('cf-token');
      expect(result.isSuccess, isTrue);
      expect(result.transactionId, '22416035');
      expect(result.amount, 150.5);
    });

    test('retrieve of a failed payment is a failure result', () async {
      client.next = (body) => _signed({
        'status': 'success',
        'paymentStatus': 'FAILURE',
        'paymentId': '1',
        'currency': 'TRY',
        'basketId': 'ORDER-1',
        'conversationId': body['conversationId'],
        'price': 150.5,
        'paidPrice': 150.5,
        'token': 'cf-token',
        'errorCode': '10051',
        'errorMessage': 'Yetersiz bakiye',
      }, IyzicoMapper.checkoutRetrieveSignatureParams);
      final result = await provider.retrieveHostedCheckout('cf-token');
      expect(result.isSuccess, isFalse);
    });

    test('retrieve rejects a tampered amount', () async {
      client.next = (body) {
        final signed = _signed({
          'status': 'success',
          'paymentStatus': 'SUCCESS',
          'paymentId': '1',
          'currency': 'TRY',
          'basketId': 'ORDER-1',
          'conversationId': body['conversationId'],
          'price': 150.5,
          'paidPrice': 150.5,
          'token': 'cf-token',
        }, IyzicoMapper.checkoutRetrieveSignatureParams);
        return {...signed, 'paidPrice': 1.0};
      };
      await expectLater(
        provider.retrieveHostedCheckout('cf-token'),
        throwsA(isA<PaymentSecurityException>()),
      );
    });
  });

  group('payments', () {
    test('a non-3DS response without a signature fails closed', () async {
      client.next = (body) => {
        'status': 'success',
        'paymentId': '1',
        'price': 100,
        'paidPrice': 100,
        'currency': 'TRY',
        'basketId': body['basketId'],
        'conversationId': body['conversationId'],
      };
      await expectLater(
        provider.createPayment(FakePaymentRequest.simple()),
        throwsA(
          isA<PaymentException>().having(
            (e) => e.code,
            'code',
            'invalid_signature',
          ),
        ),
      );
    });

    test('a buyer without identity is rejected before any call', () async {
      final request = FakePaymentRequest.simple().copyWith(
        buyer: FakeBuyerInfo.minimal(),
      );
      await expectLater(
        provider.createPayment(request),
        throwsA(isA<ValidationException>()),
      );
      expect(client.paths, isEmpty);
    });

    test('status maps documented paymentStatus values', () async {
      Map<String, dynamic> detail(Map<String, dynamic> body, String status) =>
          _signed({
            'status': 'success',
            'paymentStatus': status,
            'fraudStatus': 1,
            'paymentId': '1',
            'currency': 'TRY',
            'basketId': 'B',
            'conversationId': body['conversationId'],
            'price': 10,
            'paidPrice': 10,
          }, IyzicoMapper.paymentSignatureParams);
      client.next = (b) => detail(b, 'SUCCESS');
      expect(await provider.getPaymentStatus('1'), PaymentStatus.succeeded);
      client.next = (b) => detail(b, 'FAILURE');
      expect(await provider.getPaymentStatus('1'), PaymentStatus.failed);
      client.next = (b) => detail(b, 'INIT_THREEDS');
      expect(
        await provider.getPaymentStatus('1'),
        PaymentStatus.requiresAction,
      );
      client.next = (b) => {
        'status': 'failure',
        'errorCode': '1001',
        'errorMessage': 'api bilgileri bulunamadı',
      };
      await expectLater(
        provider.getPaymentStatus('1'),
        throwsA(isA<PaymentProviderException>()),
      );
    });
  });

  group('refund and cancel', () {
    test('refund uses /v2/payment/refund with paymentId', () async {
      client.next = (body) => _signed({
        'status': 'success',
        'paymentId': body['paymentId'],
        'price': 10.5,
        'currency': 'TRY',
        'conversationId': body['conversationId'],
      }, IyzicoMapper.refundSignatureParams);
      final result = await provider.refund(
        const RefundRequest(
          transactionId: '22416032',
          total: Money.minor(1050, Currency.tryLira),
        ),
      );
      expect(result.isSuccess, isTrue);
      expect(client.paths.single, '/v2/payment/refund');
      expect(client.bodies.single['paymentId'], '22416032');
      expect(client.bodies.single['price'], '10.5');
    });

    test('cancel uses /payment/cancel', () async {
      client.next = (body) => {
        'status': 'success',
        'paymentId': body['paymentId'],
        'price': 10.5,
        'currency': 'TRY',
      };
      final result = await provider.cancelPayment(
        '22416032',
        ip: '85.34.78.112',
      );
      expect(result.isSuccess, isTrue);
      expect(client.paths.single, '/payment/cancel');
      expect(client.bodies.single['ip'], '85.34.78.112');
    });

    test('card delete is an HTTP DELETE with a JSON body', () async {
      client.next = (_) => {'status': 'success'};
      expect(
        await provider.deleteSavedCard(cardToken: 'ct', cardUserKey: 'uk'),
        isTrue,
      );
      expect(client.methods.single, 'DELETE');
      expect(client.paths.single, '/cardstorage/card');
      expect(client.bodies.single['cardToken'], 'ct');
    });
  });

  group('webhook X-IYZ-SIGNATURE-V3', () {
    final vectors =
        ((jsonDecode(File('test/fixtures/kat/iyzico.json').readAsStringSync())
                    as Map<String, dynamic>)['vectors']
                as List)
            .cast<Map<String, dynamic>>()
            .where((v) => v['operation'] == 'webhook_signature_v3');

    for (final v in vectors) {
      final input = Map<String, dynamic>.of(v['input'] as Map<String, dynamic>)
        ..remove('secret_key');
      test('accepts the KAT vector ${input['iyziEventType']}', () {
        expect(
          provider.verifyWebhookSignature(
            payload: input,
            signature: (v['expected'] as String).toUpperCase(),
          ),
          isTrue,
        );
        expect(
          provider.verifyWebhookSignature(
            payload: {...input, 'status': 'FAILURE'},
            signature: v['expected'] as String,
          ),
          isFalse,
        );
        expect(
          provider.verifyWebhookSignature(payload: input, signature: ''),
          isFalse,
        );
      });
    }
  });

  test('PaymentMockClient.iyzico signs responses', () async {
    final mocked = IyzicoProvider(
      httpClient: PaymentMockClient.iyzico(secretKey: _secret),
    );
    await mocked.initialize(_config);
    final result = await mocked.createPayment(FakePaymentRequest.simple());
    expect(result.isSuccess, isTrue);
    final session = await mocked.createHostedCheckout(_checkout());
    expect(session.token, 'MOCK_CF_TOKEN');
    mocked.dispose();
  });

  test('signature prices drop trailing zeros', () {
    expect(IyzicoMapper.signaturePrice(10.5), '10.5');
    expect(IyzicoMapper.signaturePrice(100.0), '100');
    expect(IyzicoMapper.signaturePrice(100), '100');
    expect(IyzicoMapper.signaturePrice('10.50'), '10.5');
    expect(IyzicoMapper.signaturePrice(0.01), '0.01');
  });
}

class _Recorder implements NetworkClient {
  Map<String, dynamic> Function(Map<String, dynamic> body)? next;
  final paths = <String>[];
  final methods = <String>[];
  final bodies = <Map<String, dynamic>>[];

  NetworkResponse _handle(String method, String url, Object? body) {
    methods.add(method);
    paths.add(Uri.parse(url).path);
    final decoded = jsonDecode(body! as String) as Map<String, dynamic>;
    bodies.add(decoded);
    return NetworkResponse.success(jsonEncode(next!(decoded)));
  }

  @override
  Future<NetworkResponse> post(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) async => _handle('POST', url, body);

  @override
  Future<NetworkResponse> delete(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) async => _handle('DELETE', url, body);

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
  void dispose() {}
}
