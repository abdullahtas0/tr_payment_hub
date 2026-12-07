/// Desteklenen ödeme sağlayıcıları
enum ProviderType {
  /// iyzico ödeme sağlayıcısı
  iyzico,

  /// PayTR ödeme sağlayıcısı
  paytr,

  /// Param POS ödeme sağlayıcısı
  param,

  /// Sipay ödeme sağlayıcısı
  sipay,
  // Gelecekte eklenecekler:
  // hepsipay,
}

/// Para birimleri
enum Currency {
  /// Turkish lira (TRY).
  tryLira,

  /// US dollar (USD).
  usd,

  /// Euro (EUR).
  eur,

  /// British pound (GBP).
  gbp,
}

/// Kart tipleri
enum CardType {
  /// Credit card.
  creditCard,

  /// Debit card.
  debitCard,

  /// Prepaid card.
  prepaidCard,
}

/// Kart şeması
enum CardAssociation {
  /// Visa.
  visa,

  /// Mastercard.
  masterCard,

  /// American Express.
  amex,

  /// Troy (Turkish domestic scheme).
  troy,
}

/// Lifecycle state of a payment.
///
/// Allowed transitions are defined in `payment_state.dart`
/// (`PaymentStatusTransitions.canTransitionTo`).
enum PaymentStatus {
  /// The payment was created locally but nothing was sent yet.
  created,

  /// The customer has to act (3D Secure or a hosted payment page).
  requiresAction,

  /// The provider is processing the payment; the outcome is not final.
  processing,

  /// The payment completed successfully.
  succeeded,

  /// The payment failed or was declined.
  failed,

  /// The outcome is not known (for example the request timed out after it
  /// may have reached the provider). Query the status before retrying.
  unknown,

  /// The payment was fully refunded.
  refunded,

  /// The payment was partially refunded.
  partiallyRefunded,

  /// The payment was canceled (voided) before settlement.
  canceled;

  /// Old name of [processing].
  @Deprecated('Use PaymentStatus.processing')
  static const pending = processing;

  /// Old name of [succeeded].
  @Deprecated('Use PaymentStatus.succeeded')
  static const success = succeeded;

  /// Parses a status name, also accepting the 3.x names `pending` and
  /// `success`. Unknown values map to [unknown].
  static PaymentStatus fromName(String? name) => switch (name) {
    'pending' => processing,
    'success' => succeeded,
    _ => values.firstWhere((s) => s.name == name, orElse: () => unknown),
  };
}

/// 3DS durumu
enum ThreeDSStatus {
  /// 3DS is not required.
  notRequired,

  /// 3DS verification is pending.
  pending,

  /// 3DS verification completed.
  completed,

  /// 3DS verification failed.
  failed,
}

/// Ürün tipi
enum ItemType {
  /// Physical goods.
  physical,

  /// Virtual goods or services.
  virtual,
}
