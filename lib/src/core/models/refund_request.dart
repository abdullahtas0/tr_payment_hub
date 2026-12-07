import 'package:meta/meta.dart';

import '../enums.dart';
import '../exceptions/validation_exception.dart';
import '../network/idempotency.dart';
import 'money.dart';

/// Request model for processing refunds.
///
/// Supports both full and partial refunds. The [amount] can be less than
/// or equal to the original transaction amount for partial refunds.
///
/// ## Example
///
/// ```dart
/// // Full refund
/// final fullRefund = RefundRequest(
///   transactionId: 'TXN_123456',
///   amount: 100.0,
///   reason: 'Customer requested cancellation',
/// );
///
/// // Partial refund
/// final partialRefund = RefundRequest(
///   transactionId: 'TXN_123456',
///   amount: 25.0, // Refund only 25 TL of original 100 TL
///   reason: 'Partial return - damaged item',
/// );
///
/// final result = await provider.refund(fullRefund);
/// if (result.isSuccess) {
///   print('Refunded: ${result.refundedAmount}');
/// }
/// ```
///
/// ## Important Notes
///
/// * Refunds can only be processed for successful payments
/// * Multiple partial refunds are allowed until the full amount is refunded
/// * Refund processing time varies by provider (typically 3-10 business days)
@immutable
class RefundRequest {
  /// Creates a new [RefundRequest] instance.
  const RefundRequest({
    required this.transactionId,
    required this.total,
    this.ip,
    this.reason,
    this.metadata,
    this.idempotencyKey,
  });

  /// Creates a [RefundRequest] instance from a JSON map.
  factory RefundRequest.fromJson(Map<String, dynamic> json) => RefundRequest(
    transactionId: json['transactionId'] as String,
    total: json['total'] is Map<String, dynamic>
        ? Money.fromJson(json['total'] as Map<String, dynamic>)
        : Money.fromDouble(
            (json['amount'] as num).toDouble(),
            Currency.values.firstWhere(
              (e) => e.name == json['currency'],
              orElse: () => Currency.tryLira,
            ),
          ),
    ip: json['ip'] as String?,
    reason: json['reason'] as String?,
    metadata: json['metadata'] as Map<String, dynamic>?,
    idempotencyKey: json['idempotencyKey'] as String?,
  );

  /// The transaction ID of the original payment.
  ///
  /// This is the `transactionId` from the original PaymentResult.
  /// For iyzico, this is typically the `paymentTransactionId`.
  /// For PayTR, this is the `merchant_oid`.
  final String transactionId;

  /// Amount to refund, in the currency of the original transaction.
  ///
  /// Must be greater than 0 and less than or equal to the remaining
  /// refundable amount of the original transaction.
  final Money total;

  /// Currency of the refund (taken from [total]).
  Currency get currency => total.currency;

  /// Amount to refund as a `double`.
  @Deprecated('Use total (Money). Will be removed in 5.0.')
  double get amount => total.toDouble();

  /// IP address of the user or admin initiating the refund.
  ///
  /// Optional but recommended for audit purposes.
  final String? ip;

  /// Reason for the refund.
  ///
  /// Optional but recommended for record-keeping and customer service.
  /// Will be stored in provider records.
  final String? reason;

  /// Additional metadata for the refund.
  ///
  /// Provider-specific data or custom fields for your records.
  final Map<String, dynamic>? metadata;

  static final Expando<String> _generatedKeys = Expando('idempotencyKey');

  /// Idempotency key sent with this request.
  ///
  /// When `null`, [effectiveIdempotencyKey] generates a random UUID v4 once
  /// per request object. Reuse the same key when you repeat a request whose
  /// outcome is `PaymentStatus.unknown`.
  final String? idempotencyKey;

  /// [idempotencyKey], or a UUID v4 generated once for this object.
  String get effectiveIdempotencyKey =>
      idempotencyKey ?? (_generatedKeys[this] ??= generateUuidV4());

  /// IP address regex pattern (IPv4)
  static final _ipRegex = RegExp(
    r'^((25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)$',
  );

  /// Maximum allowed refund amount, in minor units.
  static const int maxAmountMinor = 99999999;

  /// Maximum allowed refund amount
  @Deprecated('Use maxAmountMinor. Will be removed in 5.0.')
  static const double maxAmount = 999999.99;

  /// Validates the refund request and throws [ValidationException] if invalid.
  ///
  /// Validates:
  /// * Transaction ID is not empty
  /// * Amount is positive and within limits
  /// * IP (if provided) is valid format
  ///
  /// Throws [ValidationException] with all validation errors.
  void validate() {
    final errors = <String>[];

    // Transaction ID validation
    if (transactionId.isEmpty) {
      errors.add('transactionId cannot be empty');
    }

    // Amount validation
    if (total.minor <= 0) {
      errors.add('refund amount must be greater than 0');
    } else if (total.minor > maxAmountMinor) {
      errors.add(
        'refund amount cannot exceed ${Money.minor(maxAmountMinor, currency)}',
      );
    }

    // IP validation (if provided)
    if (ip != null && ip!.isNotEmpty) {
      if (!_ipRegex.hasMatch(ip!) && ip != '127.0.0.1' && ip != '::1') {
        errors.add('IP format is invalid');
      }
    }

    if (errors.isNotEmpty) {
      throw ValidationException(errors: errors);
    }
  }

  /// Converts this instance to a JSON-compatible map.
  Map<String, dynamic> toJson() => {
    'transactionId': transactionId,
    'total': total.toJson(),
    if (ip != null) 'ip': ip,
    if (reason != null) 'reason': reason,
    if (metadata != null) 'metadata': metadata,
    'idempotencyKey': effectiveIdempotencyKey,
  };

  /// Creates a copy of this instance with the given fields replaced.
  RefundRequest copyWith({
    String? transactionId,
    Money? total,
    String? ip,
    String? reason,
    Map<String, dynamic>? metadata,
    String? idempotencyKey,
  }) => RefundRequest(
    transactionId: transactionId ?? this.transactionId,
    total: total ?? this.total,
    ip: ip ?? this.ip,
    reason: reason ?? this.reason,
    metadata: metadata ?? this.metadata,
    idempotencyKey: idempotencyKey ?? this.idempotencyKey,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RefundRequest &&
          runtimeType == other.runtimeType &&
          transactionId == other.transactionId &&
          total == other.total &&
          ip == other.ip &&
          reason == other.reason;

  @override
  int get hashCode => Object.hash(transactionId, total, ip, reason);

  @override
  String toString() =>
      'RefundRequest(transactionId: $transactionId, total: $total)';
}
