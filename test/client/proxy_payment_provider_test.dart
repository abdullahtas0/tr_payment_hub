import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

void main() {
  group('ProxyPaymentProvider', () {
    late ProxyPaymentProvider provider;
    late MockClient mockHttpClient;

    setUp(() {
      mockHttpClient = MockClient((request) async {
        final path = request.url.path;

        if (path.endsWith('/create')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'transactionId': 'TXN_123',
              'paymentId': 'PAY_123',
              'amount': 100.0,
              'paidAmount': 100.0,
              'installment': 1,
              'cardType': 'creditCard',
              'cardAssociation': 'masterCard',
              'binNumber': '552879',
              'lastFourDigits': '0008',
            }),
            200,
          );
        }

        if (path.endsWith('/installments')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'binNumber': '552879',
              'bankName': 'Garanti Bankasi',
              'bankCode': 62,
              'cardType': 'creditCard',
              'cardAssociation': 'masterCard',
              'options': [
                {
                  'installmentNumber': 1,
                  'installmentPrice': 100.0,
                  'totalPrice': 100.0,
                },
                {
                  'installmentNumber': 3,
                  'installmentPrice': 34.0,
                  'totalPrice': 102.0,
                },
              ],
            }),
            200,
          );
        }

        if (path.endsWith('/3ds/init')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'status': 'pending',
              'transactionId': 'TXN_3DS',
              'redirectUrl': 'https://bank.com/3ds',
            }),
            200,
          );
        }

        if (path.endsWith('/3ds/complete')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'transactionId': 'TXN_3DS',
              'amount': 100.0,
              'paidAmount': 100.0,
            }),
            200,
          );
        }

        if (path.endsWith('/refund')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'refundId': 'REF_123',
              'refundedAmount': 50.0,
            }),
            200,
          );
        }

        if (path.contains('/status/')) {
          return http.Response(
            jsonEncode({'success': true, 'status': 'success'}),
            200,
          );
        }

        if (path.endsWith('/cards')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'cards': [
                {
                  'cardToken': 'CARD_TOKEN_123',
                  'cardAlias': 'Bonus Kartim',
                  'binNumber': '552879',
                  'lastFourDigits': '0008',
                  'cardType': 'creditCard',
                  'cardAssociation': 'masterCard',
                },
              ],
            }),
            200,
          );
        }

        return http.Response('Not Found', 404);
      });

      provider = ProxyPaymentProvider(
        config: ProxyConfig(baseUrl: 'https://api.test.com/payment'),
        httpClient: mockHttpClient,
      );
    });

    test('should initialize with provider type', () async {
      await provider.initializeWithProvider(ProviderType.iyzico);

      expect(provider.isInitialized, true);
      expect(provider.providerType, ProviderType.iyzico);
    });

    test('should throw if not initialized', () async {
      expect(
        () => provider.createPayment(_createTestRequest()),
        throwsA(isA<PaymentException>()),
      );
    });

    test('should create payment via proxy', () async {
      await provider.initializeWithProvider(ProviderType.iyzico);

      final result = await provider.createPayment(_createTestRequest());

      expect(result.isSuccess, true);
      expect(result.transactionId, 'TXN_123');
      expect(result.amount, 100.0);
      expect(result.binNumber, '552879');
    });

    test('should query installments via proxy', () async {
      await provider.initializeWithProvider(ProviderType.iyzico);

      final result = await provider.getInstallments(
        binNumber: '552879',
        amount: 100,
      );

      expect(result.bankName, 'Garanti Bankasi');
      expect(result.options.length, 2);
      expect(result.options.first.installmentNumber, 1);
    });

    test('should init 3DS payment', () async {
      await provider.initializeWithProvider(ProviderType.iyzico);

      final result = await provider.init3DSPayment(_createTestRequest());

      expect(result.status, ThreeDSStatus.pending);
      expect(result.transactionId, 'TXN_3DS');
      expect(result.redirectUrl, 'https://bank.com/3ds');
    });

    test('should complete 3DS payment', () async {
      await provider.initializeWithProvider(ProviderType.iyzico);

      final result = await provider.complete3DSPayment('TXN_3DS');

      expect(result.isSuccess, true);
      expect(result.transactionId, 'TXN_3DS');
    });

    test('should process refund', () async {
      await provider.initializeWithProvider(ProviderType.iyzico);

      final result = await provider.refund(
        const RefundRequest(
          transactionId: 'TXN_123',
          total: Money.minor(5000, Currency.tryLira),
        ),
      );

      expect(result.isSuccess, true);
      expect(result.refundId, 'REF_123');
      expect(result.refundedAmount, 50.0);
    });

    test('should get payment status', () async {
      await provider.initializeWithProvider(ProviderType.iyzico);

      final status = await provider.getPaymentStatus('TXN_123');

      expect(status, PaymentStatus.succeeded);
    });

    test('should get saved cards', () async {
      await provider.initializeWithProvider(ProviderType.iyzico);

      final cards = await provider.getSavedCards('USER_123');

      expect(cards.length, 1);
      expect(cards.first.cardToken, 'CARD_TOKEN_123');
      expect(cards.first.binNumber, '552879');
    });

    test('should handle backend errors', () async {
      final errorClient = MockClient(
        (request) async => http.Response(
          jsonEncode({
            'success': false,
            'errorCode': 'insufficient_funds',
            'errorMessage': 'Yetersiz bakiye',
          }),
          400,
        ),
      );

      final errorProvider = ProxyPaymentProvider(
        config: ProxyConfig(baseUrl: 'https://api.test.com/payment'),
        httpClient: errorClient,
      );

      await errorProvider.initializeWithProvider(ProviderType.iyzico);

      expect(
        () => errorProvider.createPayment(_createTestRequest()),
        throwsA(
          isA<PaymentException>().having(
            (e) => e.code,
            'code',
            'insufficient_funds',
          ),
        ),
      );
    });

    test('retries a GET (status query) on network errors', () async {
      var callCount = 0;

      final retryClient = MockClient((request) async {
        callCount++;
        if (callCount < 3) {
          throw http.ClientException('Network error');
        }
        return http.Response(jsonEncode({'status': 'succeeded'}), 200);
      });

      final retryProvider = ProxyPaymentProvider(
        config: ProxyConfig(
          baseUrl: 'https://api.test.com/payment',
          retryDelay: const Duration(milliseconds: 10),
        ),
        httpClient: retryClient,
      );

      await retryProvider.initializeWithProvider(ProviderType.iyzico);
      final status = await retryProvider.getPaymentStatus('TXN_RETRY');

      expect(status, PaymentStatus.succeeded);
      expect(callCount, 3);
    });

    test('never retries a payment; the outcome is unknown', () async {
      var callCount = 0;
      final failing = MockClient((request) async {
        callCount++;
        throw http.ClientException('Network error');
      });
      final p = ProxyPaymentProvider(
        config: ProxyConfig(
          baseUrl: 'https://api.test.com/payment',
          retryDelay: const Duration(milliseconds: 10),
        ),
        httpClient: failing,
      );
      await p.initializeWithProvider(ProviderType.iyzico);

      for (final call in <Future<Object?> Function()>[
        () => p.createPayment(_createTestRequest()),
        () => p.init3DSPayment(_createTestRequest()),
        () => p.refund(
          const RefundRequest(
            transactionId: 'T1',
            total: Money.minor(100, Currency.tryLira),
          ),
        ),
      ]) {
        callCount = 0;
        await expectLater(
          call(),
          throwsA(
            isA<PaymentNetworkException>().having(
              (e) => e.paymentStatus,
              'paymentStatus',
              PaymentStatus.unknown,
            ),
          ),
        );
        expect(callCount, 1);
      }
    });

    test('POST calls send the request idempotency key', () async {
      final keys = <String?>[];
      final client = MockClient((request) async {
        keys.add(request.headers['Idempotency-Key']);
        return http.Response(
          jsonEncode({'success': true, 'transactionId': 'T', 'amount': 1.0}),
          200,
        );
      });
      final p = ProxyPaymentProvider(
        config: ProxyConfig(baseUrl: 'https://api.test.com/payment'),
        httpClient: client,
      );
      await p.initializeWithProvider(ProviderType.iyzico);
      final request = _createTestRequest().copyWith(idempotencyKey: 'idem-42');
      await p.createPayment(request);
      await p.createPayment(_createTestRequest());
      expect(keys.first, 'idem-42');
      expect(keys.last, matches(RegExp(r'^[0-9a-f-]{36}$')));
    });

    test('should include auth token in headers', () async {
      String? capturedAuthHeader;

      final authClient = MockClient((request) async {
        capturedAuthHeader = request.headers['Authorization'];
        return http.Response(
          jsonEncode({
            'success': true,
            'transactionId': 'TXN_AUTH',
            'amount': 100.0,
          }),
          200,
        );
      });

      final authProvider = ProxyPaymentProvider(
        config: ProxyConfig(
          baseUrl: 'https://api.test.com/payment',
          authToken: 'my_jwt_token',
        ),
        httpClient: authClient,
      );

      await authProvider.initializeWithProvider(ProviderType.iyzico);
      await authProvider.createPayment(_createTestRequest());

      expect(capturedAuthHeader, 'Bearer my_jwt_token');
    });

    test('should validate config on initialization', () async {
      final invalidProvider = ProxyPaymentProvider(
        config: ProxyConfig(baseUrl: ''),
      );

      expect(
        () => invalidProvider.initializeWithProvider(ProviderType.iyzico),
        throwsA(isA<PaymentException>()),
      );
    });
  });

  group('ProxyConfig', () {
    test('should validate baseUrl', () {
      expect(ProxyConfig(baseUrl: 'https://api.test.com').validate(), true);
      expect(ProxyConfig(baseUrl: 'http://localhost:3000').validate(), true);
      expect(ProxyConfig(baseUrl: '').validate(), false);
      expect(ProxyConfig(baseUrl: 'invalid-url').validate(), false);
    });

    test('rejects plain http:// unless allowInsecure', () {
      expect(
        () => ProxyConfig(baseUrl: 'http://shop.com'),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        ProxyConfig(baseUrl: 'http://shop.com', allowInsecure: true).baseUrl,
        'http://shop.com',
      );
      for (final local in [
        'http://localhost:8080/pay',
        'http://127.0.0.1:8080',
        'http://10.0.2.2:8080',
        'http://[::1]:8080',
      ]) {
        expect(ProxyConfig(baseUrl: local).validate(), isTrue, reason: local);
      }
      expect(
        () => ProxyConfig(
          baseUrl: 'https://shop.com',
        ).copyWith(baseUrl: 'http://shop.com'),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('should merge headers', () {
      final config = ProxyConfig(
        baseUrl: 'https://api.test.com',
        authToken: 'token123',
        headers: const {'X-Custom': 'value'},
      );

      expect(config.allHeaders['Authorization'], 'Bearer token123');
      expect(config.allHeaders['X-Custom'], 'value');
      expect(config.allHeaders['Content-Type'], 'application/json');
    });

    test('should support copyWith', () {
      final original = ProxyConfig(
        baseUrl: 'https://api.test.com',
        authToken: 'old_token',
      );

      final modified = original.copyWith(authToken: 'new_token');

      expect(modified.baseUrl, 'https://api.test.com');
      expect(modified.authToken, 'new_token');
    });
  });
}

PaymentRequest _createTestRequest() => const PaymentRequest(
  orderId: 'TEST_ORDER',
  total: Money.minor(10000, Currency.tryLira),
  card: CardInfo(
    cardHolderName: 'Test User',
    cardNumber: '5528790000000008',
    expireMonth: '12',
    expireYear: '2030',
    cvc: '123',
  ),
  buyer: BuyerInfo(
    id: 'BUYER_1',
    name: 'Test',
    surname: 'User',
    email: 'test@example.com',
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
      category: 'Test',
      unitPrice: Money.minor(10000, Currency.tryLira),
      itemType: ItemType.physical,
    ),
  ],
);
