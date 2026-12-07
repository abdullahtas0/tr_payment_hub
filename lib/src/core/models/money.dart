import 'package:meta/meta.dart';

import '../enums.dart';
import '../exceptions/validation_exception.dart';

/// An amount of money stored as an integer number of minor units
/// (kuruş, cents).
///
/// Floating point is never used for money: `0.10 + 0.20` is exactly
/// `0.30` here.
///
/// ```dart
/// final price = Money.parse('1.50', Currency.tryLira); // 150 kuruş
/// final same = Money.minor(150, Currency.tryLira);
/// assert(price == same);
/// ```
///
/// Tutar her zaman tamsayı alt birimde (kuruş) tutulur.
@immutable
final class Money implements Comparable<Money> {
  /// Creates an amount from minor units, e.g. `Money.minor(150, TRY)` is
  /// 1,50 TL.
  const Money.minor(this.minor, this.currency);

  /// Zero in [currency].
  const Money.zero(this.currency) : minor = 0;

  /// Parses a decimal string such as `"1.50"`, `"1,50"` or `"1000"`.
  ///
  /// At most two fraction digits are accepted; anything else throws a
  /// [ValidationException]. Thousands separators are not supported.
  factory Money.parse(String value, Currency currency) {
    final text = value.trim().replaceAll(',', '.');
    final match = _decimal.firstMatch(text);
    if (match == null) {
      throw ValidationException(
        errors: ['Invalid amount: "$value"'],
        field: 'amount',
      );
    }
    final negative = match[1] == '-';
    final whole = int.parse(match[2]!);
    final fraction = (match[3] ?? '').padRight(2, '0');
    final minor = whole * 100 + (fraction.isEmpty ? 0 : int.parse(fraction));
    return Money.minor(negative ? -minor : minor, currency);
  }

  /// Converts a legacy `double` amount (major units) to [Money], rounding to
  /// the nearest minor unit. Prefer [Money.parse] or [Money.minor].
  factory Money.fromDouble(double amount, Currency currency) =>
      Money.minor((amount * 100).round(), currency);

  /// Reads the JSON form produced by [toJson].
  factory Money.fromJson(Map<String, dynamic> json) => Money.minor(
    json['minor'] as int,
    CurrencyCode.fromCode(json['currency'] as String),
  );

  static final _decimal = RegExp(r'^(-?)(\d+)(?:\.(\d{1,2}))?$');

  /// Amount in minor units (kuruş for TRY).
  final int minor;

  /// Currency of the amount.
  final Currency currency;

  /// Whether the amount is zero.
  bool get isZero => minor == 0;

  /// Whether the amount is below zero.
  bool get isNegative => minor < 0;

  /// The amount as a `double` in major units. Only for display or legacy
  /// APIs; never do arithmetic with it.
  double toDouble() => minor / 100;

  /// Decimal string with exactly two fraction digits, e.g. `"1.50"`.
  String toDecimalString() {
    final sign = minor < 0 ? '-' : '';
    final abs = minor.abs();
    return '$sign${abs ~/ 100}.${(abs % 100).toString().padLeft(2, '0')}';
  }

  /// Sum of two amounts in the same currency.
  Money operator +(Money other) {
    _checkCurrency(other);
    return Money.minor(minor + other.minor, currency);
  }

  /// Difference of two amounts in the same currency.
  Money operator -(Money other) {
    _checkCurrency(other);
    return Money.minor(minor - other.minor, currency);
  }

  /// This amount multiplied by an integer [factor] (e.g. a quantity).
  Money operator *(int factor) => Money.minor(minor * factor, currency);

  /// Whether this amount is greater than [other].
  bool operator >(Money other) => compareTo(other) > 0;

  /// Whether this amount is smaller than [other].
  bool operator <(Money other) => compareTo(other) < 0;

  @override
  int compareTo(Money other) {
    _checkCurrency(other);
    return minor.compareTo(other.minor);
  }

  void _checkCurrency(Money other) {
    if (other.currency != currency) {
      throw ArgumentError(
        'Currency mismatch: ${currency.code} vs ${other.currency.code}',
      );
    }
  }

  /// JSON form: `{"minor": 150, "currency": "TRY"}`.
  Map<String, dynamic> toJson() => {'minor': minor, 'currency': currency.code};

  @override
  bool operator ==(Object other) =>
      other is Money && other.minor == minor && other.currency == currency;

  @override
  int get hashCode => Object.hash(minor, currency);

  @override
  String toString() => '${toDecimalString()} ${currency.code}';
}

/// ISO 4217 codes for [Currency].
extension CurrencyCode on Currency {
  /// ISO 4217 code, e.g. `TRY`.
  String get code => switch (this) {
    Currency.tryLira => 'TRY',
    Currency.usd => 'USD',
    Currency.eur => 'EUR',
    Currency.gbp => 'GBP',
  };

  /// Looks up a [Currency] by ISO code (case-insensitive). Throws
  /// [ArgumentError] for unknown codes.
  static Currency fromCode(String code) {
    final upper = code.toUpperCase();
    for (final c in Currency.values) {
      if (c.code == upper) return c;
    }
    throw ArgumentError.value(code, 'code', 'Unknown currency');
  }
}
