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

/// Ödeme durumu
enum PaymentStatus {
  /// Payment started but not yet final.
  pending,

  /// Payment completed successfully.
  success,

  /// Payment failed.
  failed,

  /// Payment fully refunded.
  refunded,

  /// Payment partially refunded.
  partiallyRefunded,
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
