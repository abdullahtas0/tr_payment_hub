import '../../core/enums.dart';
import '../../core/exceptions/payment_exception.dart';

/// PayTR hata kodlarını unified exception'a çevirir
class PayTRErrorMapper {
  PayTRErrorMapper._();

  /// PayTR hata mesajını PaymentException'a çevir
  static PaymentException mapError({
    required String errorCode,
    required String errorMessage,
  }) {
    final byCode = failedReasonCodes[errorCode];
    if (byCode != null && errorCode != '0') {
      return PaymentException.declined(
        reason: byCode,
        providerCode: errorCode,
        providerMessage: errorMessage,
        provider: ProviderType.paytr,
      );
    }

    final lowerMessage = errorMessage.toLowerCase();

    if (lowerMessage.contains('yetersiz') ||
        lowerMessage.contains('insufficient')) {
      return PaymentException.insufficientFunds(
        providerCode: errorCode,
        providerMessage: errorMessage,
        provider: ProviderType.paytr,
      );
    }

    if (lowerMessage.contains('geçersiz kart') ||
        lowerMessage.contains('invalid card')) {
      return PaymentException.invalidCard(
        providerCode: errorCode,
        providerMessage: errorMessage,
        provider: ProviderType.paytr,
      );
    }

    if (lowerMessage.contains('süresi') || lowerMessage.contains('expired')) {
      return PaymentException.expiredCard(
        providerCode: errorCode,
        providerMessage: errorMessage,
        provider: ProviderType.paytr,
      );
    }

    if (lowerMessage.contains('cvv') || lowerMessage.contains('cvc')) {
      return PaymentException.invalidCVV(
        providerCode: errorCode,
        providerMessage: errorMessage,
        provider: ProviderType.paytr,
      );
    }

    if (lowerMessage.contains('3d') || lowerMessage.contains('secure')) {
      return PaymentException.threeDSFailed(
        providerCode: errorCode,
        providerMessage: errorMessage,
        provider: ProviderType.paytr,
      );
    }

    if (lowerMessage.contains('reddedildi') ||
        lowerMessage.contains('declined')) {
      return PaymentException.declined(
        providerCode: errorCode,
        providerMessage: errorMessage,
        provider: ProviderType.paytr,
      );
    }

    return PaymentException.unknown(
      providerCode: errorCode,
      providerMessage: errorMessage,
      provider: ProviderType.paytr,
    );
  }

  /// PayTR `failed_reason_code` values mapped to [DeclineReason].
  ///
  /// Code `0` means "see the description"; the message text is used then.
  /// Code `99` is an integration error, not a decline.
  /// Source: https://dev.paytr.com/en/iframe-api/iframe-api-2-adim
  /// (accessed 2026-12-07).
  static const failedReasonCodes = <String, DeclineReason>{
    '0': DeclineReason.other,
    '1': DeclineReason.threeDsFailed,
    '2': DeclineReason.threeDsFailed,
    '3': DeclineReason.fraudSuspected,
    '6': DeclineReason.canceledByCustomer,
    '8': DeclineReason.installmentNotAllowed,
    '9': DeclineReason.restrictedCard,
    '10': DeclineReason.threeDsRequired,
    '11': DeclineReason.fraudSuspected,
  };

  /// Callback status'unu PaymentStatus'a çevir.
  static PaymentStatus parseCallbackStatus(String status) {
    switch (status.toLowerCase()) {
      case 'success':
        return PaymentStatus.succeeded;
      case 'failed':
      case 'failure':
        return PaymentStatus.failed;
      default:
        return PaymentStatus.processing;
    }
  }
}
