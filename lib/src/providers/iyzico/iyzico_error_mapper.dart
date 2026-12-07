import '../../core/enums.dart';
import '../../core/exceptions/payment_exception.dart';

/// iyzico hata kodlarını unified exception'a çevirir
class IyzicoErrorMapper {
  IyzicoErrorMapper._();

  /// iyzico hata kodunu PaymentException'a çevir
  static PaymentException mapError({
    required String errorCode,
    required String errorMessage,
  }) {
    // iyzico can also pass through a bare two-digit ISO 8583 bank response
    // code; those are mapped with [DeclineReason.fromBankCode].
    final bank = RegExp(r'^\d{2}$').hasMatch(errorCode)
        ? DeclineReason.fromBankCode(errorCode)
        : DeclineReason.other;
    final reason =
        declineReasons[errorCode] ??
        (bank == DeclineReason.other ? null : bank);
    if (reason != null) {
      return switch (reason) {
        DeclineReason.insufficientFunds => PaymentException.insufficientFunds(
          providerCode: errorCode,
          providerMessage: errorMessage,
          provider: ProviderType.iyzico,
        ),
        DeclineReason.expiredCard => PaymentException.expiredCard(
          providerCode: errorCode,
          providerMessage: errorMessage,
          provider: ProviderType.iyzico,
        ),
        DeclineReason.cvvMismatch => PaymentException.invalidCVV(
          providerCode: errorCode,
          providerMessage: errorMessage,
          provider: ProviderType.iyzico,
        ),
        DeclineReason.invalidCard => PaymentException.invalidCard(
          providerCode: errorCode,
          providerMessage: errorMessage,
          provider: ProviderType.iyzico,
        ),
        _ => PaymentException.declined(
          reason: reason,
          providerCode: errorCode,
          providerMessage: errorMessage,
          provider: ProviderType.iyzico,
        ),
      };
    }

    switch (errorCode) {
      // Config/Auth hataları
      case '1':
      case '1000':
      case '1001':
      case '10001':
        return PaymentException.configError(
          message: errorMessage,
          provider: ProviderType.iyzico,
        );

      // Bilinmeyen hata
      default:
        return PaymentException.unknown(
          providerCode: errorCode,
          providerMessage: errorMessage,
          provider: ProviderType.iyzico,
        );
    }
  }

  /// iyzico payment error codes mapped to [DeclineReason].
  ///
  /// Source: https://docs.iyzico.com/en/add-ons/error-codes (accessed
  /// 2026-12-07). Legacy short codes (`05`, `12`, `51`, `54`, `82`) used by
  /// older responses map through [DeclineReason.fromBankCode].
  static const declineReasons = <String, DeclineReason>{
    '12': DeclineReason.invalidCard,
    '10005': DeclineReason.doNotHonor,
    '10012': DeclineReason.invalidTransaction,
    '10034': DeclineReason.invalidTransaction,
    '10041': DeclineReason.pinError,
    '10043': DeclineReason.invalidTransaction,
    '10051': DeclineReason.insufficientFunds,
    '10054': DeclineReason.expiredCard,
    '10057': DeclineReason.restrictedCard,
    '10058': DeclineReason.other,
    '10084': DeclineReason.cvvMismatch,
    '10093': DeclineReason.cardNotAllowedForEcom,
    '10201': DeclineReason.doNotHonor,
    '10207': DeclineReason.doNotHonor,
    '10209': DeclineReason.restrictedCard,
    '10210': DeclineReason.cvvMismatch,
    '10212': DeclineReason.cvvMismatch,
    '10214': DeclineReason.issuerUnavailable,
    '10215': DeclineReason.invalidCard,
    '10216': DeclineReason.issuerUnavailable,
    '10217': DeclineReason.threeDsRequired,
    '10218': DeclineReason.installmentNotAllowed,
    '10219': DeclineReason.issuerUnavailable,
    '10221': DeclineReason.foreignCardNotAllowed,
    '10222': DeclineReason.installmentNotAllowed,
    '10224': DeclineReason.limitExceeded,
    '10225': DeclineReason.restrictedCard,
    '10226': DeclineReason.pinError,
    '10227': DeclineReason.pinError,
    '10228': DeclineReason.issuerUnavailable,
    '10229': DeclineReason.expiredCard,
    '10230': DeclineReason.doNotHonor,
    '10232': DeclineReason.invalidAmount,
    '10233': DeclineReason.invalidCard,
    '10237': DeclineReason.debitCardNotAllowed,
    '10238': DeclineReason.invalidTransaction,
    '10239': DeclineReason.canceledByCustomer,
    '10248': DeclineReason.limitExceeded,
  };

  /// Parses an iyzico `cardAssociation` value.
  static CardAssociation? parseCardAssociation(String? value) {
    if (value == null) return null;
    switch (value.toUpperCase()) {
      case 'VISA':
        return CardAssociation.visa;
      case 'MASTER_CARD':
      case 'MASTERCARD':
        return CardAssociation.masterCard;
      case 'AMERICAN_EXPRESS':
      case 'AMEX':
        return CardAssociation.amex;
      case 'TROY':
        return CardAssociation.troy;
      default:
        return null;
    }
  }

  /// CardType string'ini enum'a çevir
  static CardType? parseCardType(String? value) {
    if (value == null) return null;
    switch (value.toUpperCase()) {
      case 'CREDIT_CARD':
        return CardType.creditCard;
      case 'DEBIT_CARD':
        return CardType.debitCard;
      case 'PREPAID_CARD':
        return CardType.prepaidCard;
      default:
        return null;
    }
  }
}
