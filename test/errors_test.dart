import 'dart:async';

import 'package:test/test.dart';
import 'package:tr_payment_hub/src/providers/iyzico/iyzico_error_mapper.dart';
import 'package:tr_payment_hub/src/providers/paytr/paytr_error_mapper.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

void main() {
  group('sealed hierarchy', () {
    test('PaymentException(code:) picks the matching subtype', () {
      expect(
        PaymentException(code: 'invalid_hash', message: 'x'),
        isA<PaymentSecurityException>(),
      );
      expect(
        PaymentException(code: 'timeout', message: 'x'),
        isA<PaymentNetworkException>(),
      );
      expect(
        PaymentException(code: 'insufficient_funds', message: 'x'),
        isA<PaymentDeclinedException>().having(
          (e) => e.reason,
          'reason',
          DeclineReason.insufficientFunds,
        ),
      );
      expect(
        PaymentException(code: 'config_error', message: 'x'),
        isA<PaymentProviderException>(),
      );
      expect(
        const ValidationException(errors: ['bad']),
        isA<PaymentException>(),
      );
    });

    test('raw HTTP body is not part of the message', () {
      final e = PaymentException.networkError(
        providerMessage: 'HTTP 500',
        debugBody: '<html>secret=abc</html>',
      );
      expect(e.message, isNot(contains('<html>')));
      expect(e.toString(), isNot(contains('<html>')));
      expect(e.debugBody, contains('<html>'));
    });
  });

  group('decline mapping', () {
    test('bank codes', () {
      expect(DeclineReason.fromBankCode('05'), DeclineReason.doNotHonor);
      expect(DeclineReason.fromBankCode('51'), DeclineReason.insufficientFunds);
      expect(
        DeclineReason.fromBankCode('57'),
        DeclineReason.cardNotAllowedForEcom,
      );
      expect(DeclineReason.fromBankCode('5'), DeclineReason.doNotHonor);
      expect(DeclineReason.fromBankCode('999'), DeclineReason.other);
    });

    test('iyzico codes', () {
      final cases = {
        '10051': DeclineReason.insufficientFunds,
        '10005': DeclineReason.doNotHonor,
        '10093': DeclineReason.cardNotAllowedForEcom,
        '10084': DeclineReason.cvvMismatch,
        '10217': DeclineReason.threeDsRequired,
        '10034': DeclineReason.invalidTransaction,
      };
      cases.forEach((code, reason) {
        final e = IyzicoErrorMapper.mapError(
          errorCode: code,
          errorMessage: 'm',
        );
        expect(
          e,
          isA<PaymentDeclinedException>().having(
            (d) => d.reason,
            'reason',
            reason,
          ),
          reason: code,
        );
      });
      expect(
        IyzicoErrorMapper.mapError(errorCode: '1001', errorMessage: 'auth'),
        isA<PaymentProviderException>(),
      );
    });

    test('PayTR failed_reason_code', () {
      final e = PayTRErrorMapper.mapError(errorCode: '6', errorMessage: 'x');
      expect(
        e,
        isA<PaymentDeclinedException>().having(
          (d) => d.reason,
          'reason',
          DeclineReason.canceledByCustomer,
        ),
      );
      final byText = PayTRErrorMapper.mapError(
        errorCode: '0',
        errorMessage: 'Yetersiz bakiye',
      );
      expect(
        byText,
        isA<PaymentDeclinedException>().having(
          (d) => d.reason,
          'reason',
          DeclineReason.insufficientFunds,
        ),
      );
    });
  });

  group('PaymentMessages', () {
    test('every DeclineReason has a TR and EN message', () {
      for (final reason in DeclineReason.values) {
        expect(PaymentMessages.turkish.declines[reason], isNotEmpty);
        expect(PaymentMessages.english.declines[reason], isNotEmpty);
      }
    });

    test('describe covers every exception type in both languages', () {
      final errors = <PaymentException>[
        PaymentException.insufficientFunds(),
        PaymentException.timeout(),
        PaymentException(code: 'invalid_hash', message: 'x'),
        PaymentException.configError(message: 'x'),
        const ValidationException(errors: ['amount']),
      ];
      for (final locale in ['tr', 'en_US']) {
        for (final e in errors) {
          expect(PaymentMessages.of(locale).describe(e), isNotEmpty);
        }
      }
      expect(
        PaymentMessages.of('tr_TR').describe(PaymentException.timeout()),
        contains('Bağlantı'),
      );
    });
  });

  group('network errors are not failures', () {
    test('PayTR refund network error throws PaymentNetworkException', () async {
      final provider = PayTRProvider(networkClient: _ThrowingClient());
      await provider.initialize(
        const PayTRConfig(
          merchantId: '1',
          apiKey: 'k',
          secretKey: 's',
          successUrl: 'https://e.com/s',
          failUrl: 'https://e.com/f',
          callbackUrl: 'https://e.com/c',
        ),
      );
      await expectLater(
        provider.refund(
          const RefundRequest(
            transactionId: 'T1',
            total: Money.minor(100, Currency.tryLira),
          ),
        ),
        throwsA(isA<PaymentNetworkException>()),
      );
      await expectLater(
        provider.getPaymentStatus('T1'),
        throwsA(isA<PaymentNetworkException>()),
      );
    });

    test('iyzico 3DS init network error throws, not failed result', () async {
      final provider = IyzicoProvider(networkClient: _ThrowingClient());
      await provider.initialize(
        const IyzicoConfig(merchantId: 'm', apiKey: 'a', secretKey: 's'),
      );
      await expectLater(
        provider.init3DSPayment(
          FakePaymentRequest.threeDSRequired().copyWith(
            callbackUrl: 'https://e.com/3ds',
          ),
        ),
        throwsA(isA<PaymentNetworkException>()),
      );
    });
  });
}

class _ThrowingClient implements NetworkClient {
  Never _fail() => throw TimeoutException('simulated');

  @override
  Future<NetworkResponse> get(
    String url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) async => _fail();

  @override
  Future<NetworkResponse> post(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) async => _fail();

  @override
  Future<NetworkResponse> put(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) async => _fail();

  @override
  Future<NetworkResponse> delete(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) async => _fail();

  @override
  Future<NetworkResponse> postForm(
    String url, {
    Map<String, String>? headers,
    Map<String, String>? fields,
    Duration? timeout,
  }) async => _fail();

  @override
  void dispose() {}
}
