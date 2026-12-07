import '../exceptions/payment_exception.dart';

/// User-facing payment error messages in Turkish and English.
///
/// ```dart
/// final text = PaymentMessages.of('tr').describe(error);
/// ```
///
/// Messages never include provider text or HTTP bodies.
abstract final class PaymentMessages {
  /// Returns the messages for [locale] (`tr`, `tr_TR`, `en`, `en_US`, ...).
  /// Unknown locales fall back to English.
  static PaymentMessageSet of(String locale) =>
      locale.toLowerCase().startsWith('tr') ? turkish : english;

  /// Turkish messages.
  static const PaymentMessageSet turkish = PaymentMessageSet._(
    declines: {
      DeclineReason.insufficientFunds:
          'Kart limitiniz veya bakiyeniz yetersiz.',
      DeclineReason.invalidCard:
          'Kart bilgileri geçersiz. Lütfen kart numarasını kontrol edin.',
      DeclineReason.expiredCard:
          'Kartın son kullanma tarihi geçmiş veya hatalı.',
      DeclineReason.cvvMismatch: 'Güvenlik kodu (CVV) hatalı.',
      DeclineReason.threeDsFailed: '3D Secure doğrulaması tamamlanamadı.',
      DeclineReason.threeDsRequired: 'Bu işlem 3D Secure ile yapılmalıdır.',
      DeclineReason.fraudSuspected:
          'İşlem güvenlik kontrolünden geçemedi. Lütfen bankanızla görüşün.',
      DeclineReason.cardNotAllowedForEcom:
          'Kartınız internet alışverişine kapalı. Lütfen bankanızla görüşün.',
      DeclineReason.installmentNotAllowed:
          'Bu kartla taksitli işlem yapılamıyor.',
      DeclineReason.limitExceeded: 'Kartın işlem limiti aşıldı.',
      DeclineReason.doNotHonor:
          'İşlem bankanız tarafından onaylanmadı. Lütfen bankanızla görüşün.',
      DeclineReason.lostOrStolen:
          'İşlem bankanız tarafından onaylanmadı. Lütfen bankanızla görüşün.',
      DeclineReason.restrictedCard:
          'Kartınız bu işleme kapalı. Lütfen bankanızla görüşün.',
      DeclineReason.invalidTransaction: 'Bu işlem kart için geçersiz.',
      DeclineReason.invalidAmount: 'Tutar geçersiz.',
      DeclineReason.foreignCardNotAllowed:
          'Yurt dışı kartlarla işlem kabul edilmiyor.',
      DeclineReason.debitCardNotAllowed:
          'Bu işlem banka kartı ile yapılamıyor.',
      DeclineReason.pinError: 'Şifre deneme hakkı aşıldı veya şifre hatalı.',
      DeclineReason.issuerUnavailable:
          'Bankaya şu anda ulaşılamıyor. Lütfen biraz sonra tekrar deneyin.',
      DeclineReason.canceledByCustomer: 'Ödeme iptal edildi.',
      DeclineReason.other: 'Ödeme onaylanmadı.',
    },
    network:
        'Bağlantı sorunu oluştu. Ödemenin durumu kontrol ediliyor; '
        'lütfen tekrar ödeme yapmadan önce bekleyin.',
    security: 'Ödeme doğrulanamadı ve güvenlik nedeniyle reddedildi.',
    provider: 'Ödeme şu anda alınamıyor. Lütfen daha sonra tekrar deneyin.',
    validation: 'Lütfen bilgileri kontrol edin.',
  );

  /// English messages.
  static const PaymentMessageSet english = PaymentMessageSet._(
    declines: {
      DeclineReason.insufficientFunds: 'Insufficient funds or card limit.',
      DeclineReason.invalidCard:
          'The card details are invalid. Please check the card number.',
      DeclineReason.expiredCard: 'The card has expired or the date is wrong.',
      DeclineReason.cvvMismatch: 'The security code (CVV) is wrong.',
      DeclineReason.threeDsFailed: '3D Secure verification was not completed.',
      DeclineReason.threeDsRequired: 'This payment requires 3D Secure.',
      DeclineReason.fraudSuspected:
          'The payment did not pass security checks. Please contact your bank.',
      DeclineReason.cardNotAllowedForEcom:
          'Your card is closed to online payments. Please contact your bank.',
      DeclineReason.installmentNotAllowed:
          'Installments are not available for this card.',
      DeclineReason.limitExceeded: 'The card transaction limit was exceeded.',
      DeclineReason.doNotHonor:
          'Your bank declined the payment. Please contact your bank.',
      DeclineReason.lostOrStolen:
          'Your bank declined the payment. Please contact your bank.',
      DeclineReason.restrictedCard:
          'Your card is restricted for this payment. Please contact your bank.',
      DeclineReason.invalidTransaction:
          'This transaction is not valid for the card.',
      DeclineReason.invalidAmount: 'The amount is invalid.',
      DeclineReason.foreignCardNotAllowed: 'Foreign cards are not accepted.',
      DeclineReason.debitCardNotAllowed:
          'This payment cannot be made with a debit card.',
      DeclineReason.pinError: 'PIN attempts exceeded or wrong PIN.',
      DeclineReason.issuerUnavailable:
          'The bank is not reachable right now. Please try again later.',
      DeclineReason.canceledByCustomer: 'The payment was canceled.',
      DeclineReason.other: 'The payment was not approved.',
    },
    network:
        'A connection problem occurred. The payment status is being checked; '
        'please wait before paying again.',
    security: 'The payment could not be verified and was rejected.',
    provider: 'The payment cannot be taken right now. Please try again later.',
    validation: 'Please check the details you entered.',
  );
}

/// Messages for one language.
final class PaymentMessageSet {
  const PaymentMessageSet._({
    required this.declines,
    required this.network,
    required this.security,
    required this.provider,
    required this.validation,
  });

  /// Message per [DeclineReason].
  final Map<DeclineReason, String> declines;

  /// Message for [PaymentNetworkException].
  final String network;

  /// Message for [PaymentSecurityException].
  final String security;

  /// Message for [PaymentProviderException].
  final String provider;

  /// Fallback message for [ValidationException] without details.
  final String validation;

  /// A user-facing message for [error].
  String describe(PaymentException error) => switch (error) {
    PaymentDeclinedException(:final reason) =>
      declines[reason] ?? declines[DeclineReason.other]!,
    PaymentNetworkException() => network,
    PaymentSecurityException() => security,
    PaymentProviderException() => provider,
    ValidationException(:final errors) =>
      errors.isEmpty ? validation : '$validation ${errors.first}',
  };
}
