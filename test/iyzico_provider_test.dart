import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tr_payment_hub/src/providers/iyzico/iyzico_auth.dart';
import 'package:tr_payment_hub/src/providers/iyzico/iyzico_error_mapper.dart';
import 'package:tr_payment_hub/src/providers/iyzico/iyzico_mapper.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

void main() {
  group('IyzicoAuth', () {
    late IyzicoAuth auth;

    setUp(() {
      auth = IyzicoAuth(
        apiKey: 'sandbox-test-api-key',
        secretKey: 'sandbox-test-secret-key',
      );
    });

    test('should generate authorization header', () {
      const body = '{"test": "data"}';
      final header = auth.generateAuthorizationHeader('/payment/auth', body);

      expect(header, startsWith('IYZWSv2 '));
      expect(header.length, greaterThan(20));
    });

    test('should generate different headers for different bodies', () {
      final header1 = auth.generateAuthorizationHeader(
        '/payment/auth',
        '{"a": 1}',
      );
      final header2 = auth.generateAuthorizationHeader(
        '/payment/auth',
        '{"b": 2}',
      );

      // Random key nedeniyle her zaman farklı olacak
      expect(header1, isNot(equals(header2)));
    });
  });

  group('IyzicoMapper', () {
    test('should map PaymentRequest to iyzico format', () {
      final request = _createTestRequest();
      final mapped = IyzicoMapper.toPaymentRequest(request, 'conv123');

      expect(mapped['conversationId'], 'conv123');
      // iyzico prices without trailing zeros, see
      // https://docs.iyzico.com/en/advanced/response-signature-validation
      expect(mapped['price'], '100');
      expect(mapped['paidPrice'], '100');
      expect(mapped['currency'], 'TRY');
      expect(mapped['installment'], 1);
      expect(mapped['basketId'], 'ORDER_123');

      // PaymentCard
      final card = mapped['paymentCard'] as Map<String, dynamic>;
      expect(card['cardHolderName'], 'John Doe');
      expect(card['cardNumber'], '5528790000000008');
      expect(card['expireMonth'], '12');
      expect(card['expireYear'], '2030');
      expect(card['cvc'], '123');

      // Buyer
      final buyer = mapped['buyer'] as Map<String, dynamic>;
      expect(buyer['name'], 'John');
      expect(buyer['surname'], 'Doe');
      expect(buyer['email'], 'john@example.com');
      expect(buyer['identityNumber'], '10000000146');
      expect(buyer.containsKey('zipCode'), isFalse);

      // BasketItems
      final items = mapped['basketItems'] as List;
      expect(items.length, 1);
      expect((items[0] as Map)['name'], 'Test Product');
    });

    test('should map installment request', () {
      final mapped = IyzicoMapper.toInstallmentRequest(
        binNumber: '552879',
        price: 250,
        conversationId: 'conv456',
      );

      expect(mapped['binNumber'], '552879');
      expect(mapped['price'], '250');
      expect(mapped['conversationId'], 'conv456');
    });

    test('should parse successful payment response', () {
      final response = {
        'status': 'success',
        'paymentId': '12345',
        'price': 100.0,
        'paidPrice': 100.0,
        'installment': 1,
        'cardType': 'CREDIT_CARD',
        'cardAssociation': 'MASTER_CARD',
        'cardFamily': 'Axess',
        'binNumber': '552879',
        'lastFourDigits': '0008',
        'itemTransactions': [
          {'paymentTransactionId': '67890'},
        ],
      };

      final result = IyzicoMapper.fromPaymentResponse(response);

      expect(result.isSuccess, true);
      expect(result.paymentId, '12345');
      // 4.0: transactionId is the paymentId used by refund v2 and cancel.
      expect(result.transactionId, '12345');
      expect((result.rawResponse!['itemTransactions'] as List).single, {
        'paymentTransactionId': '67890',
      });
      expect(result.amount, 100.0);
      expect(result.cardType, CardType.creditCard);
      expect(result.cardAssociation, CardAssociation.masterCard);
      expect(result.cardFamily, 'Axess');
    });

    test('should parse failed payment response', () {
      final response = {
        'status': 'failure',
        'errorCode': '10051',
        'errorMessage': 'Yetersiz bakiye',
      };

      final result = IyzicoMapper.fromPaymentResponse(response);

      expect(result.isSuccess, false);
      expect(result.errorCode, '10051');
      expect(result.errorMessage, 'Yetersiz bakiye');
    });

    test('should parse 3DS init response', () {
      final response = {
        'status': 'success',
        'threeDSHtmlContent': 'PGh0bWw+PC9odG1sPg==', // base64 of <html></html>
        'paymentId': '12345',
      };

      final result = IyzicoMapper.from3DSInitResponse(response);

      expect(result.status, ThreeDSStatus.pending);
      expect(result.htmlContent, '<html></html>');
      expect(result.transactionId, '12345');
      expect(result.needsWebView, true);
    });

    test('should parse installment response', () {
      final response = {
        'status': 'success',
        'installmentDetails': [
          {
            'binNumber': '552879',
            'price': 100.0,
            'cardType': 'CREDIT_CARD',
            'cardAssociation': 'MASTER_CARD',
            'cardFamilyName': 'Axess',
            'bankName': 'Akbank',
            'bankCode': 46,
            'force3ds': 0,
            'forceCvc': 1,
            'installmentPrices': [
              {
                'installmentNumber': 1,
                'installmentPrice': 100.0,
                'totalPrice': 100.0,
              },
              {
                'installmentNumber': 2,
                'installmentPrice': 51.0,
                'totalPrice': 102.0,
              },
              {
                'installmentNumber': 3,
                'installmentPrice': 34.33,
                'totalPrice': 103.0,
              },
            ],
          },
        ],
      };

      final result = IyzicoMapper.fromInstallmentResponse(response);

      expect(result, isNotNull);
      expect(result!.binNumber, '552879');
      expect(result.cardFamily, 'Axess');
      expect(result.bankName, 'Akbank');
      expect(result.force3DS, false);
      expect(result.forceCVC, true);
      expect(result.options.length, 3);
      expect(result.maxInstallment, 3);
    });
  });

  group('IyzicoErrorMapper', () {
    test('should map insufficient funds error', () {
      final error = IyzicoErrorMapper.mapError(
        errorCode: '10051',
        errorMessage: 'Yetersiz bakiye',
      );

      expect(error.code, 'insufficient_funds');
      expect(error.providerCode, '10051');
      expect(error.provider, ProviderType.iyzico);
    });

    test('should map invalid card error', () {
      final error = IyzicoErrorMapper.mapError(
        errorCode: '12',
        errorMessage: 'Geçersiz kart',
      );

      expect(error.code, 'invalid_card');
    });

    test('should map expired card error', () {
      final error = IyzicoErrorMapper.mapError(
        errorCode: '54',
        errorMessage: 'Kartın süresi dolmuş',
      );

      expect(error.code, 'expired_card');
    });

    // https://docs.iyzico.com/en/add-ons/error-codes: 10057 is "Your card is
    // restricted for this transaction" (3.x wrongly reported it as a 3DS
    // failure).
    test('should map 10057 to a restricted-card decline', () {
      final error = IyzicoErrorMapper.mapError(
        errorCode: '10057',
        errorMessage: 'Kart bu işlem için kısıtlı',
      );

      expect(error.code, 'declined');
      expect(
        error,
        isA<PaymentDeclinedException>().having(
          (e) => e.reason,
          'reason',
          DeclineReason.restrictedCard,
        ),
      );
    });

    test('should map unknown error', () {
      final error = IyzicoErrorMapper.mapError(
        errorCode: '99999',
        errorMessage: 'Bilinmeyen hata',
      );

      expect(error.code, 'unknown_error');
      expect(error.providerCode, '99999');
    });

    test('should parse card association', () {
      expect(
        IyzicoErrorMapper.parseCardAssociation('VISA'),
        CardAssociation.visa,
      );
      expect(
        IyzicoErrorMapper.parseCardAssociation('MASTER_CARD'),
        CardAssociation.masterCard,
      );
      expect(
        IyzicoErrorMapper.parseCardAssociation('MASTERCARD'),
        CardAssociation.masterCard,
      );
      expect(
        IyzicoErrorMapper.parseCardAssociation('TROY'),
        CardAssociation.troy,
      );
      expect(IyzicoErrorMapper.parseCardAssociation('UNKNOWN'), null);
    });

    test('should parse card type', () {
      expect(
        IyzicoErrorMapper.parseCardType('CREDIT_CARD'),
        CardType.creditCard,
      );
      expect(IyzicoErrorMapper.parseCardType('DEBIT_CARD'), CardType.debitCard);
      expect(
        IyzicoErrorMapper.parseCardType('PREPAID_CARD'),
        CardType.prepaidCard,
      );
      expect(IyzicoErrorMapper.parseCardType('UNKNOWN'), null);
    });
  });

  group('IyzicoProvider', () {
    late IyzicoProvider provider;
    late IyzicoConfig config;

    setUp(() {
      provider = IyzicoProvider();
      config = const IyzicoConfig(
        merchantId: 'test_merchant',
        apiKey: 'sandbox-test-api-key',
        secretKey: 'sandbox-test-secret-key',
      );
    });

    tearDown(() {
      provider.dispose();
    });

    test('should have correct provider type', () {
      expect(provider.providerType, ProviderType.iyzico);
    });

    test('should initialize with valid config', () async {
      await provider.initialize(config);
      // No exception means success
    });

    test('should throw error with invalid config type', () async {
      const invalidConfig = PayTRConfig(
        merchantId: 'test',
        apiKey: 'test',
        secretKey: 'test',
        successUrl: 'https://example.com/success',
        failUrl: 'https://example.com/fail',
        callbackUrl: 'https://example.com/callback',
      );

      expect(
        () => provider.initialize(invalidConfig),
        throwsA(isA<PaymentException>()),
      );
    });

    test('should throw error when not initialized', () async {
      final request = _createTestRequest();

      expect(
        () => provider.createPayment(request),
        throwsA(isA<PaymentException>()),
      );
    });

    test('should require callbackUrl for 3DS payment', () async {
      await provider.initialize(config);

      const request = PaymentRequest(
        orderId: 'ORDER_123',
        total: Money.minor(10000, Currency.tryLira),
        card: CardInfo(
          cardHolderName: 'Test',
          cardNumber: '5528790000000008',
          expireMonth: '12',
          expireYear: '2030',
          cvc: '123',
        ),
        buyer: BuyerInfo(
          id: 'B1',
          name: 'Test',
          surname: 'User',
          email: 'test@test.com',
          phone: '+905551234567',
          ip: '127.0.0.1',
          city: 'Istanbul',
          country: 'Turkey',
          address: 'Test',
        ),
        basketItems: [
          BasketItem(
            id: 'I1',
            name: 'Product',
            category: 'Test',
            unitPrice: Money.minor(10000, Currency.tryLira),
            itemType: ItemType.physical,
          ),
        ],
      );

      expect(
        () => provider.init3DSPayment(request),
        throwsA(isA<PaymentException>()),
      );
    });
  });

  group('iyzico signatures (KAT)', () {
    final vectors =
        ((jsonDecode(File('test/fixtures/kat/iyzico.json').readAsStringSync())
                    as Map<String, dynamic>)['vectors']
                as List)
            .cast<Map<String, dynamic>>()
            // Other operations are covered by test/kat_test.dart.
            .where(
              (v) =>
                  v['operation'] == 'response_signature' ||
                  v['operation'] == 'callback_signature',
            );

    for (final v in vectors) {
      final input = v['input'] as Map<String, dynamic>;
      test('${v['operation']} (${v['kind']}) -> ${v['expected']}', () {
        final auth = IyzicoAuth(
          apiKey: 'unused',
          secretKey: input['secret_key'] as String,
        );
        final params = v['operation'] == 'response_signature'
            ? (input['params'] as List).cast<String>()
            : [
                input['conversationData'] as String,
                input['conversationId'] as String,
                input['mdStatus'] as String,
                input['paymentId'] as String,
                input['status'] as String,
              ];
        expect(auth.calculateResponseSignature(params), v['expected']);
      });
    }
  });

  group('iyzico complete3DSPayment callback checks (3.2.1)', () {
    final vector =
        ((jsonDecode(File('test/fixtures/kat/iyzico.json').readAsStringSync())
                    as Map<String, dynamic>)['vectors']
                as List)
            .cast<Map<String, dynamic>>()
            .firstWhere((v) => v['operation'] == 'callback_signature');
    final input = vector['input'] as Map<String, dynamic>;
    late _IyzicoFakeClient client;
    late IyzicoProvider provider;

    setUp(() async {
      client = _IyzicoFakeClient();
      provider = IyzicoProvider(networkClient: client);
      await provider.initialize(
        IyzicoConfig(
          merchantId: 'm',
          apiKey: 'sandbox-api',
          secretKey: input['secret_key'] as String,
        ),
      );
    });

    tearDown(() => provider.dispose());

    Map<String, dynamic> callback() => {
      'conversationData': input['conversationData'],
      'conversationId': input['conversationId'],
      'mdStatus': input['mdStatus'],
      'paymentId': input['paymentId'],
      'status': input['status'],
      'signature': vector['expected'],
    };

    test('valid signature and mdStatus=1 calls 3DS auth', () async {
      final result = await provider.complete3DSPayment(
        input['paymentId'] as String,
        callbackData: callback(),
      );
      expect(result.isSuccess, isTrue);
      expect(client.calls, 1);
    });

    test('invalid signature throws and does not call auth', () async {
      final data = callback()..['signature'] = 'deadbeef';
      await expectLater(
        provider.complete3DSPayment('22484292', callbackData: data),
        throwsA(
          isA<PaymentException>().having((e) => e.code, 'code', 'invalid_hash'),
        ),
      );
      expect(client.calls, 0);
    });

    test('missing signature throws and does not call auth', () async {
      final data = callback()..remove('signature');
      await expectLater(
        provider.complete3DSPayment('22484292', callbackData: data),
        throwsA(isA<PaymentException>()),
      );
      expect(client.calls, 0);
    });

    test('missing callback data throws and does not call auth', () async {
      await expectLater(
        provider.complete3DSPayment('22484292'),
        throwsA(isA<PaymentException>()),
      );
      expect(client.calls, 0);
    });

    test('mdStatus != 1 throws even with a valid signature', () async {
      final failVector =
          ((jsonDecode(File('test/fixtures/kat/iyzico.json').readAsStringSync())
                      as Map<String, dynamic>)['vectors']
                  as List)
              .cast<Map<String, dynamic>>()
              .lastWhere((v) => v['operation'] == 'callback_signature');
      final fi = failVector['input'] as Map<String, dynamic>;
      await expectLater(
        provider.complete3DSPayment(
          fi['paymentId'] as String,
          callbackData: {
            'conversationData': fi['conversationData'],
            'conversationId': fi['conversationId'],
            'mdStatus': fi['mdStatus'],
            'paymentId': fi['paymentId'],
            'status': fi['status'],
            'signature': failVector['expected'],
          },
        ),
        throwsA(
          isA<PaymentException>().having(
            (e) => e.code,
            'code',
            'threeds_failed',
          ),
        ),
      );
      expect(client.calls, 0);
    });
  });

  group('IyzicoConfig', () {
    test('should return sandbox URL when isSandbox is true', () {
      const config = IyzicoConfig(
        merchantId: 'test',
        apiKey: 'test',
        secretKey: 'test',
      );

      expect(config.baseUrl, 'https://sandbox-api.iyzipay.com');
    });

    test('should return production URL when isSandbox is false', () {
      const config = IyzicoConfig(
        merchantId: 'test',
        apiKey: 'test',
        secretKey: 'test',
        isSandbox: false,
      );

      expect(config.baseUrl, 'https://api.iyzipay.com');
    });

    test('should validate config correctly', () {
      const validConfig = IyzicoConfig(
        merchantId: 'test',
        apiKey: 'test',
        secretKey: 'test',
      );

      const invalidConfig = IyzicoConfig(
        merchantId: '',
        apiKey: 'test',
        secretKey: '',
      );

      expect(validConfig.validate(), true);
      expect(invalidConfig.validate(), false);
    });
  });
}

PaymentRequest _createTestRequest() => const PaymentRequest(
  orderId: 'ORDER_123',
  total: Money.minor(10000, Currency.tryLira),
  card: CardInfo(
    cardHolderName: 'John Doe',
    cardNumber: '5528790000000008',
    expireMonth: '12',
    expireYear: '2030',
    cvc: '123',
  ),
  buyer: BuyerInfo(
    id: 'BUYER_123',
    name: 'John',
    surname: 'Doe',
    email: 'john@example.com',
    phone: '+905551234567',
    ip: '127.0.0.1',
    city: 'Istanbul',
    country: 'Turkey',
    address: 'Test Address',
    identity: BuyerIdentity.tckn('10000000146'),
  ),
  basketItems: [
    BasketItem(
      id: 'ITEM_1',
      name: 'Test Product',
      category: 'Electronics',
      unitPrice: Money.minor(10000, Currency.tryLira),
      itemType: ItemType.physical,
    ),
  ],
);

class _IyzicoFakeClient implements NetworkClient {
  int calls = 0;

  NetworkResponse _respond() {
    calls++;
    return NetworkResponse.success(
      File('test/fixtures/iyzico/payment_success.json').readAsStringSync(),
    );
  }

  @override
  Future<NetworkResponse> post(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) async => _respond();

  @override
  Future<NetworkResponse> postForm(
    String url, {
    Map<String, String>? headers,
    Map<String, String>? fields,
    Duration? timeout,
  }) async => _respond();

  @override
  Future<NetworkResponse> get(
    String url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) async => _respond();

  @override
  Future<NetworkResponse> put(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) async => _respond();

  @override
  Future<NetworkResponse> delete(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) async => _respond();

  @override
  void dispose() {}
}
