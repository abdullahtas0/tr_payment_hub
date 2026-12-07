import 'package:material_ui/material_ui.dart';

/// Texts of the checkout screens. Use [TrCheckoutStrings.tr] or
/// [TrCheckoutStrings.en], [TrCheckoutStrings.forLocale], or override single
/// texts with [copyWith].
@immutable
class TrCheckoutStrings {
  /// Creates a set of texts.
  const TrCheckoutStrings({
    required this.pageTitle,
    required this.close,
    required this.loading,
    required this.loadError,
    required this.loadErrorHint,
    required this.retry,
    required this.verifying,
    required this.verifyingHint,
  });

  /// Turkish texts.
  static const tr = TrCheckoutStrings(
    pageTitle: 'Güvenli ödeme',
    close: 'Kapat',
    loading: 'Ödeme sayfası yükleniyor',
    loadError: 'Ödeme sayfası açılamadı',
    loadErrorHint: 'İnternet bağlantınızı kontrol edip tekrar deneyin.',
    retry: 'Tekrar dene',
    verifying: 'Ödeme doğrulanıyor',
    verifyingHint: 'Lütfen bu ekranı kapatmayın.',
  );

  /// English texts.
  static const en = TrCheckoutStrings(
    pageTitle: 'Secure payment',
    close: 'Close',
    loading: 'Loading the payment page',
    loadError: 'The payment page could not be opened',
    loadErrorHint: 'Check your internet connection and try again.',
    retry: 'Try again',
    verifying: 'Verifying your payment',
    verifyingHint: 'Please keep this screen open.',
  );

  /// Turkish for a Turkish [locale], English otherwise.
  static TrCheckoutStrings forLocale(Locale? locale) =>
      locale?.languageCode == 'tr' ? tr : en;

  /// Texts for the locale of [context].
  static TrCheckoutStrings of(BuildContext context) =>
      forLocale(Localizations.maybeLocaleOf(context));

  /// App bar title of the hosted page.
  final String pageTitle;

  /// Close button label.
  final String close;

  /// Shown while the hosted page loads.
  final String loading;

  /// Title of the load error screen.
  final String loadError;

  /// Hint of the load error screen.
  final String loadErrorHint;

  /// Retry button label.
  final String retry;

  /// Shown while the result is read from the backend.
  final String verifying;

  /// Hint below [verifying].
  final String verifyingHint;

  /// Copy with some texts replaced.
  TrCheckoutStrings copyWith({
    String? pageTitle,
    String? close,
    String? loading,
    String? loadError,
    String? loadErrorHint,
    String? retry,
    String? verifying,
    String? verifyingHint,
  }) => TrCheckoutStrings(
    pageTitle: pageTitle ?? this.pageTitle,
    close: close ?? this.close,
    loading: loading ?? this.loading,
    loadError: loadError ?? this.loadError,
    loadErrorHint: loadErrorHint ?? this.loadErrorHint,
    retry: retry ?? this.retry,
    verifying: verifying ?? this.verifying,
    verifyingHint: verifyingHint ?? this.verifyingHint,
  );

  @override
  bool operator ==(Object other) =>
      other is TrCheckoutStrings &&
      other.pageTitle == pageTitle &&
      other.close == close &&
      other.loading == loading &&
      other.loadError == loadError &&
      other.loadErrorHint == loadErrorHint &&
      other.retry == retry &&
      other.verifying == verifying &&
      other.verifyingHint == verifyingHint;

  @override
  int get hashCode => Object.hash(
    pageTitle,
    close,
    loading,
    loadError,
    loadErrorHint,
    retry,
    verifying,
    verifyingHint,
  );
}
