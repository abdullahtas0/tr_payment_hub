import 'dart:convert';

import '../../core/enums.dart';
import '../../core/exceptions/payment_exception.dart';
import '../../core/models/basket_item.dart';
import '../../core/models/buyer_info.dart';
import '../../core/models/card_info.dart';
import '../../core/models/hosted_checkout.dart';
import '../../core/models/installment_info.dart';
import '../../core/models/money.dart';
import '../../core/models/payment_request.dart';
import '../../core/models/payment_result.dart';
import '../../core/models/refund_request.dart';
import '../../core/models/saved_card.dart';
import '../../core/models/three_ds_result.dart';
import '../../core/network/idempotency.dart';
import '../../core/utils/payment_utils.dart';
import 'iyzico_error_mapper.dart';

/// Converts between TR Payment Hub models and iyzico API formats.
///
/// This class provides static methods to transform payment requests
/// into iyzico's expected JSON format and parse iyzico responses
/// back into TR Payment Hub's unified models.
///
/// ## Request Mapping
///
/// * [toPaymentRequest] - Non-3DS payment request
/// * [to3DSInitRequest] - 3D Secure initialization request
/// * [toInstallmentRequest] - Installment query request
/// * [toRefundRequest] - Refund request
/// * [toSavedCardPaymentRequest] - Saved card payment request
///
/// ## Response Mapping
///
/// * [fromPaymentResponse] - Payment result
/// * [from3DSInitResponse] - 3DS initialization result
/// * [fromInstallmentResponse] - Installment options
/// * [fromRefundResponse] - Refund result
/// * [fromSavedCardResponse] - Saved card info
///
/// ## Example
///
/// ```dart
/// // Convert payment request to iyzico format
/// final iyzicoRequest = IyzicoMapper.toPaymentRequest(
///   paymentRequest,
///   'conversation_123',
/// );
///
/// // Parse iyzico response
/// final result = IyzicoMapper.fromPaymentResponse(response);
/// ```
///
/// ## iyzico API Reference
///
/// See [iyzico documentation](https://docs.iyzico.com/) for API details.
class IyzicoMapper {
  /// Private constructor - this class only has static methods.
  IyzicoMapper._();

  // ============================================
  // REQUEST MAPPERS
  // ============================================

  /// PaymentRequest'i iyzico formatına çevir (Non-3DS)
  ///
  /// Prices use [PaymentUtils.formatIyzico]. Throws [ValidationException]
  /// when the buyer has no identity (iyzico requires `identityNumber`).
  static Map<String, dynamic> toPaymentRequest(
    PaymentRequest request,
    String conversationId,
  ) => {
    'locale': 'tr',
    'conversationId': conversationId,
    'price': PaymentUtils.formatIyzico(request.total),
    'paidPrice': PaymentUtils.formatIyzico(request.effectivePaidTotal),
    'currency': _mapCurrency(request.currency),
    'installment': request.installment,
    'basketId': request.orderId,
    'paymentChannel': 'WEB',
    'paymentGroup': 'PRODUCT',
    'paymentCard': _mapCard(request.card),
    'buyer': _mapBuyer(request.buyer),
    'shippingAddress': _mapAddress(request.buyer),
    'billingAddress': _mapAddress(request.buyer),
    'basketItems': request.basketItems.map(_mapBasketItem).toList(),
  };

  /// Checkout Form initialize request.
  /// https://docs.iyzico.com/en/payment-methods/checkoutform/cf-implementation/cf-initialize
  static Map<String, dynamic> toCheckoutFormRequest(
    CheckoutRequest request,
    String conversationId,
    String callbackUrl,
  ) => {
    'locale': request.locale,
    'conversationId': conversationId,
    'price': PaymentUtils.formatIyzico(request.total),
    'paidPrice': PaymentUtils.formatIyzico(request.total),
    'currency': _mapCurrency(request.currency),
    'basketId': request.orderId,
    'paymentGroup': 'PRODUCT',
    'callbackUrl': callbackUrl,
    if (request.maxInstallment > 0)
      'enabledInstallments': [
        for (var i = 1; i <= request.maxInstallment; i++) i,
      ],
    'buyer': _mapBuyer(request.buyer),
    'shippingAddress': _mapAddress(request.buyer),
    'billingAddress': _mapAddress(request.buyer),
    'basketItems': request.basketItems.map(_mapBasketItem).toList(),
  };

  /// PaymentRequest'i iyzico 3DS formatına çevir
  static Map<String, dynamic> to3DSInitRequest(
    PaymentRequest request,
    String conversationId,
    String callbackUrl,
  ) {
    final baseRequest = toPaymentRequest(request, conversationId);
    baseRequest['callbackUrl'] = callbackUrl;
    return baseRequest;
  }

  /// Taksit sorgulama isteği
  static Map<String, dynamic> toInstallmentRequest({
    required String binNumber,
    required double price,
    String? conversationId,
  }) => {
    'locale': 'tr',
    'conversationId': conversationId ?? generateConversationId(),
    'binNumber': binNumber,
    'price': PaymentUtils.formatIyzico(
      Money.fromDouble(price, Currency.tryLira),
    ),
  };

  /// Amount-based refund (`/v2/payment/refund`) over the `paymentId`.
  /// https://docs.iyzico.com/en/advanced/refund-and-cancel
  static Map<String, dynamic> toRefundRequest(
    RefundRequest request,
    String conversationId,
  ) => {
    'locale': 'tr',
    'conversationId': conversationId,
    'paymentId': request.transactionId,
    'price': PaymentUtils.formatIyzico(request.total),
    'currency': _mapCurrency(request.currency),
    if (request.ip != null) 'ip': request.ip,
  };

  /// Cancel (`/payment/cancel`) request.
  /// https://docs.iyzico.com/en/advanced/refund-and-cancel
  static Map<String, dynamic> toCancelRequest(
    String paymentId,
    String conversationId, {
    String? ip,
  }) => {
    'locale': 'tr',
    'conversationId': conversationId,
    'paymentId': paymentId,
    'ip': ?ip,
  };

  /// A new conversation id (UUID v4).
  static String generateConversationId() => generateUuidV4();

  // ============================================
  // RESPONSE SIGNATURES
  // ============================================

  /// Response `signature` parameters, in the documented order.
  /// https://docs.iyzico.com/en/advanced/response-signature-validation
  static List<String> paymentSignatureParams(Map<String, dynamic> r) => [
    _text(r['paymentId']),
    _text(r['currency']),
    _text(r['basketId']),
    _text(r['conversationId']),
    signaturePrice(r['paidPrice']),
    signaturePrice(r['price']),
  ];

  /// 3DS initialize: paymentId, conversationId.
  static List<String> threeDSInitSignatureParams(Map<String, dynamic> r) => [
    _text(r['paymentId']),
    _text(r['conversationId']),
  ];

  /// Checkout Form initialize: conversationId, token.
  static List<String> checkoutInitSignatureParams(Map<String, dynamic> r) => [
    _text(r['conversationId']),
    _text(r['token']),
  ];

  /// Checkout Form retrieve: paymentStatus, paymentId, currency, basketId,
  /// conversationId, paidPrice, price, token.
  static List<String> checkoutRetrieveSignatureParams(Map<String, dynamic> r) =>
      [
        _text(r['paymentStatus']),
        _text(r['paymentId']),
        _text(r['currency']),
        _text(r['basketId']),
        _text(r['conversationId']),
        signaturePrice(r['paidPrice']),
        signaturePrice(r['price']),
        _text(r['token']),
      ];

  /// Refund (v1 and v2): paymentId, price, currency, conversationId.
  static List<String> refundSignatureParams(Map<String, dynamic> r) => [
    _text(r['paymentId']),
    signaturePrice(r['price']),
    _text(r['currency']),
    _text(r['conversationId']),
  ];

  /// Formats a response price for the signature: trailing fraction zeros
  /// are removed (`10.50` -> `10.5`, `100.0` -> `100`).
  static String signaturePrice(Object? value) {
    if (value == null) return '';
    var text = value is num ? _numText(value) : value.toString();
    if (text.contains('.')) {
      text = text.replaceFirst(RegExp(r'0+$'), '');
      if (text.endsWith('.')) text = text.substring(0, text.length - 1);
    }
    return text;
  }

  static String _numText(num value) {
    if (value is int) return value.toString();
    // Up to 8 fraction digits avoids exponent notation and float noise.
    return value.toStringAsFixed(8);
  }

  static String _text(Object? value) => value?.toString() ?? '';

  // ============================================
  // RESPONSE MAPPERS
  // ============================================

  /// iyzico payment response'unu PaymentResult'a çevir
  ///
  /// `transactionId` is the iyzico `paymentId` (used for refunds and
  /// cancels); item-level ids stay in `rawResponse.itemTransactions`.
  static PaymentResult fromPaymentResponse(Map<String, dynamic> response) {
    final status = response['status'] as String?;

    if (status == 'success' &&
        (response['paymentStatus'] == null ||
            response['paymentStatus'] == 'SUCCESS')) {
      return PaymentResult.success(
        transactionId: response['paymentId']?.toString() ?? '',
        paymentId: response['paymentId']?.toString(),
        amount: _parseDouble(response['price']) ?? 0,
        paidAmount: _parseDouble(response['paidPrice']),
        installment: response['installment'] as int?,
        cardType: IyzicoErrorMapper.parseCardType(response['cardType']),
        cardAssociation: IyzicoErrorMapper.parseCardAssociation(
          response['cardAssociation'],
        ),
        cardFamily: response['cardFamily'] as String?,
        binNumber: response['binNumber'] as String?,
        lastFourDigits: response['lastFourDigits'] as String?,
        rawResponse: response,
      );
    } else {
      return PaymentResult.failure(
        errorCode: response['errorCode']?.toString() ?? 'unknown',
        errorMessage: response['errorMessage']?.toString() ?? 'Unknown error',
        rawResponse: response,
      );
    }
  }

  /// iyzico 3DS init response'unu ThreeDSInitResult'a çevir
  static ThreeDSInitResult from3DSInitResponse(Map<String, dynamic> response) {
    final status = response['status'] as String?;

    if (status == 'success') {
      final htmlContent = response['threeDSHtmlContent'] as String?;

      return ThreeDSInitResult.pending(
        htmlContent: htmlContent != null ? _decodeBase64(htmlContent) : null,
        transactionId: response['paymentId']?.toString(),
      );
    } else {
      return ThreeDSInitResult.failed(
        errorCode: response['errorCode']?.toString() ?? 'unknown',
        errorMessage: response['errorMessage']?.toString() ?? 'Unknown error',
      );
    }
  }

  /// iyzico installment response'unu InstallmentInfo'ya çevir
  static InstallmentInfo? fromInstallmentResponse(
    Map<String, dynamic> response,
  ) {
    final status = response['status'] as String?;
    if (status != 'success') return null;

    final details = response['installmentDetails'] as List<dynamic>?;
    if (details == null || details.isEmpty) return null;

    final detail = details.first as Map<String, dynamic>;

    final installmentPrices =
        detail['installmentPrices'] as List<dynamic>? ?? [];

    return InstallmentInfo(
      binNumber: detail['binNumber'] as String?,
      price: _parseDouble(detail['price']) ?? 0,
      cardType:
          IyzicoErrorMapper.parseCardType(detail['cardType']) ??
          CardType.creditCard,
      cardAssociation:
          IyzicoErrorMapper.parseCardAssociation(detail['cardAssociation']) ??
          CardAssociation.visa,
      cardFamily: detail['cardFamilyName'] as String? ?? '',
      bankName: detail['bankName'] as String? ?? '',
      bankCode: detail['bankCode'] as int? ?? 0,
      force3DS: detail['force3ds'] == 1,
      forceCVC: detail['forceCvc'] == 1,
      options: installmentPrices.map((item) {
        final map = item as Map<String, dynamic>;
        return InstallmentOption(
          installmentNumber: map['installmentNumber'] as int? ?? 1,
          installmentPrice: _parseDouble(map['installmentPrice']) ?? 0,
          totalPrice: _parseDouble(map['totalPrice']) ?? 0,
        );
      }).toList(),
    );
  }

  /// iyzico refund response'unu RefundResult'a çevir
  static RefundResult fromRefundResponse(Map<String, dynamic> response) {
    final status = response['status'] as String?;

    if (status == 'success') {
      return RefundResult.success(
        refundId: response['paymentId']?.toString() ?? '',
        refundedAmount: _parseDouble(response['price']) ?? 0,
      );
    } else {
      return RefundResult.failure(
        errorCode: response['errorCode']?.toString() ?? 'unknown',
        errorMessage: response['errorMessage']?.toString() ?? 'Unknown error',
      );
    }
  }

  // ============================================
  // PRIVATE HELPERS
  // ============================================

  static String _mapCurrency(Currency currency) {
    switch (currency) {
      case Currency.tryLira:
        return 'TRY';
      case Currency.usd:
        return 'USD';
      case Currency.eur:
        return 'EUR';
      case Currency.gbp:
        return 'GBP';
    }
  }

  static Map<String, dynamic> _mapCard(CardInfo card) => {
    'cardHolderName': card.cardHolderName,
    'cardNumber': card.cardNumber,
    'expireMonth': card.expireMonth,
    'expireYear': card.expireYear,
    'cvc': card.cvc,
    'registerCard': card.saveCard ? 1 : 0,
  };

  static const _identityRequired =
      'buyer.identity is required by iyzico '
      '(BuyerIdentity.tckn or BuyerIdentity.passport)';

  /// iyzico requires `buyer.identityNumber`; there is no fake default.
  static Map<String, dynamic> _mapBuyer(BuyerInfo buyer) {
    final identity = buyer.effectiveIdentity;
    if (identity == null) {
      throw const ValidationException(
        errors: [_identityRequired],
        field: 'buyer.identity',
      );
    }
    return {
      'id': buyer.id,
      'name': buyer.name,
      'surname': buyer.surname,
      'email': buyer.email,
      'gsmNumber': buyer.phone,
      'identityNumber': identity.value,
      'registrationAddress': buyer.address,
      'city': buyer.city,
      'country': buyer.country,
      if (buyer.zipCode != null) 'zipCode': buyer.zipCode,
      'ip': buyer.ip,
    };
  }

  static Map<String, dynamic> _mapAddress(BuyerInfo buyer) => {
    'contactName': buyer.fullName,
    'city': buyer.city,
    'country': buyer.country,
    'address': buyer.address,
    if (buyer.zipCode != null) 'zipCode': buyer.zipCode,
  };

  /// iyzico basket item price is the line total (unit price x quantity).
  static Map<String, dynamic> _mapBasketItem(BasketItem item) => {
    'id': item.id,
    'name': item.name,
    'category1': item.category,
    'itemType': item.itemType == ItemType.physical ? 'PHYSICAL' : 'VIRTUAL',
    'price': PaymentUtils.formatIyzico(item.lineTotal),
  };

  static double? _parseDouble(dynamic value) {
    if (value == null) return null;
    if (value is double) return value;
    if (value is int) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  static String _decodeBase64(String encoded) {
    try {
      return utf8.decode(base64.decode(encoded));
    } catch (_) {
      return encoded;
    }
  }

  // ============================================
  // SAVED CARD / TOKENIZATION MAPPERS
  // ============================================

  /// Kayıtlı kart ile ödeme için request oluştur.
  static Map<String, dynamic> toSavedCardPaymentRequest({
    required String cardToken,
    required String cardUserKey,
    required String orderId,
    required double amount,
    required BuyerInfo buyer,
    required String conversationId,
    int installment = 1,
    Currency currency = Currency.tryLira,
  }) => {
    'locale': 'tr',
    'conversationId': conversationId,
    'price': _price(amount, currency),
    'paidPrice': _price(amount, currency),
    'currency': _mapCurrency(currency),
    'installment': installment,
    'basketId': orderId,
    'paymentChannel': 'WEB',
    'paymentGroup': 'PRODUCT',
    'paymentCard': {'cardToken': cardToken, 'cardUserKey': cardUserKey},
    'buyer': _mapBuyer(buyer),
    'shippingAddress': _mapAddress(buyer),
    'billingAddress': _mapAddress(buyer),
    'basketItems': [
      {
        'id': 'ITEM_$orderId',
        'name': 'Saved Card Payment',
        'category1': 'Payment',
        'itemType': 'VIRTUAL',
        'price': _price(amount, currency),
      },
    ],
  };

  static String _price(double amount, Currency currency) =>
      PaymentUtils.formatIyzico(Money.fromDouble(amount, currency));

  /// iyzico kart listesi response'unu SavedCard'a dönüştür.
  static SavedCard fromSavedCardResponse(
    Map<String, dynamic> response,
    String cardUserKey,
  ) => SavedCard(
    cardToken: response['cardToken']?.toString() ?? '',
    cardUserKey: cardUserKey,
    lastFourDigits: response['lastFourDigits']?.toString() ?? '',
    cardAssociation: IyzicoErrorMapper.parseCardAssociation(
      response['cardAssociation'],
    ),
    cardFamily: response['cardFamily']?.toString(),
    cardAlias: response['cardAlias']?.toString(),
    binNumber: response['binNumber']?.toString(),
    bankName: response['cardBankName']?.toString(),
    expiryMonth: response['expireMonth']?.toString(),
    expiryYear: response['expireYear']?.toString(),
  );
}
