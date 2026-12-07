import '../enums.dart';

/// Canonical reasons why an issuer or provider declined a payment.
///
/// Provider and bank codes are mapped to these values so that the same
/// handling and messages work for every provider.
enum DeclineReason {
  /// Not enough balance or limit.
  insufficientFunds,

  /// Card number invalid or unknown.
  invalidCard,

  /// Card expired or expiry date wrong.
  expiredCard,

  /// CVV/CVC wrong or missing.
  cvvMismatch,

  /// 3D Secure authentication failed or was not completed.
  threeDsFailed,

  /// 3D Secure is required for this transaction.
  threeDsRequired,

  /// Issuer or provider suspects fraud.
  fraudSuspected,

  /// Card is closed to online (e-commerce) payments.
  cardNotAllowedForEcom,

  /// Installments not allowed for this card or terminal.
  installmentNotAllowed,

  /// Card or transaction limit exceeded.
  limitExceeded,

  /// Generic issuer decline ("do not honor").
  doNotHonor,

  /// Card reported lost or stolen.
  lostOrStolen,

  /// Card is blocked or restricted.
  restrictedCard,

  /// Invalid transaction for this card.
  invalidTransaction,

  /// Invalid amount.
  invalidAmount,

  /// Foreign cards are not accepted by the merchant.
  foreignCardNotAllowed,

  /// Debit card cannot be used for this operation.
  debitCardNotAllowed,

  /// PIN attempts exceeded or PIN wrong.
  pinError,

  /// Issuer or bank unavailable / system error at the bank.
  issuerUnavailable,

  /// The customer canceled the payment.
  canceledByCustomer,

  /// Any other decline.
  other;

  /// Maps an ISO 8583 bank response code (e.g. `05`, `51`, `57`) to a
  /// [DeclineReason].
  static DeclineReason fromBankCode(String code) =>
      switch (code.padLeft(2, '0')) {
        '05' => doNotHonor,
        '12' => invalidTransaction,
        '13' => invalidAmount,
        '14' => invalidCard,
        '33' || '54' => expiredCard,
        '41' || '43' => lostOrStolen,
        '51' => insufficientFunds,
        '55' || '75' => pinError,
        '57' => cardNotAllowedForEcom,
        '58' => invalidTransaction,
        '59' => fraudSuspected,
        '61' || '65' => limitExceeded,
        '62' => restrictedCard,
        '82' => cvvMismatch,
        '91' || '96' => issuerUnavailable,
        _ => other,
      };
}

/// Base type of every error thrown by this package.
///
/// The hierarchy is sealed, so a `switch` over it is exhaustive:
///
/// ```dart
/// try {
///   await provider.createPayment(request);
/// } on PaymentException catch (e) {
///   final text = switch (e) {
///     PaymentDeclinedException(:final reason) => 'declined: $reason',
///     PaymentNetworkException() => 'network problem, status unknown',
///     PaymentSecurityException() => 'rejected for security reasons',
///     ValidationException() => e.message,
///     PaymentProviderException() => 'provider error',
///   };
/// }
/// ```
///
/// Use `PaymentMessages.of('tr').describe(e)` for a user-facing message.
/// [providerMessage] and [debugBody] may contain provider text; do not show
/// them to end users.
sealed class PaymentException implements Exception {
  /// Creates the exception subtype that matches [code] (see
  /// [PaymentException.fromCode]). Kept for 3.x source compatibility.
  factory PaymentException({
    required String code,
    required String message,
    String? providerCode,
    String? providerMessage,
    ProviderType? provider,
    String? debugBody,
  }) => PaymentException.fromCode(
    code: code,
    message: message,
    providerCode: providerCode,
    providerMessage: providerMessage,
    provider: provider,
    debugBody: debugBody,
  );

  const PaymentException._({
    required this.code,
    required this.message,
    this.providerCode,
    this.providerMessage,
    this.provider,
    this.debugBody,
  });

  /// Picks the subtype for a canonical [code]:
  ///
  /// * security codes (`invalid_hash`, `invalid_signature`,
  ///   `provider_unverified`, `amount_mismatch`) -> [PaymentSecurityException]
  /// * `network_error`, `timeout` -> [PaymentNetworkException]
  /// * decline codes (`insufficient_funds`, `declined`, ...) ->
  ///   [PaymentDeclinedException]
  /// * `validation_error` -> [ValidationException]
  /// * anything else -> [PaymentProviderException]
  factory PaymentException.fromCode({
    required String code,
    required String message,
    String? providerCode,
    String? providerMessage,
    ProviderType? provider,
    String? debugBody,
  }) {
    if (PaymentSecurityException.codes.contains(code)) {
      return PaymentSecurityException(
        code: code,
        message: message,
        providerCode: providerCode,
        providerMessage: providerMessage,
        provider: provider,
      );
    }
    if (code == 'network_error' || code == 'timeout') {
      return PaymentNetworkException(
        code: code,
        message: message,
        providerMessage: providerMessage,
        provider: provider,
        debugBody: debugBody,
      );
    }
    final reason = PaymentDeclinedException.reasonForCode(code);
    if (reason != null) {
      return PaymentDeclinedException(
        reason: reason,
        code: code,
        message: message,
        providerCode: providerCode,
        providerMessage: providerMessage,
        provider: provider,
      );
    }
    if (code == 'validation_error') {
      return ValidationException(errors: [message]);
    }
    return PaymentProviderException(
      code: code,
      message: message,
      providerCode: providerCode,
      providerMessage: providerMessage,
      provider: provider,
      debugBody: debugBody,
    );
  }

  /// Creates a [PaymentException] from the JSON produced by [toJson].
  factory PaymentException.fromJson(Map<String, dynamic> json) {
    final providerStr = json['provider'] as String?;
    final provider = providerStr != null
        ? ProviderType.values.firstWhere(
            (p) => p.name == providerStr,
            orElse: () => ProviderType.iyzico,
          )
        : null;

    return PaymentException.fromCode(
      code:
          json['errorCode'] as String? ?? json['code'] as String? ?? 'unknown',
      message:
          json['errorMessage'] as String? ??
          json['message'] as String? ??
          'Unknown error',
      providerCode: json['providerCode'] as String?,
      providerMessage: json['providerMessage'] as String?,
      provider: provider,
    );
  }

  /// Creates an exception whose [providerMessage] is sanitized first.
  factory PaymentException.withSanitizedMessage({
    required String code,
    required String message,
    String? providerCode,
    String? providerMessage,
    ProviderType? provider,
  }) => PaymentException.fromCode(
    code: code,
    message: message,
    providerCode: providerCode,
    providerMessage: providerMessage != null
        ? _sanitizeMessage(providerMessage)
        : null,
    provider: provider,
  );

  /// Insufficient funds / yetersiz bakiye.
  factory PaymentException.insufficientFunds({
    String? providerCode,
    String? providerMessage,
    ProviderType? provider,
  }) => PaymentDeclinedException(
    reason: DeclineReason.insufficientFunds,
    code: 'insufficient_funds',
    message: 'Yetersiz bakiye',
    providerCode: providerCode,
    providerMessage: providerMessage,
    provider: provider,
  );

  /// Invalid card details / geçersiz kart.
  factory PaymentException.invalidCard({
    String? providerCode,
    String? providerMessage,
    ProviderType? provider,
  }) => PaymentDeclinedException(
    reason: DeclineReason.invalidCard,
    code: 'invalid_card',
    message: 'Geçersiz kart bilgisi',
    providerCode: providerCode,
    providerMessage: providerMessage,
    provider: provider,
  );

  /// Expired card / süresi dolmuş kart.
  factory PaymentException.expiredCard({
    String? providerCode,
    String? providerMessage,
    ProviderType? provider,
  }) => PaymentDeclinedException(
    reason: DeclineReason.expiredCard,
    code: 'expired_card',
    message: 'Kartın süresi dolmuş',
    providerCode: providerCode,
    providerMessage: providerMessage,
    provider: provider,
  );

  /// Invalid CVV / geçersiz CVV.
  factory PaymentException.invalidCVV({
    String? providerCode,
    String? providerMessage,
    ProviderType? provider,
  }) => PaymentDeclinedException(
    reason: DeclineReason.cvvMismatch,
    code: 'invalid_cvv',
    message: 'Geçersiz CVV',
    providerCode: providerCode,
    providerMessage: providerMessage,
    provider: provider,
  );

  /// Transaction declined / işlem reddedildi.
  factory PaymentException.declined({
    String? providerCode,
    String? providerMessage,
    ProviderType? provider,
    DeclineReason reason = DeclineReason.doNotHonor,
  }) => PaymentDeclinedException(
    reason: reason,
    code: PaymentDeclinedException.codeForReason(reason),
    message: 'İşlem reddedildi',
    providerCode: providerCode,
    providerMessage: providerMessage,
    provider: provider,
  );

  /// 3D Secure verification failed / 3DS başarısız.
  factory PaymentException.threeDSFailed({
    String? providerCode,
    String? providerMessage,
    ProviderType? provider,
  }) => PaymentDeclinedException(
    reason: DeclineReason.threeDsFailed,
    code: 'threeds_failed',
    message: '3D Secure doğrulaması başarısız',
    providerCode: providerCode,
    providerMessage: providerMessage,
    provider: provider,
  );

  /// Network error / bağlantı hatası. The payment outcome is unknown.
  factory PaymentException.networkError({
    String? providerMessage,
    ProviderType? provider,
    String? debugBody,
  }) => PaymentNetworkException(
    code: 'network_error',
    message: 'Bağlantı hatası',
    providerMessage: providerMessage,
    provider: provider,
    debugBody: debugBody,
  );

  /// Configuration error / yapılandırma hatası.
  factory PaymentException.configError({
    required String message,
    ProviderType? provider,
  }) => PaymentProviderException(
    code: 'config_error',
    message: message,
    provider: provider,
  );

  /// Operation timed out / zaman aşımı. The payment outcome is unknown.
  factory PaymentException.timeout({ProviderType? provider}) =>
      PaymentNetworkException(
        code: 'timeout',
        message: 'İşlem zaman aşımına uğradı',
        provider: provider,
      );

  /// Unknown error / bilinmeyen hata.
  factory PaymentException.unknown({
    String? providerCode,
    String? providerMessage,
    ProviderType? provider,
  }) => PaymentProviderException(
    code: 'unknown_error',
    message: 'Bilinmeyen bir hata oluştu',
    providerCode: providerCode,
    providerMessage: providerMessage,
    provider: provider,
  );

  /// Canonical machine readable error code (e.g. `invalid_hash`).
  final String code;

  /// Human readable error message. Never contains a raw HTTP body.
  final String message;

  /// Raw error code returned by the provider, if any.
  final String? providerCode;

  /// Raw error message returned by the provider, if any.
  final String? providerMessage;

  /// Provider that produced the error, if known.
  final ProviderType? provider;

  /// Sanitized HTTP response body for debugging, if any. Never shown to
  /// users and never part of [message].
  final String? debugBody;

  /// Converts this exception to a JSON-compatible map.
  Map<String, dynamic> toJson() => {
    'errorCode': code,
    'errorMessage': message,
    'providerCode': ?providerCode,
    'providerMessage': ?providerMessage,
    if (provider != null) 'provider': provider!.name,
    'success': false,
  };

  @override
  String toString() => '$_typeName($code): $message';

  String get _typeName => switch (this) {
    PaymentSecurityException() => 'PaymentSecurityException',
    PaymentNetworkException() => 'PaymentNetworkException',
    PaymentDeclinedException() => 'PaymentDeclinedException',
    PaymentProviderException() => 'PaymentProviderException',
    ValidationException() => 'ValidationException',
  };

  /// Kullanıcıya gösterilebilir mesaj (TR). Prefer `PaymentMessages`.
  String get userFriendlyMessage => message;

  /// Provider mesajının sanitize edilmiş versiyonu.
  String? get sanitizedProviderMessage =>
      providerMessage != null ? _sanitizeMessage(providerMessage!) : null;

  /// Debug için detaylı bilgi. Do not write to production logs.
  String get debugInfo =>
      '$_typeName(code: $code, message: $message, '
      'providerCode: $providerCode, providerMessage: $providerMessage, '
      'provider: $provider)';

  /// Sanitizes provider messages to remove potentially sensitive information.
  ///
  /// Removes:
  /// * SQL keywords (SELECT, INSERT, etc.)
  /// * File paths (Unix and Windows)
  /// * Stack trace patterns
  /// * Long messages (truncated to 500 chars)
  static String _sanitizeMessage(String message) {
    var sanitized = message;

    // Remove SQL-like patterns
    sanitized = sanitized.replaceAll(
      RegExp(
        r'\b(SELECT|INSERT|UPDATE|DELETE|DROP|CREATE|ALTER|TRUNCATE|EXEC|EXECUTE)\b',
        caseSensitive: false,
      ),
      '[FILTERED]',
    );

    // Remove file paths (Unix style)
    sanitized = sanitized.replaceAll(RegExp(r'/(?:[\w\-./]+)+'), '[PATH]');

    // Remove file paths (Windows style)
    sanitized = sanitized.replaceAll(
      RegExp(r'[A-Z]:\\(?:[\w\-\\]+)+', caseSensitive: false),
      '[PATH]',
    );

    // Remove stack trace patterns
    sanitized = sanitized.replaceAll(RegExp(r'at\s+[\w.$<>]+\([^)]*\)'), '');

    // Remove common sensitive patterns
    sanitized = sanitized.replaceAll(
      RegExp(r'(password|secret|key|token)\s*[=:]\s*\S+', caseSensitive: false),
      r'$1=[REDACTED]',
    );

    // Truncate long messages
    if (sanitized.length > 500) {
      sanitized = '${sanitized.substring(0, 500)}... [truncated]';
    }

    return sanitized.trim();
  }
}

/// The request was rejected because authenticity could not be proven:
/// missing/invalid signature or hash, unverified provider flow, or a callback
/// amount that does not match the order.
final class PaymentSecurityException extends PaymentException {
  /// Creates a security exception.
  const PaymentSecurityException({
    required super.code,
    required super.message,
    super.providerCode,
    super.providerMessage,
    super.provider,
  }) : super._();

  /// Codes that are always security errors.
  static const codes = {
    'invalid_hash',
    'invalid_signature',
    'provider_unverified',
    'amount_mismatch',
  };
}

/// Transport failure (connection, timeout, unexpected gateway response).
///
/// The payment outcome is **unknown**: it may or may not have been charged.
/// Do not treat it as failed; query the status instead.
final class PaymentNetworkException extends PaymentException {
  /// Creates a network exception.
  const PaymentNetworkException({
    required super.code,
    required super.message,
    super.providerMessage,
    super.provider,
    super.debugBody,
    this.isRetriable = true,
  }) : super._();

  /// Whether repeating the *same* request is safe at the transport level.
  /// Non-idempotent payment calls are still never retried automatically.
  final bool isRetriable;

  /// The payment outcome after a network failure is always
  /// [PaymentStatus.unknown]: the request may have reached the provider.
  /// Query the status (with the same order id / idempotency key) before
  /// trying again.
  PaymentStatus get paymentStatus => PaymentStatus.unknown;
}

/// The issuer or provider declined the payment.
final class PaymentDeclinedException extends PaymentException {
  /// Creates a decline exception.
  const PaymentDeclinedException({
    required this.reason,
    required super.code,
    required super.message,
    super.providerCode,
    super.providerMessage,
    super.provider,
  }) : super._();

  /// Canonical decline reason.
  final DeclineReason reason;

  /// Stable canonical `code` used for [reason] (kept compatible with 3.x
  /// codes such as `insufficient_funds` and `threeds_failed`).
  static String codeForReason(DeclineReason reason) => switch (reason) {
    DeclineReason.insufficientFunds => 'insufficient_funds',
    DeclineReason.invalidCard => 'invalid_card',
    DeclineReason.expiredCard => 'expired_card',
    DeclineReason.cvvMismatch => 'invalid_cvv',
    DeclineReason.threeDsFailed => 'threeds_failed',
    DeclineReason.limitExceeded => 'limit_exceeded',
    DeclineReason.fraudSuspected => 'fraud_suspected',
    _ => 'declined',
  };

  /// Canonical codes that map to a decline, or `null`.
  static DeclineReason? reasonForCode(String code) => switch (code) {
    'insufficient_funds' => DeclineReason.insufficientFunds,
    'invalid_card' => DeclineReason.invalidCard,
    'expired_card' => DeclineReason.expiredCard,
    'invalid_cvv' => DeclineReason.cvvMismatch,
    'threeds_failed' => DeclineReason.threeDsFailed,
    'limit_exceeded' => DeclineReason.limitExceeded,
    'declined' => DeclineReason.doNotHonor,
    'fraud_suspected' => DeclineReason.fraudSuspected,
    _ => null,
  };
}

/// The provider returned an error that is not a decline (configuration,
/// authentication, unsupported operation, malformed response, ...).
final class PaymentProviderException extends PaymentException {
  /// Creates a provider exception.
  const PaymentProviderException({
    required super.code,
    required super.message,
    super.providerCode,
    super.providerMessage,
    super.provider,
    super.debugBody,
  }) : super._();
}

/// The request is invalid; nothing was sent to the provider.
///
/// ```dart
/// try {
///   request.validate();
/// } on ValidationException catch (e) {
///   print(e.errors);
/// }
/// ```
final class ValidationException extends PaymentException {
  /// Creates a validation exception with the given errors.
  const ValidationException({required this.errors, this.field})
    : super._(code: 'validation_error', message: 'Validation failed');

  /// Creates a validation exception with a single error.
  factory ValidationException.single(String error, {String? field}) =>
      ValidationException(errors: [error], field: field);

  /// Creates a validation exception for an invalid field.
  factory ValidationException.invalidField(String fieldName, String reason) =>
      ValidationException(errors: ['$fieldName: $reason'], field: fieldName);

  /// List of validation error messages.
  final List<String> errors;

  /// The specific field that failed validation, if any.
  final String? field;

  /// The first error message.
  @override
  String get message => errors.isNotEmpty ? errors.first : 'Validation failed';

  /// All errors joined with `; `.
  String get allErrors => errors.join('; ');

  /// Whether there are any errors.
  bool get hasErrors => errors.isNotEmpty;

  /// Number of errors.
  int get errorCount => errors.length;

  /// User-friendly message in Turkish.
  @override
  String get userFriendlyMessage {
    if (errors.isEmpty) return 'Doğrulama hatası';
    if (errors.length == 1) return errors.first;
    return '${errors.length} doğrulama hatası: '
        '${errors.take(3).join(", ")}${errors.length > 3 ? "..." : ""}';
  }

  @override
  String toString() => 'ValidationException: $allErrors';

  /// Debug information.
  @override
  String get debugInfo => 'ValidationException(field: $field, errors: $errors)';
}
