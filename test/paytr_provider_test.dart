import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tr_payment_hub/src/providers/paytr/paytr_auth.dart';
import 'package:tr_payment_hub/src/providers/paytr/paytr_error_mapper.dart';
import 'package:tr_payment_hub/src/providers/paytr/paytr_mapper.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

void main() {
  group('PayTRAuth', () {
    late PayTRAuth auth;

    setUp(() {
      auth = PayTRAuth(
        merchantId: '123456',
        merchantKey: 'test-merchant-key',
        merchantSalt: 'test-merchant-salt',
      );
    });

    test('should generate payment token', () {
      final token = auth.generatePaymentToken(
        userIp: '127.0.0.1',
        merchantOid: 'SP123456',
        email: 'test@example.com',
        paymentAmount: '10000',
        paymentType: 'card',
        installmentCount: '1',
        currency: 'TL',
        testMode: '1',
        non3d: '0',
      );

      expect(token, isNotEmpty);
      // Base64 encoded olmalı
      expect(token, matches(RegExp(r'^[A-Za-z0-9+/]+=*$')));
    });

    test('should generate iframe token', () {
      final token = auth.generateIframeToken(
        userIp: '127.0.0.1',
        merchantOid: 'SP123456',
        email: 'test@example.com',
        paymentAmount: '10000',
        userBasket: 'W1siVGVzdCIsIjEwMDAiLDFdXQ==',
        noInstallment: '0',
        maxInstallment: '12',
        currency: 'TL',
        testMode: '1',
      );

      expect(token, isNotEmpty);
    });

    test('should generate refund token', () {
      final token = auth.generateRefundToken(
        merchantOid: 'SP123456',
        returnAmount: '5000',
      );

      expect(token, isNotEmpty);
    });

    test('should generate status token', () {
      final token = auth.generateStatusToken(merchantOid: 'SP123456');

      expect(token, isNotEmpty);
    });

    test('should verify valid callback hash', () {
      // Önce bir hash oluştur
      final testAuth = PayTRAuth(
        merchantId: '123456',
        merchantKey: 'key',
        merchantSalt: 'salt',
      );

      // Hash'i manuel hesapla (aynı mantıkla)
      // Bu test hash doğrulama mantığını test eder
      final isValid = testAuth.verifyCallbackHash(
        merchantOid: 'SP123',
        status: 'success',
        totalAmount: '10000',
        receivedHash: 'invalid_hash', // Yanlış hash
      );

      expect(isValid, false);
    });
  });

  group('PayTRMapper', () {
    test('should map PaymentRequest to direct payment format', () {
      final request = _createTestRequest();
      final mapped = PayTRMapper.toDirectPaymentRequest(
        request: request,
        merchantId: '123456',
        paytrToken: 'test_token',
        merchantOid: 'SP123456',
        successUrl: 'https://example.com/success',
        failUrl: 'https://example.com/fail',
        testMode: true,
      );

      expect(mapped['merchant_id'], '123456');
      expect(mapped['merchant_oid'], 'SP123456');
      expect(mapped['email'], 'john@example.com');
      // Direct API: decimal amount with a dot, plain JSON basket.
      // https://dev.paytr.com/direkt-api/direkt-api-1-adim
      expect(mapped['payment_amount'], '100.00');
      expect(mapped['user_basket'], '[["Test Product","100.00",1]]');
      expect(mapped['non_3d'], '1');
      expect(mapped['currency'], 'TL');
      expect(mapped['test_mode'], '1');
      expect(mapped['cc_owner'], 'John Doe');
      expect(mapped['card_number'], '5528790000000008');
      expect(mapped['cvv'], '123');
      expect(mapped['paytr_token'], 'test_token');
    });

    test('should map iframe token request', () {
      final request = CheckoutRequest(
        orderId: 'ORDER123',
        total: const Money.minor(10000, Currency.tryLira),
        buyer: _createTestRequest().buyer,
        basketItems: _createTestRequest().basketItems,
        maxInstallment: 6,
      );
      final mapped = PayTRMapper.toIframeTokenRequest(
        request: request,
        merchantId: '123456',
        paytrToken: 'test_token',
        merchantOid: 'SP123456',
        successUrl: 'https://example.com/success',
        failUrl: 'https://example.com/fail',
        testMode: true,
      );

      // iFrame API: kuruş amount, Base64 JSON basket with decimal prices.
      // https://dev.paytr.com/iframe-api/iframe-api-1-adim
      expect(mapped['merchant_id'], '123456');
      expect(mapped['payment_amount'], '10000');
      expect(mapped['max_installment'], '6');
      expect(mapped['no_installment'], '0');
      expect(mapped['timeout_limit'], '30');
      expect(
        utf8.decode(base64.decode(mapped['user_basket']!)),
        '[["Test Product","100.00",1]]',
      );
    });

    test('merchant_oid keeps only alphanumeric characters', () {
      expect(PayTRMapper.merchantOidFor('ORDER_123-a'), 'ORDER123a');
      expect(PayTRMapper.merchantOidFor('___'), isNull);
      expect(PayTRMapper.merchantOidFor('A' * 80), hasLength(64));
    });

    test('should parse successful iframe token response', () {
      final response = {'status': 'success', 'token': 'abc123xyz'};

      final result = PayTRMapper.fromIframeTokenResponse(response);

      expect(result.status, ThreeDSStatus.pending);
      expect(
        result.redirectUrl,
        'https://www.paytr.com/odeme/guvenli/abc123xyz',
      );
      expect(result.transactionId, 'abc123xyz');
      expect(result.needsWebView, true);
    });

    test('should parse failed iframe token response', () {
      final response = {'status': 'failed', 'reason': 'Invalid merchant'};

      final result = PayTRMapper.fromIframeTokenResponse(response);

      expect(result.status, ThreeDSStatus.failed);
      expect(result.errorMessage, 'Invalid merchant');
    });

    test('should parse successful callback data', () {
      final data = {
        'status': 'success',
        'merchant_oid': 'SP123456',
        'total_amount': '10000',
      };

      final result = PayTRMapper.fromCallbackData(data);

      // total_amount is in kuruş:
      // https://dev.paytr.com/iframe-api/iframe-api-2-adim
      expect(result.isSuccess, true);
      expect(result.transactionId, 'SP123456');
      expect(result.amount, 100.0);
      expect(
        PayTRMapper.callbackMoney(data, 'total_amount'),
        const Money.minor(10000, Currency.tryLira),
      );
    });

    test('should parse failed callback data', () {
      final data = {
        'status': 'failed',
        'merchant_oid': 'SP123456',
        'failed_reason_code': '101',
        'failed_reason_msg': 'Yetersiz bakiye',
      };

      final result = PayTRMapper.fromCallbackData(data);

      expect(result.isSuccess, false);
      expect(result.errorCode, '101');
      expect(result.errorMessage, 'Yetersiz bakiye');
    });

    test('should parse refund response', () {
      final response = {
        'status': 'success',
        'merchant_oid': 'SP123456',
        'return_amount': '5000',
      };

      final result = PayTRMapper.fromRefundResponse(response);

      expect(result.isSuccess, true);
      expect(result.refundId, 'SP123456');
      expect(result.refundedAmount, 5000);
    });

    // https://dev.paytr.com/durum-sorgu: status "success" means a successful
    // payment exists; refunds are listed in `returns`; error 004 means no
    // successful payment was found. (3.x read an undocumented
    // `payment_status` field.)
    test('should parse status response', () {
      expect(
        PayTRMapper.fromStatusResponse({
          'status': 'success',
          'payment_amount': '10,8',
        }),
        PaymentStatus.succeeded,
      );
      expect(
        PayTRMapper.fromStatusResponse({
          'status': 'success',
          'payment_amount': '10.80',
          'returns': [
            {'return_amount': '5.40'},
          ],
        }),
        PaymentStatus.partiallyRefunded,
      );
      expect(
        PayTRMapper.fromStatusResponse({
          'status': 'success',
          'payment_amount': '10.80',
          'returns': [
            {'return_amount': '5.40'},
            {'return_amount': 5.4},
          ],
        }),
        PaymentStatus.refunded,
      );
      expect(
        PayTRMapper.fromStatusResponse({
          'status': 'error',
          'err_no': '004',
          'err_msg': 'merchant_oid ile basarili odeme bulunamadi',
        }),
        PaymentStatus.unknown,
      );
      expect(
        PayTRMapper.fromStatusResponse({
          'status': 'error',
          'err_no': '001',
          'err_msg': 'x',
        }),
        isNull,
      );
    });
  });

  group('PayTRErrorMapper', () {
    test('should map insufficient funds error', () {
      final error = PayTRErrorMapper.mapError(
        errorCode: '101',
        errorMessage: 'Yetersiz bakiye',
      );

      expect(error.code, 'insufficient_funds');
      expect(error.provider, ProviderType.paytr);
    });

    test('should map invalid card error', () {
      final error = PayTRErrorMapper.mapError(
        errorCode: '102',
        errorMessage: 'Geçersiz kart numarası',
      );

      expect(error.code, 'invalid_card');
    });

    test('should map expired card error', () {
      final error = PayTRErrorMapper.mapError(
        errorCode: '103',
        errorMessage: 'Kartın süresi dolmuş',
      );

      expect(error.code, 'expired_card');
    });

    test('should map CVV error', () {
      final error = PayTRErrorMapper.mapError(
        errorCode: '104',
        errorMessage: 'CVV hatalı',
      );

      expect(error.code, 'invalid_cvv');
    });

    test('should map 3DS error', () {
      final error = PayTRErrorMapper.mapError(
        errorCode: '105',
        errorMessage: '3D Secure doğrulama başarısız',
      );

      expect(error.code, 'threeds_failed');
    });

    test('should map declined error', () {
      final error = PayTRErrorMapper.mapError(
        errorCode: '106',
        errorMessage: 'İşlem reddedildi',
      );

      expect(error.code, 'declined');
    });

    test('should map unknown error', () {
      final error = PayTRErrorMapper.mapError(
        errorCode: '999',
        errorMessage: 'Bilinmeyen bir hata',
      );

      expect(error.code, 'unknown_error');
      expect(error.providerCode, '999');
    });

    test('should parse callback status', () {
      expect(
        PayTRErrorMapper.parseCallbackStatus('success'),
        PaymentStatus.succeeded,
      );
      expect(
        PayTRErrorMapper.parseCallbackStatus('failed'),
        PaymentStatus.failed,
      );
      expect(
        PayTRErrorMapper.parseCallbackStatus('failure'),
        PaymentStatus.failed,
      );
      expect(
        PayTRErrorMapper.parseCallbackStatus('pending'),
        PaymentStatus.processing,
      );
    });
  });

  group('PayTRProvider', () {
    late PayTRProvider provider;
    late PayTRConfig config;

    setUp(() {
      provider = PayTRProvider();
      config = const PayTRConfig(
        merchantId: '123456',
        apiKey: 'test-merchant-key',
        secretKey: 'test-merchant-salt',
        successUrl: 'https://example.com/success',
        failUrl: 'https://example.com/fail',
        callbackUrl: 'https://example.com/callback',
      );
    });

    tearDown(() {
      provider.dispose();
    });

    test('should have correct provider type', () {
      expect(provider.providerType, ProviderType.paytr);
    });

    test('should initialize with valid config', () async {
      await provider.initialize(config);
      // No exception means success
    });

    test('should throw error with invalid config type', () async {
      const invalidConfig = IyzicoConfig(
        merchantId: 'test',
        apiKey: 'test',
        secretKey: 'test',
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

    test('should require callback data for complete3DSPayment', () async {
      await provider.initialize(config);

      expect(
        () => provider.complete3DSPayment('SP123456'),
        throwsA(isA<PaymentException>()),
      );
    });

    test('should return installment options', () async {
      provider = PayTRProvider(
        networkClient: _RecordingClient(
          '{"status":"success","request_id":"r","max_inst_non_bus":12,'
          '"oranlar":{"bonus":{"taksit_2":3.0,"taksit_3":4.5}}}',
        ),
      );
      await provider.initialize(config);

      final installments = await provider.getInstallments(
        binNumber: '552879',
        amount: 100,
      );

      expect(installments.options.length, greaterThan(0));
      expect(installments.force3DS, true); // PayTR genellikle 3DS zorunlu
    });
  });

  group('PayTR callback hash (KAT)', () {
    final kat =
        jsonDecode(File('test/fixtures/kat/paytr.json').readAsStringSync())
            as Map<String, dynamic>;
    final vectors = (kat['vectors'] as List).cast<Map<String, dynamic>>().where(
      (v) => v['operation'] == 'callback_hash',
    );

    for (final v in vectors) {
      final input = (v['input'] as Map).cast<String, String>();
      test('accepts documented formula for ${input['merchant_oid']}', () {
        final auth = PayTRAuth(
          merchantId: input['merchant_id']!,
          merchantKey: input['merchant_key']!,
          merchantSalt: input['merchant_salt']!,
        );
        expect(
          auth.verifyCallbackHash(
            merchantOid: input['merchant_oid']!,
            status: input['status']!,
            totalAmount: input['total_amount']!,
            receivedHash: v['expected'] as String,
          ),
          isTrue,
        );
      });
    }
  });

  group('PayTR complete3DSPayment callback verification', () {
    late PayTRProvider provider;
    final vector =
        ((jsonDecode(File('test/fixtures/kat/paytr.json').readAsStringSync())
                    as Map<String, dynamic>)['vectors']
                as List)
            .cast<Map<String, dynamic>>()
            .first;
    final input = (vector['input'] as Map).cast<String, String>();

    setUp(() async {
      provider = PayTRProvider();
      await provider.initialize(
        PayTRConfig(
          merchantId: input['merchant_id']!,
          apiKey: input['merchant_key']!,
          secretKey: input['merchant_salt']!,
          successUrl: 'https://example.com/success',
          failUrl: 'https://example.com/fail',
          callbackUrl: 'https://example.com/callback',
        ),
      );
    });

    tearDown(() => provider.dispose());

    Map<String, dynamic> callback() => {
      'merchant_oid': input['merchant_oid'],
      'status': input['status'],
      'total_amount': input['total_amount'],
      'hash': vector['expected'],
      'payment_type': 'card',
      'currency': 'TL',
    };

    test('accepts a correctly signed callback', () async {
      final result = await provider.complete3DSPayment(
        input['merchant_oid']!,
        callbackData: callback(),
      );
      expect(result.isSuccess, isTrue);
    });

    test('rejects a callback without hash', () async {
      final data = callback()..remove('hash');
      await expectLater(
        provider.complete3DSPayment(input['merchant_oid']!, callbackData: data),
        throwsA(
          isA<PaymentException>().having((e) => e.code, 'code', 'invalid_hash'),
        ),
      );
    });

    test('rejects a callback with an empty hash', () async {
      final data = callback()..['hash'] = '';
      await expectLater(
        provider.complete3DSPayment(input['merchant_oid']!, callbackData: data),
        throwsA(
          isA<PaymentException>().having((e) => e.code, 'code', 'invalid_hash'),
        ),
      );
    });

    test('rejects a callback whose amount was altered', () async {
      final data = callback()..['total_amount'] = '1';
      await expectLater(
        provider.complete3DSPayment(input['merchant_oid']!, callbackData: data),
        throwsA(
          isA<PaymentException>().having((e) => e.code, 'code', 'invalid_hash'),
        ),
      );
    });
  });

  group('PayTR request flags and responses (3.2.1)', () {
    late _RecordingClient client;
    late PayTRProvider provider;

    Future<void> init({required bool sandbox}) async {
      provider = PayTRProvider(networkClient: client);
      await provider.initialize(
        PayTRConfig(
          merchantId: '123456',
          apiKey: 'test-merchant-key',
          secretKey: 'test-merchant-salt',
          successUrl: 'https://example.com/success',
          failUrl: 'https://example.com/fail',
          callbackUrl: 'https://example.com/callback',
          isSandbox: sandbox,
        ),
      );
    }

    setUp(() {
      client = _RecordingClient('{"status":"success","token":"abc"}');
    });

    tearDown(() => provider.dispose());

    test(
      'iFrame request sends test_mode=0 and debug_on=0 in live mode',
      () async {
        await init(sandbox: false);
        final result = await provider.init3DSPayment(_createTestRequest());
        expect(client.lastFields!['test_mode'], '0');
        expect(client.lastFields!['debug_on'], '0');
        expect(result.status, ThreeDSStatus.pending);
      },
    );

    test('iFrame request sends test_mode=1 in sandbox mode', () async {
      await init(sandbox: true);
      await provider.init3DSPayment(_createTestRequest());
      expect(client.lastFields!['test_mode'], '1');
    });

    test('direct request sends debug_on=0 in live mode', () async {
      client = _RecordingClient('{"status":"success"}');
      await init(sandbox: false);
      await provider.createPayment(_createTestRequest());
      expect(client.lastFields!['debug_on'], '0');
      expect(client.lastFields!['test_mode'], '0');
    });

    test(
      'direct request is pending, not success, until the callback',
      () async {
        client = _RecordingClient('{"status":"success"}');
        await init(sandbox: true);
        final result = await provider.createPayment(_createTestRequest());
        expect(result.isSuccess, isFalse);
        expect(result.errorCode, 'pending');
      },
    );

    test('HTML body with HTTP 200 throws invalid_response', () async {
      client = _RecordingClient('<html><body>Bakım</body></html>');
      await init(sandbox: true);
      await expectLater(
        provider.refund(
          const RefundRequest(
            transactionId: 'SP1',
            total: Money.minor(150, Currency.tryLira),
          ),
        ),
        throwsA(
          isA<PaymentException>().having(
            (e) => e.code,
            'code',
            'invalid_response',
          ),
        ),
      );
    });

    test('JSON without status throws invalid_response', () async {
      client = _RecordingClient('{"foo":"bar"}');
      await init(sandbox: true);
      await expectLater(
        provider.getPaymentStatus('SP1'),
        throwsA(
          isA<PaymentException>().having(
            (e) => e.code,
            'code',
            'invalid_response',
          ),
        ),
      );
    });

    test('refund sends return_amount as decimal with a dot', () async {
      client = _RecordingClient(
        '{"status":"success","merchant_oid":"SP1","return_amount":"1.50"}',
      );
      await init(sandbox: true);
      await provider.refund(
        const RefundRequest(
          transactionId: 'SP1',
          total: Money.minor(150, Currency.tryLira),
        ),
      );
      expect(client.lastFields!['return_amount'], '1.50');
      // https://dev.paytr.com/en/iade-api :
      // base64(HMAC_SHA256(merchant_id + merchant_oid + return_amount + salt))
      expect(
        client.lastFields!['paytr_token'],
        PayTRAuth(
          merchantId: '123456',
          merchantKey: 'test-merchant-key',
          merchantSalt: 'test-merchant-salt',
        ).generateRefundToken(merchantOid: 'SP1', returnAmount: '1.50'),
      );
    });
  });

  group('PayTRConfig', () {
    test('should return correct base URL', () {
      const config = PayTRConfig(
        merchantId: 'test',
        apiKey: 'test',
        secretKey: 'test',
        successUrl: 'https://example.com/success',
        failUrl: 'https://example.com/fail',
        callbackUrl: 'https://example.com/callback',
      );

      expect(config.baseUrl, 'https://www.paytr.com');
    });

    test('should validate config correctly', () {
      const validConfig = PayTRConfig(
        merchantId: 'test',
        apiKey: 'test',
        secretKey: 'test',
        successUrl: 'https://example.com/success',
        failUrl: 'https://example.com/fail',
        callbackUrl: 'https://example.com/callback',
      );

      const invalidConfig = PayTRConfig(
        merchantId: '',
        apiKey: 'test',
        secretKey: '',
        successUrl: '',
        failUrl: 'https://example.com/fail',
        callbackUrl: 'https://example.com/callback',
      );

      expect(validConfig.validate(), true);
      expect(invalidConfig.validate(), false);
    });
  });

  group('PayTRAuth Installment Token', () {
    test('should generate installment token', () {
      final auth = PayTRAuth(
        merchantId: '123456',
        merchantKey: 'testkey',
        merchantSalt: 'testsalt',
      );

      final token = auth.generateInstallmentToken(requestId: 'REQ123456');

      expect(token, isNotEmpty);
      expect(token, isA<String>());
    });
  });

  group('PayTRMapper Installment', () {
    test('should map installment request', () {
      final request = PayTRMapper.toInstallmentRequest(
        merchantId: '123456',
        requestId: 'REQ123',
        paytrToken: 'test_token',
      );

      expect(request['merchant_id'], '123456');
      expect(request['request_id'], 'REQ123');
      expect(request['paytr_token'], 'test_token');
    });

    test('should parse installment response with rates', () {
      final response = {
        'status': 'success',
        'request_id': 'REQ123',
        'max_inst_non_bus': '12',
        'rates': {
          'axess': {'1': '0', '2': '2.5', '3': '3.5', '6': '5.0'},
          'bonus': {'1': '0', '2': '2.0', '3': '3.0'},
        },
      };

      final info = PayTRMapper.fromInstallmentResponse(
        response: response,
        binNumber: '552879',
        amount: 1000,
      );

      expect(info.binNumber, '552879');
      expect(info.price, 1000.0);
      expect(info.options, isNotEmpty);
      expect(info.force3DS, true);
      // İlk oran tek çekim olmalı (komisyon 0)
      expect(info.options.first.installmentNumber, 1);
      expect(info.options.first.totalPrice, 1000.0);
    });

    test('should parse installment response with specific card family', () {
      final response = {
        'status': 'success',
        'max_inst_non_bus': '6',
        'rates': {
          'axess': {'1': '0', '2': '2.5', '3': '3.5'},
          'bonus': {'1': '0', '2': '3.0', '3': '4.0'},
        },
      };

      final info = PayTRMapper.fromInstallmentResponse(
        response: response,
        binNumber: '552879',
        amount: 1000,
        cardFamily: 'bonus',
      );

      // Bonus oranları kullanılmalı (2 taksit %3)
      final twoInstallment = info.options.firstWhere(
        (o) => o.installmentNumber == 2,
      );
      expect(twoInstallment.totalPrice, closeTo(1030.0, 0.01));
    });

    test('should return default option when rates are empty', () {
      final response = {'status': 'success', 'rates': <String, dynamic>{}};

      final info = PayTRMapper.fromInstallmentResponse(
        response: response,
        binNumber: '552879',
        amount: 500,
      );

      expect(info.options.length, 1);
      expect(info.options.first.installmentNumber, 1);
      expect(info.options.first.totalPrice, 500.0);
    });

    test('should detect card association from BIN', () {
      // Visa
      var info = PayTRMapper.fromInstallmentResponse(
        response: {'status': 'success', 'rates': {}},
        binNumber: '411111',
        amount: 100,
      );
      expect(info.cardAssociation, CardAssociation.visa);

      // Mastercard
      info = PayTRMapper.fromInstallmentResponse(
        response: {'status': 'success', 'rates': {}},
        binNumber: '552879',
        amount: 100,
      );
      expect(info.cardAssociation, CardAssociation.masterCard);

      // Amex
      info = PayTRMapper.fromInstallmentResponse(
        response: {'status': 'success', 'rates': {}},
        binNumber: '378282',
        amount: 100,
      );
      expect(info.cardAssociation, CardAssociation.amex);

      // Troy
      info = PayTRMapper.fromInstallmentResponse(
        response: {'status': 'success', 'rates': {}},
        binNumber: '979201',
        amount: 100,
      );
      expect(info.cardAssociation, CardAssociation.troy);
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

class _RecordingClient implements NetworkClient {
  _RecordingClient(this.body);

  final String body;
  Map<String, String>? lastFields;

  @override
  Future<NetworkResponse> postForm(
    String url, {
    Map<String, String>? headers,
    Map<String, String>? fields,
    Duration? timeout,
  }) async {
    lastFields = fields;
    return NetworkResponse.success(body);
  }

  @override
  Future<NetworkResponse> get(
    String url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) async => NetworkResponse.success(body);

  @override
  Future<NetworkResponse> post(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) async => NetworkResponse.success(this.body);

  @override
  Future<NetworkResponse> put(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) async => NetworkResponse.success(this.body);

  @override
  Future<NetworkResponse> delete(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) async => NetworkResponse.success(body);

  @override
  void dispose() {}
}
