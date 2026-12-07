import 'package:material_ui/material_ui.dart';

import 'checkout_strings.dart';
import 'checkout_theme.dart';

/// Shown while the hosted payment page loads.
class TrCheckoutLoadingView extends StatelessWidget {
  /// Creates the view.
  const TrCheckoutLoadingView({
    this.theme = const TrCheckoutTheme(),
    this.strings,
    super.key,
  });

  /// Look.
  final TrCheckoutTheme theme;

  /// Texts; defaults to the context locale.
  final TrCheckoutStrings? strings;

  @override
  Widget build(BuildContext context) {
    final t = theme.resolve(Theme.of(context));
    final s = strings ?? TrCheckoutStrings.of(context);
    return ColoredBox(
      color: t.background,
      child: Center(
        child: Semantics(
          liveRegion: true,
          label: s.loading,
          child: ExcludeSemantics(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 36,
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    color: t.accent,
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  s.loading,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge
                      ?.copyWith(color: t.foreground),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown when the hosted payment page could not be loaded.
class TrCheckoutErrorView extends StatelessWidget {
  /// Creates the view.
  const TrCheckoutErrorView({
    required this.onRetry,
    required this.onClose,
    this.theme = const TrCheckoutTheme(),
    this.strings,
    super.key,
  });

  /// Called by the retry button.
  final VoidCallback onRetry;

  /// Called by the close button.
  final VoidCallback onClose;

  /// Look.
  final TrCheckoutTheme theme;

  /// Texts; defaults to the context locale.
  final TrCheckoutStrings? strings;

  @override
  Widget build(BuildContext context) {
    final t = theme.resolve(Theme.of(context));
    final s = strings ?? TrCheckoutStrings.of(context);
    final text = Theme.of(context).textTheme;
    final shape = RoundedRectangleBorder(borderRadius: t.borderRadius);
    return ColoredBox(
      color: t.background,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Icon(Icons.wifi_off_rounded, size: 48, color: t.error),
              ),
              const SizedBox(height: 16),
              Semantics(
                header: true,
                liveRegion: true,
                child: Text(
                  s.loadError,
                  textAlign: TextAlign.center,
                  style: text.titleMedium?.copyWith(color: t.foreground),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                s.loadErrorHint,
                textAlign: TextAlign.center,
                style: text.bodyMedium?.copyWith(
                  color: t.foreground.withValues(alpha: 0.72),
                ),
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton(
                    onPressed: onClose,
                    style: OutlinedButton.styleFrom(
                      shape: shape,
                      foregroundColor: t.foreground,
                      minimumSize: const Size(48, 48),
                    ),
                    child: Text(s.close),
                  ),
                  FilledButton(
                    onPressed: onRetry,
                    style: FilledButton.styleFrom(
                      shape: shape,
                      backgroundColor: t.accent,
                      foregroundColor: t.onAccent,
                      minimumSize: const Size(48, 48),
                    ),
                    child: Text(s.retry),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown while the payment result is read from the backend.
class TrCheckoutVerifyingView extends StatelessWidget {
  /// Creates the view.
  const TrCheckoutVerifyingView({
    this.theme = const TrCheckoutTheme(),
    this.strings,
    super.key,
  });

  /// Look.
  final TrCheckoutTheme theme;

  /// Texts; defaults to the context locale.
  final TrCheckoutStrings? strings;

  @override
  Widget build(BuildContext context) {
    final t = theme.resolve(Theme.of(context));
    final s = strings ?? TrCheckoutStrings.of(context);
    final text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Material(
          color: t.surface,
          shape: RoundedRectangleBorder(borderRadius: t.borderRadius),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 28, 28, 24),
            child: Semantics(
              liveRegion: true,
              label: '${s.verifying}. ${s.verifyingHint}',
              child: ExcludeSemantics(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox.square(
                      dimension: 36,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: t.accent,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      s.verifying,
                      textAlign: TextAlign.center,
                      style: text.titleMedium?.copyWith(color: t.foreground),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      s.verifyingHint,
                      textAlign: TextAlign.center,
                      style: text.bodyMedium?.copyWith(
                        color: t.foreground.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
