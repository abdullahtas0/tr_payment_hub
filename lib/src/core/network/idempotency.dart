/// Idempotency keys and retry safety.
library;

import 'dart:async';
import 'dart:math';

final Random _random = Random.secure();

/// Generates a random UUID v4 (RFC 9562), used as idempotency key and
/// conversation id.
String generateUuidV4() {
  final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// Marks which outgoing calls may be repeated automatically.
///
/// Payment, 3DS initialization, refund and cancel calls are not idempotent:
/// if they time out the request may already have been processed, so they are
/// sent exactly once and the outcome becomes `PaymentStatus.unknown`.
/// Read-only calls (status, installments, BIN, saved cards) run inside
/// [retryable] and may be retried by `ResilientNetworkClient`.
abstract final class RequestSafety {
  static const Symbol _key = #trPaymentHubRetryable;

  /// Runs [body] so that HTTP calls made inside it may be retried.
  static Future<T> retryable<T>(Future<T> Function() body) =>
      runZoned(body, zoneValues: {_key: true});

  /// Whether the current call runs inside [retryable].
  static bool get isRetryable => Zone.current[_key] == true;
}
