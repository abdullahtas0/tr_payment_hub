import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_payment_hub_flutter/tr_payment_hub_flutter.dart';

Future<void> _show(
  WidgetTester tester,
  Widget child, {
  Locale locale = const Locale('tr'),
  ThemeData? theme,
}) async {
  tester.view
    ..physicalSize = const Size(390, 844)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme ?? ThemeData(colorSchemeSeed: const Color(0xFF1F6F5C)),
      locale: locale,
      supportedLocales: const [Locale('tr'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: child),
    ),
  );
  // Indeterminate progress indicators never settle; use a fixed frame.
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  group('TrCheckoutStrings', () {
    test('Turkish for tr, English otherwise', () {
      expect(
        TrCheckoutStrings.forLocale(const Locale('tr', 'TR')),
        TrCheckoutStrings.tr,
      );
      expect(
        TrCheckoutStrings.forLocale(const Locale('de')),
        TrCheckoutStrings.en,
      );
      expect(TrCheckoutStrings.forLocale(null), TrCheckoutStrings.en);
    });

    test('copyWith overrides single texts', () {
      final s = TrCheckoutStrings.tr.copyWith(verifying: 'Bekleyin');
      expect(s.verifying, 'Bekleyin');
      expect(s.retry, TrCheckoutStrings.tr.retry);
      expect(s, isNot(TrCheckoutStrings.tr));
    });
  });

  group('TrCheckoutTheme', () {
    test('falls back to the app color scheme', () {
      final app = ThemeData(colorSchemeSeed: Colors.indigo);
      final resolved = const TrCheckoutTheme().resolve(app);
      expect(resolved.accent, app.colorScheme.primary);
      expect(resolved.background, app.colorScheme.surface);
    });

    test('explicit values win; text on the accent stays readable', () {
      final resolved = const TrCheckoutTheme(
        accentColor: Color(0xFF111111),
        borderRadius: BorderRadius.zero,
      ).resolve(ThemeData());
      expect(resolved.accent, const Color(0xFF111111));
      expect(resolved.onAccent, Colors.white);
      expect(resolved.borderRadius, BorderRadius.zero);
    });
  });

  group('semantics', () {
    testWidgets('loading announces itself', (tester) async {
      final handle = tester.ensureSemantics();
      await _show(tester, const TrCheckoutLoadingView());
      expect(
        tester.getSemantics(find.bySemanticsLabel('Ödeme sayfası yükleniyor')),
        isSemantics(label: 'Ödeme sayfası yükleniyor', isLiveRegion: true),
      );
      handle.dispose();
    });

    testWidgets('verifying announces text and hint', (tester) async {
      final handle = tester.ensureSemantics();
      await _show(
        tester,
        const TrCheckoutVerifyingView(),
        locale: const Locale('en'),
      );
      expect(
        find.bySemanticsLabel(
          'Verifying your payment. Please keep this screen open.',
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('error has a header and labelled buttons', (tester) async {
      final handle = tester.ensureSemantics();
      var retried = false;
      var closed = false;
      await _show(
        tester,
        TrCheckoutErrorView(
          onRetry: () => retried = true,
          onClose: () => closed = true,
        ),
      );
      expect(
        tester.getSemantics(find.text('Ödeme sayfası açılamadı')),
        isSemantics(
          label: 'Ödeme sayfası açılamadı',
          isHeader: true,
          isLiveRegion: true,
        ),
      );
      await tester.tap(find.text('Tekrar dene'));
      await tester.tap(find.text('Kapat'));
      expect(retried, isTrue);
      expect(closed, isTrue);
      expect(tester, meetsGuideline(androidTapTargetGuideline));
      expect(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  });

  group('goldens', () {
    testWidgets('loading', (tester) async {
      await _show(tester, const TrCheckoutLoadingView());
      await expectLater(
        find.byType(TrCheckoutLoadingView),
        matchesGoldenFile('goldens/loading_tr.png'),
      );
    });

    testWidgets('error', (tester) async {
      await _show(tester, TrCheckoutErrorView(onRetry: () {}, onClose: () {}));
      await expectLater(
        find.byType(TrCheckoutErrorView),
        matchesGoldenFile('goldens/error_tr.png'),
      );
    });

    testWidgets('verifying', (tester) async {
      await _show(tester, const TrCheckoutVerifyingView());
      await expectLater(
        find.byType(Scaffold),
        matchesGoldenFile('goldens/verifying_tr.png'),
      );
    });

    testWidgets('verifying with a custom theme, English', (tester) async {
      await _show(
        tester,
        const TrCheckoutVerifyingView(
          theme: TrCheckoutTheme(
            surfaceColor: Color(0xFF14181F),
            foregroundColor: Color(0xFFF2F4F7),
            accentColor: Color(0xFFF5B942),
            borderRadius: BorderRadius.all(Radius.circular(4)),
          ),
        ),
        locale: const Locale('en'),
      );
      await expectLater(
        find.byType(Scaffold),
        matchesGoldenFile('goldens/verifying_custom_en.png'),
      );
    });
  });
}
