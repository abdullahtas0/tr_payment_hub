/// iyzico API endpoint sabitleri
class IyzicoEndpoints {
  IyzicoEndpoints._();

  // Base URLs
  /// Endpoint `productionBaseUrl`: https://api.iyzipay.com.
  static const String productionBaseUrl = 'https://api.iyzipay.com';

  /// Endpoint `sandboxBaseUrl`: https://sandbox-api.iyzipay.com.
  static const String sandboxBaseUrl = 'https://sandbox-api.iyzipay.com';

  // Payment endpoints
  /// Endpoint `createPayment`: /payment/auth.
  static const String createPayment = '/payment/auth';

  /// Endpoint `paymentDetail`: /payment/detail.
  static const String paymentDetail = '/payment/detail';

  // 3DS endpoints
  /// Endpoint `init3DS`: /payment/3dsecure/initialize.
  static const String init3DS = '/payment/3dsecure/initialize';

  /// Endpoint `complete3DS`: /payment/3dsecure/auth.
  static const String complete3DS = '/payment/3dsecure/auth';

  // Installment & BIN
  /// Endpoint `installmentInfo`: /payment/iyzipos/installment.
  static const String installmentInfo = '/payment/iyzipos/installment';

  /// Endpoint `binCheck`: /payment/bin/check.
  static const String binCheck = '/payment/bin/check';

  // Refund & Cancel
  /// Endpoint `refund`: /payment/refund.
  static const String refund = '/payment/refund';

  /// Endpoint `cancel`: /payment/cancel.
  static const String cancel = '/payment/cancel';

  /// Endpoint `refundV2` (amount-based refund over paymentId): /v2/payment/refund.
  static const String refundV2 = '/v2/payment/refund';

  // Card Storage (Tokenization)

  /// Payment with stored card token.
  static const String payment = '/payment/auth';

  /// List saved cards for a card user key.
  static const String cardList = '/cardstorage/cards';

  /// Delete a saved card.
  static const String cardDelete = '/cardstorage/card';

  // Checkout Form (alternatif yöntem)
  /// Endpoint `checkoutFormInit`: /payment/iyzipos/checkoutform/initialize/auth/ecom.
  static const String checkoutFormInit =
      '/payment/iyzipos/checkoutform/initialize/auth/ecom';

  /// Endpoint `checkoutFormRetrieve`: /payment/iyzipos/checkoutform/auth/ecom/detail.
  static const String checkoutFormRetrieve =
      '/payment/iyzipos/checkoutform/auth/ecom/detail';
}
