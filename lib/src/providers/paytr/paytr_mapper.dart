import 'dart:convert';

import '../../core/enums.dart';
import '../../core/models/basket_item.dart';
import '../../core/models/hosted_checkout.dart';
import '../../core/models/installment_info.dart';
import '../../core/models/money.dart';
import '../../core/models/payment_request.dart';
import '../../core/models/payment_result.dart';
import '../../core/models/saved_card.dart';
import '../../core/models/three_ds_result.dart';
import '../../core/payment_interfaces.dart';
import '../../core/utils/payment_utils.dart';

/// Converts between TR Payment Hub models and PayTR API formats.
///
/// PayTR uses form-encoded requests and JSON responses. This mapper
/// handles the conversion between the unified TR Payment Hub models
/// and PayTR's specific data formats.
///
/// ## Request Mapping
///
/// * [toDirectPaymentRequest] - Direct API payment (card details)
/// * [toIframeTokenRequest] - iFrame payment initialization
/// * [toRefundRequest] - Refund processing
/// * [toStatusRequest] - Payment status query
///
/// ## Response Mapping
///
/// * [fromIframeTokenResponse] - iFrame URL result
/// * `fromPaymentResponse` - Payment result from callback
/// * [fromRefundResponse] - Refund result
/// * [fromInstallmentResponse] - Installment options
///
/// ## PayTR Specifics
///
/// * iFrame API: `payment_amount` in kuruş, `user_basket` is Base64 JSON
///   with decimal unit prices ("18.00").
///   https://dev.paytr.com/iframe-api/iframe-api-1-adim
/// * Direct API: `payment_amount` is a decimal with a dot ("100.99"),
///   `user_basket` is plain JSON.
///   https://dev.paytr.com/direkt-api/direkt-api-1-adim
/// * Callback `total_amount`/`payment_amount` are in kuruş.
///   https://dev.paytr.com/iframe-api/iframe-api-2-adim
/// * Currency codes: TL, USD, EUR, GBP
///
/// ## Example
///
/// ```dart
/// // Convert to PayTR format
/// final paytrRequest = PayTRMapper.toIframeTokenRequest(
///   request: paymentRequest,
///   merchantId: 'xxx',
///   paytrToken: 'generated_token',
///   merchantOid: 'ORDER_123',
///   successUrl: 'https://...',
///   failUrl: 'https://...',
///   callbackUrl: 'https://...',
///   testMode: true,
/// );
///
/// // Parse PayTR response
/// final result = PayTRMapper.fromPaymentResponse(callbackData);
/// ```
///
/// ## PayTR API Reference
///
/// See [PayTR documentation](https://dev.paytr.com/) for API details.
class PayTRMapper {
  /// Private constructor - this class only has static methods.
  PayTRMapper._();

  /// PaymentRequest'i PayTR Direct API formatına çevir
  static Map<String, String> toDirectPaymentRequest({
    required PaymentRequest request,
    required String merchantId,
    required String paytrToken,
    required String merchantOid,
    required String successUrl,
    required String failUrl,
    required bool testMode,
  }) => {
    'merchant_id': merchantId,
    'merchant_oid': merchantOid,
    'email': request.buyer.email,
    'payment_amount': PaymentUtils.formatPaytrDecimal(
      request.effectivePaidTotal,
    ),
    'payment_type': 'card',
    'installment_count': request.installment.toString(),
    'currency': _mapCurrency(request.currency),
    'test_mode': testMode ? '1' : '0',
    'non_3d': request.use3DS ? '0' : '1',
    'merchant_ok_url': successUrl,
    'merchant_fail_url': failUrl,
    'user_name': request.buyer.fullName,
    'user_address': request.buyer.address,
    'user_phone': request.buyer.phone,
    'user_ip': request.buyer.ip,
    'user_basket': directBasket(request.basketItems),
    'cc_owner': request.card.cardHolderName,
    'card_number': request.card.cardNumber,
    'expiry_month': request.card.expireMonth,
    'expiry_year': request.card.expireYear.length == 4
        ? request.card.expireYear.substring(2)
        : request.card.expireYear,
    'cvv': request.card.cvc,
    'paytr_token': paytrToken,
    'debug_on': testMode ? '1' : '0',
  };

  /// iFrame token request fields for a hosted checkout. [paytrToken] must
  /// be computed from the same values (see `PayTRAuth.generateIframeToken`).
  static Map<String, String> toIframeTokenRequest({
    required CheckoutRequest request,
    required String merchantId,
    required String paytrToken,
    required String merchantOid,
    required String successUrl,
    required String failUrl,
    required bool testMode,
  }) => {
    'merchant_id': merchantId,
    'user_ip': request.buyer.ip,
    'merchant_oid': merchantOid,
    'email': request.buyer.email,
    'payment_amount': PaymentUtils.formatPaytrKurus(request.total),
    'paytr_token': paytrToken,
    'user_basket': iframeBasket(request.basketItems),
    'debug_on': testMode ? '1' : '0',
    'no_installment': request.maxInstallment == 1 ? '1' : '0',
    'max_installment': request.maxInstallment == 1
        ? '0'
        : request.maxInstallment.toString(),
    'user_name': request.buyer.fullName,
    'user_address': request.buyer.address,
    'user_phone': request.buyer.phone,
    'merchant_ok_url': successUrl,
    'merchant_fail_url': failUrl,
    'timeout_limit': request.timeout.inMinutes.clamp(1, 1440).toString(),
    'currency': _mapCurrency(request.currency),
    'test_mode': testMode ? '1' : '0',
    'lang': request.locale,
  };

  /// Makes a PayTR `merchant_oid` (alphanumeric, at most 64 characters) from
  /// [orderId] by dropping other characters. Returns `null` when nothing is
  /// left.
  static String? merchantOidFor(String orderId) {
    final oid = orderId.replaceAll(RegExp('[^A-Za-z0-9]'), '');
    if (oid.isEmpty) return null;
    return oid.length > 64 ? oid.substring(0, 64) : oid;
  }

  /// iFrame `user_basket`: Base64 of a JSON array of
  /// `[name, unit price as decimal, quantity]`.
  static String iframeBasket(List<BasketItem> items) =>
      base64.encode(utf8.encode(directBasket(items)));

  /// Direct API `user_basket`: plain JSON array of
  /// `[name, unit price as decimal, quantity]`.
  static String directBasket(List<BasketItem> items) => jsonEncode([
    for (final item in items)
      [
        item.name,
        PaymentUtils.formatPaytrDecimal(item.unitPrice),
        item.quantity,
      ],
  ]);

  /// Refund isteği
  ///
  /// [referenceNo] (optional, alphanumeric, at most 64 characters) is
  /// returned by the status query. https://dev.paytr.com/iade-api
  static Map<String, String> toRefundRequest({
    required String merchantId,
    required String merchantOid,
    required Money amount,
    required String paytrToken,
    String? referenceNo,
  }) => {
    'merchant_id': merchantId,
    'merchant_oid': merchantOid,
    'return_amount': PaymentUtils.formatPaytrDecimal(amount),
    'paytr_token': paytrToken,
    if (referenceNo != null && referenceNo.isNotEmpty)
      'reference_no': referenceNo,
  };

  /// Status sorgusu
  static Map<String, String> toStatusRequest({
    required String merchantId,
    required String merchantOid,
    required String paytrToken,
  }) => {
    'merchant_id': merchantId,
    'merchant_oid': merchantOid,
    'paytr_token': paytrToken,
  };

  /// iFrame token response'unu parse et
  static ThreeDSInitResult fromIframeTokenResponse(
    Map<String, dynamic> response,
  ) {
    final status = response['status'] as String?;

    if (status == 'success') {
      final token = response['token'] as String?;
      if (token != null) {
        final iframeUrl = 'https://www.paytr.com/odeme/guvenli/$token';
        return ThreeDSInitResult.pending(
          redirectUrl: iframeUrl,
          transactionId: token,
        );
      }
    }

    return ThreeDSInitResult.failed(
      errorCode: response['reason']?.toString() ?? 'unknown',
      errorMessage: response['reason']?.toString() ?? 'Token alınamadı',
    );
  }

  /// Callback verilerinden PaymentResult oluştur
  ///
  /// `total_amount` and `payment_amount` are in kuruş
  /// (https://dev.paytr.com/iframe-api/iframe-api-2-adim).
  static PaymentResult fromCallbackData(Map<String, dynamic> data) {
    final status = data['status'] as String?;
    final merchantOid = data['merchant_oid'] as String?;

    if (status == 'success') {
      final total = callbackMoney(data, 'total_amount');
      final ordered = callbackMoney(data, 'payment_amount');
      return PaymentResult.success(
        transactionId: merchantOid ?? '',
        amount: (ordered ?? total)?.toDouble() ?? 0,
        paidAmount: total?.toDouble(),
        rawResponse: data,
      );
    } else {
      return PaymentResult.failure(
        errorCode: data['failed_reason_code']?.toString() ?? 'unknown',
        errorMessage:
            data['failed_reason_msg']?.toString() ?? 'Ödeme başarısız',
        rawResponse: data,
      );
    }
  }

  /// Reads a kuruş amount from a callback field as [Money].
  static Money? callbackMoney(Map<String, dynamic> data, String field) {
    final minor = int.tryParse(data[field]?.toString() ?? '');
    if (minor == null) return null;
    return Money.minor(minor, currencyFromCode(data['currency']?.toString()));
  }

  /// Maps a PayTR currency code (`TL`, `USD`, ...) to [Currency].
  static Currency currencyFromCode(String? code) => switch (code) {
    'USD' => Currency.usd,
    'EUR' => Currency.eur,
    'GBP' => Currency.gbp,
    _ => Currency.tryLira,
  };

  /// Refund response parse et
  static RefundResult fromRefundResponse(Map<String, dynamic> response) {
    final status = response['status'] as String?;

    if (status == 'success') {
      return RefundResult.success(
        refundId: response['merchant_oid']?.toString() ?? '',
        refundedAmount: _decimal(response['return_amount']) ?? 0,
      );
    } else {
      return RefundResult.failure(
        errorCode: response['err_no']?.toString() ?? 'unknown',
        errorMessage: response['err_msg']?.toString() ?? 'İade başarısız',
      );
    }
  }

  /// Maps a status query response to [PaymentStatus].
  ///
  /// The status query only reports successful payments: `status: success`
  /// means a successful payment exists, `returns` lists its refunds. Error
  /// `004` ("merchant_oid ile basarili odeme bulunamadi") means no
  /// successful payment was found, which is either failed or not finished;
  /// it maps to [PaymentStatus.unknown] (the signed callback is the source
  /// of truth for failures). Other errors return `null`.
  /// https://dev.paytr.com/durum-sorgu
  static PaymentStatus? fromStatusResponse(Map<String, dynamic> response) {
    final status = response['status']?.toString();
    if (status == 'success') {
      final returns = response['returns'];
      if (returns is! List || returns.isEmpty) return PaymentStatus.succeeded;
      final paid = _decimal(response['payment_amount']);
      final returned = returns
          .whereType<Map<dynamic, dynamic>>()
          .map((r) => _decimal(r['return_amount']) ?? 0)
          .fold<double>(0, (a, b) => a + b);
      if (paid != null && returned >= paid - 0.001) {
        return PaymentStatus.refunded;
      }
      return PaymentStatus.partiallyRefunded;
    }
    if (response['err_no']?.toString() == '004') return PaymentStatus.unknown;
    return null;
  }

  /// Parses a PayTR decimal (`"10.80"`, `"10,8"`, `10`).
  static double? _decimal(Object? value) {
    if (value is num) return value.toDouble();
    if (value == null) return null;
    return double.tryParse(value.toString().replaceAll(',', '.'));
  }

  /// Maps a BIN query response to [BinInfo].
  /// https://dev.paytr.com/direkt-api/bin-sorgulama-servisi
  static BinInfo fromBinResponse(String bin, Map<String, dynamic> response) =>
      BinInfo(
        binNumber: bin,
        cardType: response['cardType'] == 'debit'
            ? CardType.debitCard
            : CardType.creditCard,
        cardAssociation: switch (response['schema']?.toString()) {
          'VISA' => CardAssociation.visa,
          'MASTERCARD' => CardAssociation.masterCard,
          'AMEX' => CardAssociation.amex,
          'TROY' => CardAssociation.troy,
          _ => null,
        },
        cardFamily: response['brand']?.toString(),
        bankName: response['bank']?.toString(),
        bankCode: int.tryParse(response['bankCode']?.toString() ?? ''),
        commercial: response['businessCard'] == 'y',
        allowsNonThreeDs: switch (response['allow_non3d']?.toString()) {
          'Y' => true,
          'N' => false,
          _ => null,
        },
      );

  /// Maps a saved-card list item (`/odeme/capi/list`) to [SavedCard].
  /// https://dev.paytr.com/direkt-api/kart-saklama-api/kayitli-kart-listesi
  static SavedCard fromCapiCard(Map<String, dynamic> card, String utoken) =>
      SavedCard(
        cardToken: card['ctoken'].toString(),
        cardUserKey: utoken,
        lastFourDigits: card['last_4']?.toString() ?? '',
        cardAssociation: switch (card['schema']?.toString()) {
          'VISA' => CardAssociation.visa,
          'MASTERCARD' => CardAssociation.masterCard,
          'AMEX' => CardAssociation.amex,
          'TROY' => CardAssociation.troy,
          _ => null,
        },
        cardFamily: card['c_brand']?.toString(),
        bankName: card['c_bank']?.toString(),
        expiryMonth: card['month']?.toString(),
        expiryYear: card['year']?.toString(),
      );

  static String _mapCurrency(Currency currency) {
    switch (currency) {
      case Currency.tryLira:
        return 'TL';
      case Currency.usd:
        return 'USD';
      case Currency.eur:
        return 'EUR';
      case Currency.gbp:
        return 'GBP';
    }
  }

  /// Formats [amount] as a decimal string with a dot and two fraction
  /// digits (e.g. `1.5` -> `"1.50"`), as required by the PayTR refund API.
  ///
  /// Source: https://dev.paytr.com/iade-api
  @Deprecated('Use PaymentUtils.formatPaytrDecimal(Money).')
  static String formatDecimalAmount(double amount) =>
      PaymentUtils.formatPaytrDecimal(
        Money.fromDouble(amount, Currency.tryLira),
      );

  /// Taksit oranları sorgusu için request body
  static Map<String, String> toInstallmentRequest({
    required String merchantId,
    required String requestId,
    required String paytrToken,
  }) => {
    'merchant_id': merchantId,
    'request_id': requestId,
    'paytr_token': paytrToken,
  };

  /// Taksit oranları response'unu parse et
  ///
  /// PayTR response formatı:
  /// ```json
  /// {
  ///   "status": "success",
  ///   "request_id": "xxx",
  ///   "max_inst_non_bus": "12",
  ///   "rates": {
  ///     "axess": {"1": "0", "2": "2.5", "3": "3.5", ...},
  ///     "world": {"1": "0", "2": "2.5", ...},
  ///     ...
  ///   }
  /// }
  /// ```
  static InstallmentInfo fromInstallmentResponse({
    required Map<String, dynamic> response,
    required String binNumber,
    required double amount,
    String? cardFamily,
  }) {
    // Documented key is `oranlar`; `rates` is accepted for older payloads.
    // https://dev.paytr.com/direkt-api/taksit-sorgulama
    final rawRates = response['oranlar'] ?? response['rates'];
    final rates = rawRates is Map ? Map<String, dynamic>.from(rawRates) : null;
    final maxInstallment =
        int.tryParse(response['max_inst_non_bus']?.toString() ?? '12') ?? 12;

    // Kart ailesine göre oranları bul
    // Varsayılan olarak tüm oranların ortalamasını kullan
    var selectedRates = <String, dynamic>{};
    var detectedCardFamily = cardFamily ?? 'Unknown';

    if (rates != null) {
      // Kart ailesi belirtilmişse onu kullan
      if (cardFamily != null) {
        final normalizedFamily = cardFamily.toLowerCase();
        final familyRates = rates[normalizedFamily];
        if (familyRates is Map) {
          selectedRates = Map<String, dynamic>.from(familyRates);
        }
      }

      // Bulunamadıysa ilk mevcut oranları kullan
      if (selectedRates.isEmpty && rates.isNotEmpty) {
        final firstKey = rates.keys.first;
        final firstRates = rates[firstKey];
        if (firstRates is Map) {
          selectedRates = Map<String, dynamic>.from(firstRates);
        }
        detectedCardFamily = _formatCardFamily(firstKey);
      }
    }

    // Taksit seçeneklerini oluştur
    final options = <InstallmentOption>[];

    if (selectedRates.isNotEmpty) {
      for (final entry in selectedRates.entries) {
        // Keys are either "N" or "taksit_N".
        final installmentNumber = int.tryParse(
          entry.key.replaceFirst('taksit_', ''),
        );
        if (installmentNumber == null || installmentNumber < 1) continue;
        if (installmentNumber > maxInstallment) continue;

        final ratePercent = double.tryParse(entry.value.toString()) ?? 0;
        final totalPrice = amount * (1 + ratePercent / 100);
        final installmentPrice = totalPrice / installmentNumber;

        options.add(
          InstallmentOption(
            installmentNumber: installmentNumber,
            installmentPrice: installmentPrice,
            totalPrice: totalPrice,
          ),
        );
      }
    }

    // Eğer hiç oran yoksa varsayılan tek çekim ekle
    if (options.isEmpty) {
      options.add(
        InstallmentOption(
          installmentNumber: 1,
          installmentPrice: amount,
          totalPrice: amount,
        ),
      );
    }

    // Taksit sayısına göre sırala
    options.sort((a, b) => a.installmentNumber.compareTo(b.installmentNumber));

    return InstallmentInfo(
      binNumber: binNumber,
      price: amount,
      cardType: CardType.creditCard,
      cardAssociation: _detectCardAssociation(binNumber),
      cardFamily: detectedCardFamily,
      bankName: 'PayTR',
      bankCode: 0,
      force3DS: true, // PayTR genellikle 3DS zorunlu tutar
      forceCVC: true,
      options: options,
    );
  }

  /// Kart ailesi adını formatla
  static String _formatCardFamily(String rawFamily) {
    switch (rawFamily.toLowerCase()) {
      case 'axess':
        return 'Axess';
      case 'world':
        return 'World';
      case 'maximum':
        return 'Maximum';
      case 'cardfinans':
        return 'CardFinans';
      case 'paraf':
        return 'Paraf';
      case 'advantage':
        return 'Advantage';
      case 'combo':
        return 'Combo';
      case 'bonus':
        return 'Bonus';
      default:
        return rawFamily;
    }
  }

  /// BIN numarasından kart birliğini tespit et
  static CardAssociation _detectCardAssociation(String binNumber) {
    if (binNumber.isEmpty) return CardAssociation.visa;

    final firstDigit = binNumber[0];
    final firstTwo = binNumber.length >= 2 ? binNumber.substring(0, 2) : '';
    final firstFour = binNumber.length >= 4 ? binNumber.substring(0, 4) : '';

    // Visa: 4 ile başlar
    if (firstDigit == '4') return CardAssociation.visa;

    // Mastercard: 51-55 veya 2221-2720
    if (firstTwo.isNotEmpty) {
      final twoDigits = int.tryParse(firstTwo);
      if (twoDigits != null && twoDigits >= 51 && twoDigits <= 55) {
        return CardAssociation.masterCard;
      }
    }
    if (firstFour.isNotEmpty) {
      final fourDigits = int.tryParse(firstFour);
      if (fourDigits != null && fourDigits >= 2221 && fourDigits <= 2720) {
        return CardAssociation.masterCard;
      }
    }

    // Amex: 34 veya 37 ile başlar
    if (firstTwo == '34' || firstTwo == '37') {
      return CardAssociation.amex;
    }

    // Troy: 9792 ile başlar (Türk kartları)
    if (firstFour == '9792') return CardAssociation.troy;

    return CardAssociation.visa;
  }
}
