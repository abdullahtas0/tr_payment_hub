import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';

import '../utils/security_utils.dart';
import 'checkout_session.dart';

/// Merchant webhook event types.
enum WebhookEventType {
  /// The payment succeeded.
  sessionSucceeded('session.succeeded'),

  /// The payment failed.
  sessionFailed('session.failed'),

  /// The payment was (partially) refunded or canceled.
  sessionRefunded('session.refunded'),

  /// The outcome is unknown; the server keeps querying the provider.
  sessionUnknown('session.unknown');

  const WebhookEventType(this.wireName);

  /// Name on the wire, e.g. `session.succeeded`.
  final String wireName;

  /// Parses a wire name.
  static WebhookEventType fromWire(String name) =>
      values.firstWhere((t) => t.wireName == name);
}

/// A webhook sent by `TrPaymentServer` to the merchant backend.
@immutable
final class WebhookEvent {
  /// Creates an event.
  const WebhookEvent({
    required this.id,
    required this.type,
    required this.data,
    required this.createdAt,
  });

  /// Creates an event from [toJson] output.
  factory WebhookEvent.fromJson(Map<String, dynamic> json) => WebhookEvent(
    id: json['id'] as String,
    type: WebhookEventType.fromWire(json['type'] as String),
    data: CheckoutSession.fromJson(json['data'] as Map<String, dynamic>),
    createdAt: DateTime.parse(json['createdAt'] as String),
  );

  /// Event id (unique; use it to drop duplicates).
  final String id;

  /// Event type.
  final WebhookEventType type;

  /// The session after the change.
  final CheckoutSession data;

  /// Creation time (UTC).
  final DateTime createdAt;

  /// JSON representation.
  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.wireName,
    'data': data.toJson(),
    'createdAt': createdAt.toUtc().toIso8601String(),
  };
}

/// `Trph-Signature` header: `t=<unix seconds>,v1=<hex>` where
/// `hex = HMAC_SHA256(secret, "<t>.<raw body>")`.
abstract final class WebhookSignature {
  /// Header name.
  static const header = 'Trph-Signature';

  /// Default tolerance between the signature time and now.
  static const tolerance = Duration(minutes: 5);

  /// Signs [body] at [timestamp].
  static String sign({
    required String secret,
    required String body,
    required DateTime timestamp,
  }) {
    final t = timestamp.toUtc().millisecondsSinceEpoch ~/ 1000;
    return 't=$t,v1=${_hmac(secret, '$t.$body')}';
  }

  /// Verifies a `Trph-Signature` [headerValue] for [body]. Returns `false`
  /// for a malformed header, a wrong signature, or a timestamp further
  /// than [maxAge] from [now].
  static bool verify({
    required String secret,
    required String body,
    required String headerValue,
    DateTime? now,
    Duration maxAge = tolerance,
  }) {
    int? t;
    final signatures = <String>[];
    for (final part in headerValue.split(',')) {
      final index = part.indexOf('=');
      if (index <= 0) continue;
      final key = part.substring(0, index).trim();
      final value = part.substring(index + 1).trim();
      if (key == 't') t = int.tryParse(value);
      if (key == 'v1') signatures.add(value);
    }
    if (t == null || signatures.isEmpty) return false;
    final current = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    if ((current ~/ 1000 - t).abs() > maxAge.inSeconds) return false;
    final expected = _hmac(secret, '$t.$body');
    return signatures.any((s) => SecurityUtils.constantTimeEquals(expected, s));
  }

  static String _hmac(String secret, String message) => Hmac(
    sha256,
    utf8.encode(secret),
  ).convert(utf8.encode(message)).toString();
}
