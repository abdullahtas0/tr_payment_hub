import 'dart:async';

import 'package:test/test.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

void main() {
  group('PaymentStatus transitions', () {
    test('every state has a transition entry', () {
      for (final s in PaymentStatus.values) {
        expect(paymentStatusTransitions.containsKey(s), isTrue, reason: s.name);
      }
    });

    test('happy paths are allowed', () {
      var s = PaymentStatus.created;
      s = s.transitionTo(PaymentStatus.requiresAction);
      s = s.transitionTo(PaymentStatus.processing);
      s = s.transitionTo(PaymentStatus.succeeded);
      s = s.transitionTo(PaymentStatus.partiallyRefunded);
      s = s.transitionTo(PaymentStatus.partiallyRefunded);
      s = s.transitionTo(PaymentStatus.refunded);
      expect(s, PaymentStatus.refunded);
      expect(s.isTerminal, isTrue);
    });

    test('unknown can be resolved by a status query', () {
      expect(
        PaymentStatus.unknown.transitionTo(PaymentStatus.succeeded),
        PaymentStatus.succeeded,
      );
      expect(
        PaymentStatus.unknown.canTransitionTo(PaymentStatus.failed),
        isTrue,
      );
      expect(
        PaymentStatus.unknown.canTransitionTo(PaymentStatus.refunded),
        isFalse,
      );
    });

    test('invalid transitions throw StateError', () {
      expect(
        () => PaymentStatus.failed.transitionTo(PaymentStatus.succeeded),
        throwsStateError,
      );
      expect(
        () => PaymentStatus.created.transitionTo(PaymentStatus.refunded),
        throwsStateError,
      );
      expect(
        () => PaymentStatus.refunded.transitionTo(PaymentStatus.succeeded),
        throwsStateError,
      );
      expect(
        () => PaymentStatus.canceled.transitionTo(PaymentStatus.processing),
        throwsStateError,
      );
    });

    test('terminal and paid flags', () {
      expect(PaymentStatus.values.where((s) => s.isTerminal).toSet(), {
        PaymentStatus.failed,
        PaymentStatus.refunded,
        PaymentStatus.canceled,
      });
      expect(PaymentStatus.succeeded.isPaid, isTrue);
      expect(PaymentStatus.unknown.isPaid, isFalse);
    });

    test('3.x names are still parsed', () {
      expect(PaymentStatus.fromName('pending'), PaymentStatus.processing);
      expect(PaymentStatus.fromName('success'), PaymentStatus.succeeded);
      expect(PaymentStatus.fromName('refunded'), PaymentStatus.refunded);
      expect(PaymentStatus.fromName('???'), PaymentStatus.unknown);
      expect(PaymentStatus.fromName(null), PaymentStatus.unknown);
    });
  });

  group('idempotency keys', () {
    final uuidV4 = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );

    test('generated keys are UUID v4 and unique', () {
      final keys = List.generate(200, (_) => generateUuidV4()).toSet();
      expect(keys, hasLength(200));
      expect(keys.every(uuidV4.hasMatch), isTrue);
    });

    test('a request without a key gets one stable generated key', () {
      final request = FakePaymentRequest.simple();
      final key = request.effectiveIdempotencyKey;
      expect(key, matches(uuidV4));
      expect(request.effectiveIdempotencyKey, key);
      expect(request.toJson()['idempotencyKey'], key);
      expect(FakePaymentRequest.simple().effectiveIdempotencyKey, isNot(key));
    });

    test('an explicit key is kept, also through JSON', () {
      final request = FakePaymentRequest.simple().copyWith(
        idempotencyKey: 'order-42-attempt-1',
      );
      expect(request.effectiveIdempotencyKey, 'order-42-attempt-1');
      final back = PaymentRequest.fromJson(request.toJson());
      expect(back.idempotencyKey, 'order-42-attempt-1');

      const refund = RefundRequest(
        transactionId: 'T1',
        total: Money.minor(100, Currency.tryLira),
        idempotencyKey: 'refund-1',
      );
      expect(
        RefundRequest.fromJson(refund.toJson()).idempotencyKey,
        'refund-1',
      );
      expect(
        const RefundRequest(
          transactionId: 'T1',
          total: Money.minor(100, Currency.tryLira),
        ).effectiveIdempotencyKey,
        matches(uuidV4),
      );
    });
  });

  group('no automatic retry for payment calls', () {
    late _CountingTimeoutClient client;
    late IyzicoProvider provider;

    setUp(() async {
      client = _CountingTimeoutClient();
      provider = IyzicoProvider(
        networkClient: client,
        resilienceConfig: const ResilienceConfig(
          retryConfig: RetryConfig(
            maxAttempts: 5,
            initialDelay: Duration(milliseconds: 1),
          ),
          enableCircuitBreaker: false,
        ),
      );
      await provider.initialize(
        const IyzicoConfig(merchantId: 'm', apiKey: 'a', secretKey: 's'),
      );
    });

    test('a timed-out createPayment is sent exactly once', () async {
      final error = await provider
          .createPayment(FakePaymentRequest.simple())
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(error, isA<PaymentNetworkException>());
      expect(
        (error! as PaymentNetworkException).paymentStatus,
        PaymentStatus.unknown,
      );
      expect(client.calls, 1);
    });

    test('a timed-out refund is sent exactly once', () async {
      await expectLater(
        provider.refund(
          const RefundRequest(
            transactionId: 'T1',
            total: Money.minor(100, Currency.tryLira),
          ),
        ),
        throwsA(isA<PaymentNetworkException>()),
      );
      expect(client.calls, 1);
    });

    test('a status query is retried', () async {
      await expectLater(
        provider.getPaymentStatus('T1'),
        throwsA(isA<PaymentNetworkException>()),
      );
      expect(client.calls, 5);
    });
  });
}

class _CountingTimeoutClient implements NetworkClient {
  int calls = 0;

  Never _fail() {
    calls++;
    throw TimeoutException('simulated');
  }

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
