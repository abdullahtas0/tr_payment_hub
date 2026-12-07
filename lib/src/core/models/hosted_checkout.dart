import 'package:meta/meta.dart';

import '../enums.dart';
import '../exceptions/validation_exception.dart';
import '../network/idempotency.dart';
import 'basket_item.dart';
import 'buyer_info.dart';
import 'money.dart';
import 'payment_request.dart';

/// A payment on a provider-hosted page (PayTR iFrame, iyzico Checkout Form).
///
/// No card data passes through your app or server, which keeps you in the
/// smallest PCI DSS scope (SAQ A).
@immutable
final class CheckoutRequest {
  /// Creates a hosted checkout request.
  const CheckoutRequest({
    required this.orderId,
    required this.total,
    required this.buyer,
    required this.basketItems,
    this.callbackUrl,
    this.maxInstallment = 0,
    this.locale = 'tr',
    this.timeout = const Duration(minutes: 30),
    this.idempotencyKey,
    this.metadata,
  });

  /// Builds a checkout request from a card [PaymentRequest] (card data is
  /// ignored).
  factory CheckoutRequest.fromPaymentRequest(PaymentRequest request) =>
      CheckoutRequest(
        orderId: request.orderId,
        total: request.effectivePaidTotal,
        buyer: request.buyer,
        basketItems: request.basketItems,
        callbackUrl: request.callbackUrl,
        maxInstallment: request.installment,
        idempotencyKey: request.effectiveIdempotencyKey,
        metadata: request.metadata,
      );

  /// Your order id.
  final String orderId;

  /// Amount to charge.
  final Money total;

  /// The customer.
  final BuyerInfo buyer;

  /// Basket lines; their sum must equal [total].
  final List<BasketItem> basketItems;

  /// Where the provider redirects or posts the result. Providers that use a
  /// fixed notification URL (PayTR) ignore this.
  final String? callbackUrl;

  /// Highest installment count to offer; `0` lets the provider decide,
  /// `1` disables installments.
  final int maxInstallment;

  /// Page language (`tr` or `en`).
  final String locale;

  /// How long the hosted page stays valid.
  final Duration timeout;

  /// Idempotency key; see [effectiveIdempotencyKey].
  final String? idempotencyKey;

  /// Free-form data for your own use.
  final Map<String, dynamic>? metadata;

  static final Expando<String> _generatedKeys = Expando('idempotencyKey');

  /// [idempotencyKey], or a UUID v4 generated once for this object.
  String get effectiveIdempotencyKey =>
      idempotencyKey ?? (_generatedKeys[this] ??= generateUuidV4());

  /// Currency of [total].
  Currency get currency => total.currency;

  /// Throws [ValidationException] when the request is invalid.
  void validate() {
    final errors = <String>[];
    if (orderId.trim().isEmpty) errors.add('orderId cannot be empty');
    if (total.minor <= 0) errors.add('total must be greater than 0');
    if (basketItems.isEmpty) errors.add('basketItems cannot be empty');
    if (basketItems.isNotEmpty) {
      final sum = basketItems.map((i) => i.lineTotal).reduce((a, b) => a + b);
      if (sum.minor != total.minor || sum.currency != total.currency) {
        errors.add('basket total ($sum) must equal total ($total)');
      }
    }
    if (maxInstallment < 0 || maxInstallment > 12) {
      errors.add('maxInstallment must be between 0 and 12');
    }
    if (locale != 'tr' && locale != 'en') errors.add('locale must be tr or en');
    if (errors.isNotEmpty) throw ValidationException(errors: errors);
    buyer.validate();
  }
}

/// A created hosted payment page.
@immutable
final class HostedCheckoutSession {
  /// Creates a session.
  const HostedCheckoutSession({
    required this.provider,
    required this.url,
    required this.token,
    required this.transactionId,
    this.expiresAt,
  });

  /// Creates a session from [toJson] output.
  factory HostedCheckoutSession.fromJson(Map<String, dynamic> json) =>
      HostedCheckoutSession(
        provider: ProviderType.values.byName(json['provider'] as String),
        url: json['url'] as String,
        token: json['token'] as String,
        transactionId: json['transactionId'] as String,
        expiresAt: json['expiresAt'] == null
            ? null
            : DateTime.parse(json['expiresAt'] as String),
      );

  /// Provider that hosts the page.
  final ProviderType provider;

  /// Page URL to open in a browser or web view.
  final String url;

  /// Provider token of the page.
  final String token;

  /// Id used to look the payment up later (PayTR `merchant_oid`, iyzico
  /// checkout token).
  final String transactionId;

  /// When the page stops accepting payments, if known.
  final DateTime? expiresAt;

  /// JSON representation.
  Map<String, dynamic> toJson() => {
    'provider': provider.name,
    'url': url,
    'token': token,
    'transactionId': transactionId,
    if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
  };

  @override
  String toString() =>
      'HostedCheckoutSession(provider: ${provider.name}, '
      'transactionId: $transactionId, expiresAt: $expiresAt)';
}
