import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/capabilities.dart';
import '../core/enums.dart';
import '../core/exceptions/payment_exception.dart';
import '../core/models/basket_item.dart';
import '../core/models/hosted_checkout.dart';
import '../core/models/money.dart';
import '../core/models/payment_result.dart';
import '../core/models/refund_request.dart';
import '../core/network/idempotency.dart';
import '../core/payment_provider.dart';
import '../core/state/payment_state.dart';
import '../protocol/checkout_session.dart';
import '../protocol/next_action.dart';
import '../protocol/webhook_event.dart';
import '../providers/iyzico/iyzico_error_mapper.dart';
import '../providers/iyzico/iyzico_provider.dart';
import '../providers/paytr/paytr_error_mapper.dart';
import '../providers/paytr/paytr_mapper.dart';
import 'session_store.dart';

/// An order as the merchant backend knows it. Its [amount] is the only
/// amount the server charges; the client's amount is only compared with it.
final class ServerOrder {
  /// Creates an order.
  const ServerOrder({required this.orderId, required this.amount, this.basket});

  /// Merchant order id.
  final String orderId;

  /// Amount to charge.
  final Money amount;

  /// Basket lines; when `null` the client's basket is used and must add up
  /// to [amount].
  final List<BasketItem>? basket;
}

/// Looks an order up in the merchant's database.
typedef OrderLookup = FutureOr<ServerOrder?> Function(String orderId);

/// Delivers merchant webhooks.
abstract interface class WebhookSender {
  /// Sends [event]; failures are the sender's business (retry, log).
  Future<void> send(WebhookEvent event);
}

/// Posts webhook events as JSON with a `Trph-Signature` header.
final class HttpWebhookSender implements WebhookSender {
  /// Creates a sender for [url] signing with [secret].
  HttpWebhookSender({
    required this.url,
    required this.secret,
    http.Client? client,
  }) : _client = client ?? http.Client();

  /// Merchant webhook URL.
  final Uri url;

  /// Signing secret.
  final String secret;

  final http.Client _client;

  @override
  Future<void> send(WebhookEvent event) async {
    final body = jsonEncode(event.toJson());
    await _client.post(
      url,
      headers: {
        'content-type': 'application/json',
        WebhookSignature.header: WebhookSignature.sign(
          secret: secret,
          body: body,
          timestamp: DateTime.now(),
        ),
      },
      body: body,
    );
  }
}

/// An error with an HTTP status, raised by [TrPaymentServer].
final class TrServerException implements Exception {
  /// Creates an exception.
  const TrServerException(this.statusCode, this.code, this.message);

  /// HTTP status code.
  final int statusCode;

  /// Machine-readable code.
  final String code;

  /// Description.
  final String message;

  /// Protocol error body.
  Map<String, dynamic> toJson() => {
    'error': {'code': code, 'message': message},
  };

  @override
  String toString() => 'TrServerException($statusCode, $code): $message';
}

/// Result of a provider callback: the session, and what to answer the
/// provider (PayTR expects the text `OK`; iyzico redirects the customer).
final class CallbackOutcome {
  /// Creates an outcome.
  const CallbackOutcome({required this.session, this.redirectTo});

  /// The session after the callback.
  final CheckoutSession session;

  /// Where to send the customer's browser, if the callback came through it.
  final Uri? redirectTo;
}

/// Merchant-side checkout server of the TR Payment Hub protocol v1.
///
/// * Creates hosted checkout sessions; the amount comes from [orderLookup].
/// * Verifies provider callbacks (PayTR hash, iyzico signed retrieve),
///   compares the amount with the session and moves the session through
///   the [PaymentStatus] state machine exactly once.
/// * Sends one signed merchant webhook per state change.
/// * Resolves `unknown` sessions by querying the provider.
///
/// Serve it over HTTP with `trphHandler` from
/// `package:tr_payment_hub/server.dart`.
final class TrPaymentServer {
  /// Creates a server.
  ///
  /// [providers] must be initialized and implement [PaymentHostedCheckout].
  /// [publicBaseUrl] is the public URL of this server; provider callbacks
  /// go to `<publicBaseUrl>/v1/providers/<provider>/callback`.
  TrPaymentServer({
    required Map<ProviderType, PaymentProvider> providers,
    required this.orderLookup,
    required this.publicBaseUrl,
    SessionStore? store,
    this.webhooks,
    ProviderType? defaultProvider,
    DateTime Function()? clock,
  }) : _providers = Map.unmodifiable(providers),
       store = store ?? InMemorySessionStore(),
       _clock = clock ?? DateTime.now,
       defaultProvider = defaultProvider ?? providers.keys.first {
    for (final p in providers.values) {
      if (p is! PaymentHostedCheckout) {
        throw ArgumentError(
          '${p.providerType.name} does not support hosted checkout',
        );
      }
    }
  }

  final Map<ProviderType, PaymentProvider> _providers;

  /// Order lookup (source of truth for amounts).
  final OrderLookup orderLookup;

  /// Public base URL of this server.
  final Uri publicBaseUrl;

  /// Session storage.
  final SessionStore store;

  /// Merchant webhook sender.
  final WebhookSender? webhooks;

  /// Provider used when the client gives no (usable) hint.
  final ProviderType defaultProvider;

  final DateTime Function() _clock;
  final _locks = <String, Future<void>>{};

  /// Configured providers.
  Iterable<ProviderType> get providers => _providers.keys;

  /// Callback URL for [provider].
  Uri callbackUrl(ProviderType provider) => publicBaseUrl.resolve(
    '${publicBaseUrl.path.endsWith('/') ? '' : '${publicBaseUrl.path}/'}'
    'v1/providers/${provider.name}/callback',
  );

  /// Creates (or, for a repeated idempotency key, returns) a session.
  Future<CheckoutSession> createSession(CreateSessionRequest request) async {
    try {
      request.validate();
    } on ValidationException catch (e) {
      throw TrServerException(400, 'validation_error', e.message);
    }
    final existing = await store.byIdempotencyKey(request.idempotencyKey);
    if (existing != null) {
      if (existing.session.orderId != request.orderId) {
        throw const TrServerException(
          409,
          'idempotency_conflict',
          'idempotencyKey was used for another order',
        );
      }
      return existing.session;
    }

    final order = await orderLookup(request.orderId);
    if (order == null) {
      throw const TrServerException(404, 'order_not_found', 'Unknown order');
    }
    if (order.amount != request.amount) {
      throw const TrServerException(
        409,
        'amount_mismatch',
        'Amount differs from the server-side order',
      );
    }

    final providerType =
        request.providerHint != null &&
            _providers.containsKey(request.providerHint)
        ? request.providerHint!
        : defaultProvider;
    final provider = _providers[providerType]!;
    final id = 'cs${generateUuidV4().replaceAll('-', '')}';

    final HostedCheckoutSession hosted;
    try {
      hosted = await (provider as PaymentHostedCheckout).createHostedCheckout(
        CheckoutRequest(
          // The session id doubles as provider order id (PayTR merchant_oid,
          // iyzico basketId), so callbacks map back to the session.
          orderId: id,
          total: order.amount,
          buyer: request.buyer,
          basketItems: order.basket ?? request.basket,
          callbackUrl: callbackUrl(providerType).toString(),
          idempotencyKey: request.idempotencyKey,
        ),
      );
    } on ValidationException catch (e) {
      throw TrServerException(400, 'validation_error', e.message);
    } on PaymentNetworkException catch (e) {
      throw TrServerException(502, e.code, e.message);
    } on PaymentException catch (e) {
      throw TrServerException(502, e.code, e.message);
    }

    final session = CheckoutSession(
      id: id,
      orderId: order.orderId,
      status: PaymentStatus.created.transitionTo(PaymentStatus.requiresAction),
      amount: order.amount,
      provider: providerType,
      nextAction: NextAction.redirect(hosted.url),
      createdAt: _clock().toUtc(),
      expiresAt: hosted.expiresAt,
    );
    await store.save(
      StoredSession(
        session: session,
        idempotencyKey: request.idempotencyKey,
        providerRef: hosted.transactionId,
        returnUrl: request.returnUrl,
      ),
    );
    return session;
  }

  /// Session by id, or `null`.
  Future<CheckoutSession?> getSession(String id) async =>
      (await store.byId(id))?.session;

  /// Handles a provider callback with the posted [fields].
  ///
  /// Throws [TrServerException] (400) for an unknown session, a forged
  /// callback or an amount mismatch; the session does not change then.
  /// A repeated callback returns the session unchanged.
  Future<CallbackOutcome> handleCallback(
    ProviderType provider,
    Map<String, String> fields,
  ) async {
    final adapter = _providers[provider];
    if (adapter == null) {
      throw TrServerException(404, 'provider_not_configured', provider.name);
    }
    return switch (provider) {
      ProviderType.paytr => _paytrCallback(adapter, fields),
      ProviderType.iyzico => _iyzicoCallback(adapter as IyzicoProvider, fields),
      _ => throw TrServerException(
        400,
        'provider_unverified',
        '${provider.name} callbacks are not supported',
      ),
    };
  }

  Future<CallbackOutcome> _paytrCallback(
    PaymentProvider adapter,
    Map<String, String> fields,
  ) async {
    final oid = fields['merchant_oid'] ?? '';
    final stored = await store.byProviderRef(ProviderType.paytr, oid);
    if (stored == null) {
      throw const TrServerException(400, 'unknown_session', 'Unknown order');
    }
    return _locked(stored.id, () async {
      final PaymentResult result;
      try {
        // Verifies the notification hash (fail closed).
        result = await adapter.complete3DSPayment(oid, callbackData: fields);
      } on PaymentException catch (e) {
        throw TrServerException(400, e.code, e.message);
      }
      // payment_amount is the order amount in kuruş; total_amount may be
      // higher (installment interest).
      // https://dev.paytr.com/iframe-api/iframe-api-2-adim
      final ordered = PayTRMapper.callbackMoney(fields, 'payment_amount');
      if (ordered != null && ordered != stored.session.amount) {
        throw const TrServerException(
          400,
          'amount_mismatch',
          'Callback amount differs from the session',
        );
      }
      await _apply(
        stored,
        result.isSuccess ? PaymentStatus.succeeded : PaymentStatus.failed,
        failureCode: result.isSuccess
            ? null
            : canonicalFailureCode(ProviderType.paytr, result),
        paymentRef: oid,
      );
      return CallbackOutcome(session: stored.session);
    });
  }

  Future<CallbackOutcome> _iyzicoCallback(
    IyzicoProvider adapter,
    Map<String, String> fields,
  ) async {
    final token = fields['token'] ?? '';
    final stored = await store.byProviderRef(ProviderType.iyzico, token);
    if (stored == null) {
      throw const TrServerException(400, 'unknown_session', 'Unknown token');
    }
    return _locked(stored.id, () async {
      await _resolveIyzico(adapter, stored);
      return CallbackOutcome(
        session: stored.session,
        redirectTo: _returnUri(stored),
      );
    });
  }

  /// Retrieves an iyzico Checkout Form result (signed) and applies it.
  Future<void> _resolveIyzico(
    IyzicoProvider adapter,
    StoredSession stored,
  ) async {
    final PaymentResult result;
    try {
      result = await adapter.retrieveHostedCheckout(stored.providerRef);
    } on PaymentNetworkException {
      await _apply(stored, PaymentStatus.unknown);
      return;
    } on PaymentException catch (e) {
      throw TrServerException(400, e.code, e.message);
    }
    if (result.isSuccess) {
      final charged = Money.fromDouble(
        result.amount ?? 0,
        stored.session.amount.currency,
      );
      if (charged != stored.session.amount) {
        throw const TrServerException(
          400,
          'amount_mismatch',
          'Provider amount differs from the session',
        );
      }
    }
    await _apply(
      stored,
      result.isSuccess ? PaymentStatus.succeeded : PaymentStatus.failed,
      failureCode: result.isSuccess
          ? null
          : canonicalFailureCode(ProviderType.iyzico, result),
      paymentRef: result.isSuccess ? result.transactionId : null,
    );
  }

  /// Queries the provider for a session in `unknown` (or still waiting)
  /// state and applies the answer.
  Future<CheckoutSession> resolve(String id) async {
    final stored = await store.byId(id);
    if (stored == null) {
      throw const TrServerException(404, 'session_not_found', 'Unknown id');
    }
    return _locked(id, () async {
      final status = stored.session.status;
      if (status != PaymentStatus.unknown &&
          status != PaymentStatus.requiresAction &&
          status != PaymentStatus.processing) {
        return stored.session;
      }
      final adapter = _providers[stored.provider]!;
      if (adapter is IyzicoProvider) {
        await _resolveIyzico(adapter, stored);
      } else {
        final PaymentStatus answer;
        try {
          answer = await adapter.getPaymentStatus(stored.providerRef);
        } on PaymentNetworkException {
          return stored.session;
        }
        if (answer != status && status.canTransitionTo(answer)) {
          await _apply(stored, answer, paymentRef: stored.providerRef);
        }
      }
      return stored.session;
    });
  }

  /// Refunds a succeeded session; [CreateRefundRequest.amount] `null`
  /// refunds the rest. A repeated idempotency key does not refund again.
  Future<CheckoutSession> refund(String id, CreateRefundRequest request) async {
    final stored = await store.byId(id);
    if (stored == null) {
      throw const TrServerException(404, 'session_not_found', 'Unknown id');
    }
    return _locked(id, () async {
      if (stored.refundKeys.contains(request.idempotencyKey)) {
        return stored.session;
      }
      final session = stored.session;
      if (session.status != PaymentStatus.succeeded &&
          session.status != PaymentStatus.partiallyRefunded) {
        throw TrServerException(
          409,
          'invalid_state',
          'Cannot refund a ${session.status.name} session',
        );
      }
      final refunded =
          session.refundedAmount ?? Money.zero(session.amount.currency);
      final remaining = session.amount - refunded;
      final amount = request.amount ?? remaining;
      if (amount.minor <= 0 || amount > remaining) {
        throw const TrServerException(
          400,
          'invalid_amount',
          'Refund amount exceeds the remaining amount',
        );
      }
      final adapter = _providers[stored.provider]!;
      final RefundResult result;
      try {
        result = await adapter.refund(
          RefundRequest(
            transactionId: stored.paymentRef ?? stored.providerRef,
            total: amount,
            reason: request.reason,
            idempotencyKey: request.idempotencyKey,
          ),
        );
      } on PaymentException catch (e) {
        throw TrServerException(502, e.code, e.message);
      }
      if (!result.isSuccess) {
        throw TrServerException(
          502,
          result.errorCode ?? 'refund_failed',
          result.errorMessage ?? 'Refund failed',
        );
      }
      stored.refundKeys.add(request.idempotencyKey);
      final total = refunded + amount;
      await _apply(
        stored,
        total == session.amount
            ? PaymentStatus.refunded
            : PaymentStatus.partiallyRefunded,
        refundedAmount: total,
      );
      return stored.session;
    });
  }

  /// Provider-neutral failure code of a failed [result] (e.g.
  /// `insufficient_funds`, `threeds_failed`), as `PaymentMessages` and the
  /// protocol's `failureCode` use them; `unknown_error` when unmapped.
  static String canonicalFailureCode(
    ProviderType provider,
    PaymentResult result,
  ) {
    final code = result.errorCode ?? 'unknown';
    final message = result.errorMessage ?? '';
    return switch (provider) {
      ProviderType.iyzico => IyzicoErrorMapper.mapError(
        errorCode: code,
        errorMessage: message,
      ).code,
      ProviderType.paytr => PayTRErrorMapper.mapError(
        errorCode: code,
        errorMessage: message,
      ).code,
      _ => code,
    };
  }

  /// Capability tables of the configured providers (protocol JSON).
  Map<String, dynamic> capabilitiesJson() => {
    'providers': {
      for (final MapEntry(key: type, value: p) in _providers.entries)
        type.name: {
          for (final c in Capability.values)
            c.name: {
              'support': p.capabilities[c].support.name,
              'reason': p.capabilities[c].reason,
            },
        },
    },
  };

  Uri _returnUri(StoredSession stored) {
    final uri = Uri.parse(stored.returnUrl);
    return uri.replace(
      queryParameters: {...uri.queryParameters, 'session': stored.id},
    );
  }

  /// Moves [stored] to [next] (no-op for a repeated state) and sends one
  /// webhook per change.
  Future<void> _apply(
    StoredSession stored,
    PaymentStatus next, {
    String? failureCode,
    String? paymentRef,
    Money? refundedAmount,
  }) async {
    final current = stored.session.status;
    final repeatsRefund =
        next == PaymentStatus.partiallyRefunded && refundedAmount != null;
    if (current == next && !repeatsRefund) return;
    if (!current.canTransitionTo(next)) {
      // A late or duplicate callback after a final state: ignore it.
      return;
    }
    stored
      ..session = stored.session.copyWith(
        status: next,
        nextAction: const NextAction.none(),
        failureCode: failureCode,
        refundedAmount: refundedAmount,
      )
      ..paymentRef = paymentRef ?? stored.paymentRef;
    await store.save(stored);
    final type = switch (next) {
      PaymentStatus.succeeded => WebhookEventType.sessionSucceeded,
      PaymentStatus.failed => WebhookEventType.sessionFailed,
      PaymentStatus.refunded ||
      PaymentStatus.partiallyRefunded ||
      PaymentStatus.canceled => WebhookEventType.sessionRefunded,
      PaymentStatus.unknown => WebhookEventType.sessionUnknown,
      _ => null,
    };
    if (type != null && webhooks != null) {
      await webhooks!.send(
        WebhookEvent(
          id: 'evt${generateUuidV4().replaceAll('-', '')}',
          type: type,
          data: stored.session,
          createdAt: _clock().toUtc(),
        ),
      );
    }
  }

  /// Runs [body] after earlier work on the same session finished.
  Future<T> _locked<T>(String id, Future<T> Function() body) async {
    final previous = _locks[id] ?? Future<void>.value();
    final completer = Completer<void>();
    _locks[id] = completer.future;
    try {
      await previous;
      return await body();
    } finally {
      completer.complete();
      if (identical(_locks[id], completer.future)) _locks.remove(id)?.ignore();
    }
  }
}
