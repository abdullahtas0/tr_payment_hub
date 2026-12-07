import '../core/enums.dart';
import '../protocol/checkout_session.dart';

/// A checkout session plus the server-side data that never leaves the
/// merchant backend.
final class StoredSession {
  /// Creates a stored session.
  StoredSession({
    required this.session,
    required this.idempotencyKey,
    required this.providerRef,
    required this.returnUrl,
    this.paymentRef,
    Set<String>? refundKeys,
  }) : refundKeys = refundKeys ?? <String>{};

  /// The public session.
  CheckoutSession session;

  /// Key of the create request.
  final String idempotencyKey;

  /// Provider reference of the hosted page (PayTR `merchant_oid`, iyzico
  /// Checkout Form token).
  final String providerRef;

  /// Where the customer goes back after the hosted page.
  final String returnUrl;

  /// Provider payment id used for refunds (iyzico `paymentId`; PayTR uses
  /// [providerRef]).
  String? paymentRef;

  /// Idempotency keys of processed refunds.
  final Set<String> refundKeys;

  /// Session id.
  String get id => session.id;

  /// Provider of the session.
  ProviderType get provider => session.provider;
}

/// Storage for checkout sessions. Implement it on your database; use
/// [InMemorySessionStore] for tests and single-instance demos.
abstract interface class SessionStore {
  /// Session by id.
  Future<StoredSession?> byId(String id);

  /// Session created with [idempotencyKey].
  Future<StoredSession?> byIdempotencyKey(String idempotencyKey);

  /// Session by provider reference (PayTR `merchant_oid`, iyzico token).
  Future<StoredSession?> byProviderRef(ProviderType provider, String ref);

  /// Inserts or replaces [session].
  Future<void> save(StoredSession session);
}

/// [SessionStore] kept in memory (lost on restart; not shared between
/// instances).
final class InMemorySessionStore implements SessionStore {
  final _byId = <String, StoredSession>{};

  @override
  Future<StoredSession?> byId(String id) async => _byId[id];

  @override
  Future<StoredSession?> byIdempotencyKey(String idempotencyKey) async {
    for (final s in _byId.values) {
      if (s.idempotencyKey == idempotencyKey) return s;
    }
    return null;
  }

  @override
  Future<StoredSession?> byProviderRef(
    ProviderType provider,
    String ref,
  ) async {
    for (final s in _byId.values) {
      if (s.provider == provider && s.providerRef == ref) return s;
    }
    return null;
  }

  @override
  Future<void> save(StoredSession session) async => _byId[session.id] = session;
}
