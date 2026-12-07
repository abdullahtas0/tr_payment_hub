import 'package:material_ui/material_ui.dart';

/// Look of the checkout screens. Unset values come from the app's
/// [ThemeData].
@immutable
class TrCheckoutTheme {
  /// Creates a theme.
  const TrCheckoutTheme({
    this.backgroundColor,
    this.surfaceColor,
    this.accentColor,
    this.errorColor,
    this.foregroundColor,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.title,
    this.titleTextStyle,
  });

  /// Screen background.
  final Color? backgroundColor;

  /// Card / dialog surface.
  final Color? surfaceColor;

  /// Progress indicators and the primary button.
  final Color? accentColor;

  /// Error icon.
  final Color? errorColor;

  /// Text and icons on [backgroundColor] / [surfaceColor].
  final Color? foregroundColor;

  /// Corner radius of cards and buttons.
  final BorderRadius borderRadius;

  /// App bar title of the hosted page; defaults to the strings' title.
  final String? title;

  /// App bar title style.
  final TextStyle? titleTextStyle;

  /// Values resolved against [theme].
  ResolvedCheckoutTheme resolve(ThemeData theme) {
    final scheme = theme.colorScheme;
    return ResolvedCheckoutTheme(
      background: backgroundColor ?? scheme.surface,
      surface: surfaceColor ?? scheme.surfaceContainerHigh,
      accent: accentColor ?? scheme.primary,
      onAccent: accentColor == null
          ? scheme.onPrimary
          : (ThemeData.estimateBrightnessForColor(accentColor!) ==
                    Brightness.dark
                ? Colors.white
                : Colors.black),
      error: errorColor ?? scheme.error,
      foreground: foregroundColor ?? scheme.onSurface,
      borderRadius: borderRadius,
    );
  }

  /// Copy with some values replaced.
  TrCheckoutTheme copyWith({
    Color? backgroundColor,
    Color? surfaceColor,
    Color? accentColor,
    Color? errorColor,
    Color? foregroundColor,
    BorderRadius? borderRadius,
    String? title,
    TextStyle? titleTextStyle,
  }) => TrCheckoutTheme(
    backgroundColor: backgroundColor ?? this.backgroundColor,
    surfaceColor: surfaceColor ?? this.surfaceColor,
    accentColor: accentColor ?? this.accentColor,
    errorColor: errorColor ?? this.errorColor,
    foregroundColor: foregroundColor ?? this.foregroundColor,
    borderRadius: borderRadius ?? this.borderRadius,
    title: title ?? this.title,
    titleTextStyle: titleTextStyle ?? this.titleTextStyle,
  );

  @override
  bool operator ==(Object other) =>
      other is TrCheckoutTheme &&
      other.backgroundColor == backgroundColor &&
      other.surfaceColor == surfaceColor &&
      other.accentColor == accentColor &&
      other.errorColor == errorColor &&
      other.foregroundColor == foregroundColor &&
      other.borderRadius == borderRadius &&
      other.title == title &&
      other.titleTextStyle == titleTextStyle;

  @override
  int get hashCode => Object.hash(
    backgroundColor,
    surfaceColor,
    accentColor,
    errorColor,
    foregroundColor,
    borderRadius,
    title,
    titleTextStyle,
  );
}

/// [TrCheckoutTheme] with every value resolved.
@immutable
class ResolvedCheckoutTheme {
  /// Creates resolved values.
  const ResolvedCheckoutTheme({
    required this.background,
    required this.surface,
    required this.accent,
    required this.onAccent,
    required this.error,
    required this.foreground,
    required this.borderRadius,
  });

  /// Screen background.
  final Color background;

  /// Card surface.
  final Color surface;

  /// Accent.
  final Color accent;

  /// Text on [accent].
  final Color onAccent;

  /// Error color.
  final Color error;

  /// Text and icon color.
  final Color foreground;

  /// Corner radius.
  final BorderRadius borderRadius;
}
