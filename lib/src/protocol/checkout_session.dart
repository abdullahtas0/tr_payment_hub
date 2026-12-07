import 'package:meta/meta.dart';

import '../core/enums.dart';
import '../core/exceptions/payment_exception.dart';
import '../core/models/basket_item.dart';
import '../core/models/buyer_info.dart';
import '../core/models/money.dart';
import 'next_action.dart';

/// A checkout session of the TR Payment Hub protocol v1
/// (`protocol/openapi.yaml`).
@immutable
final class CheckoutSession {
  /// Creates a session.
  const CheckoutSession({
    required this.id,
    required this.orderId,
    required this.status,
    required this.amount,
    required this.provider,
    required this.nextAction,
    required this.createdAt,
    this.expiresAt,
    this.refundedAmount,
    this.failureCode,
  });

  /// Creates a session from [toJson] output.
  factory CheckoutSession.fromJson(Map<String, dynamic> json) =>
      CheckoutSession(
        id: json['id'] as String,
        orderId: json['orderId'] as String,
        status: PaymentStatus.fromName(json['status'] as String),
        amount: Money.fromJson(json['amount'] as Map<String, dynamic>),
        provider: ProviderType.values.byName(json['provider'] as String),
        nextAction: NextAction.fromJson(
          json['nextAction'] as Map<String, dynamic>,
        ),
        createdAt: DateTime.parse(json['createdAt'] as String),
        expiresAt: json['expiresAt'] == null
            ? null
            : DateTime.parse(json['expiresAt'] as String),
        refundedAmount: json['refundedAmount'] == null
            ? null
            : Money.fromJson(json['refundedAmount'] as Map<String, dynamic>),
        failureCode: json['failureCode'] as String?,
      );

  /// Session id.
  final String id;

  /// Merchant order id.
  final String orderId;

  /// Payment state.
  final PaymentStatus status;

  /// Amount to charge (from the server-side order, never from the client).
  final Money amount;

  /// Provider that processes the payment.
  final ProviderType provider;

  /// What the client has to do next.
  final NextAction nextAction;

  /// Creation time (UTC).
  final DateTime createdAt;

  /// When the hosted page expires, if known.
  final DateTime? expiresAt;

  /// Total refunded so far, if any.
  final Money? refundedAmount;

  /// Canonical error code when [status] is `failed`.
  final String? failureCode;

  /// Returns a copy with the given fields replaced.
  CheckoutSession copyWith({
    PaymentStatus? status,
    NextAction? nextAction,
    DateTime? expiresAt,
    Money? refundedAmount,
    String? failureCode,
  }) => CheckoutSession(
    id: id,
    orderId: orderId,
    status: status ?? this.status,
    amount: amount,
    provider: provider,
    nextAction: nextAction ?? this.nextAction,
    createdAt: createdAt,
    expiresAt: expiresAt ?? this.expiresAt,
    refundedAmount: refundedAmount ?? this.refundedAmount,
    failureCode: failureCode ?? this.failureCode,
  );

  /// JSON representation.
  Map<String, dynamic> toJson() => {
    'id': id,
    'orderId': orderId,
    'status': status.name,
    'amount': amount.toJson(),
    'provider': provider.name,
    'nextAction': nextAction.toJson(),
    'createdAt': createdAt.toUtc().toIso8601String(),
    if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
    if (refundedAmount != null) 'refundedAmount': refundedAmount!.toJson(),
    'failureCode': ?failureCode,
  };

  @override
  String toString() =>
      'CheckoutSession($id, order: $orderId, ${status.name}, $amount)';
}

/// Body of `POST /v1/sessions`.
@immutable
final class CreateSessionRequest {
  /// Creates a request.
  const CreateSessionRequest({
    required this.orderId,
    required this.amount,
    required this.buyer,
    required this.basket,
    required this.returnUrl,
    required this.idempotencyKey,
    this.providerHint,
  });

  /// Creates a request from [toJson] output.
  factory CreateSessionRequest.fromJson(Map<String, dynamic> json) =>
      CreateSessionRequest(
        orderId: json['orderId'] as String,
        amount: Money.fromJson(json['amount'] as Map<String, dynamic>),
        buyer: BuyerInfo.fromJson(json['buyer'] as Map<String, dynamic>),
        basket: [
          for (final item in json['basket'] as List)
            BasketItem.fromJson(item as Map<String, dynamic>),
        ],
        returnUrl: json['returnUrl'] as String,
        idempotencyKey: json['idempotencyKey'] as String,
        providerHint: json['providerHint'] == null
            ? null
            : ProviderType.values.byName(json['providerHint'] as String),
      );

  /// Merchant order id.
  final String orderId;

  /// Amount the client expects. The server compares it with its own order
  /// and rejects a mismatch.
  final Money amount;

  /// The customer.
  final BuyerInfo buyer;

  /// Basket lines.
  final List<BasketItem> basket;

  /// Where the hosted page sends the customer back to.
  final String returnUrl;

  /// Same key -> same session.
  final String idempotencyKey;

  /// Preferred provider; the server decides.
  final ProviderType? providerHint;

  /// Throws [ValidationException] when the request is incomplete.
  void validate() {
    final errors = <String>[
      if (orderId.trim().isEmpty) 'orderId is required',
      if (amount.minor <= 0) 'amount must be greater than 0',
      if (basket.isEmpty) 'basket cannot be empty',
      if (idempotencyKey.trim().isEmpty) 'idempotencyKey is required',
      if (Uri.tryParse(returnUrl)?.hasScheme != true)
        'returnUrl must be an absolute URL',
    ];
    if (errors.isNotEmpty) throw ValidationException(errors: errors);
  }

  /// JSON representation.
  Map<String, dynamic> toJson() => {
    'orderId': orderId,
    'amount': amount.toJson(),
    'buyer': buyer.toJson(),
    'basket': [for (final item in basket) item.toJson()],
    'returnUrl': returnUrl,
    'idempotencyKey': idempotencyKey,
    if (providerHint != null) 'providerHint': providerHint!.name,
  };
}

/// Body of `POST /v1/sessions/{id}/refunds`.
@immutable
final class CreateRefundRequest {
  /// Creates a refund request; [amount] `null` refunds the rest.
  const CreateRefundRequest({
    required this.idempotencyKey,
    this.amount,
    this.reason,
  });

  /// Creates a request from [toJson] output.
  factory CreateRefundRequest.fromJson(Map<String, dynamic> json) =>
      CreateRefundRequest(
        idempotencyKey: json['idempotencyKey'] as String,
        amount: json['amount'] == null
            ? null
            : Money.fromJson(json['amount'] as Map<String, dynamic>),
        reason: json['reason'] as String?,
      );

  /// Same key -> same refund.
  final String idempotencyKey;

  /// Amount to refund; `null` for the remaining amount.
  final Money? amount;

  /// Free-text reason.
  final String? reason;

  /// JSON representation.
  Map<String, dynamic> toJson() => {
    'idempotencyKey': idempotencyKey,
    if (amount != null) 'amount': amount!.toJson(),
    'reason': ?reason,
  };
}
