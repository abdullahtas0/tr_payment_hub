import 'package:material_ui/material_ui.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';
import 'package:tr_payment_hub_flutter/tr_payment_hub_flutter.dart';

import 'shop_api.dart';

/// Products -> "Öde" -> provider's hosted page -> result.
class ShopApp extends StatelessWidget {
  const ShopApp({
    required this.api,
    this.opener,
    this.resumeStore = const SharedPreferencesResumeStore(),
    super.key,
  });

  final ShopApi api;

  /// Overrides how the hosted page is shown (tests).
  final HostedPageOpener? opener;

  final CheckoutResumeStore resumeStore;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'TR Payment Hub',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: const Color(0xFF1F6F5C)),
    locale: const Locale('tr'),
    supportedLocales: const [Locale('tr'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: CartScreen(api: api, opener: opener, resumeStore: resumeStore),
  );
}

class CartScreen extends StatefulWidget {
  const CartScreen({
    required this.api,
    required this.resumeStore,
    this.opener,
    super.key,
  });

  final ShopApi api;
  final HostedPageOpener? opener;
  final CheckoutResumeStore resumeStore;

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  final _quantities = {for (final p in products) p.id: p.id == 'book' ? 1 : 0};
  var _provider = ProviderType.iyzico;
  var _busy = false;
  String? _error;

  Money get _displayTotal => products.fold(
    const Money.zero(Currency.tryLira),
    (sum, p) => sum + p.displayPrice * _quantities[p.id]!,
  );

  TrCheckoutClient get _client => widget.api.checkoutClient;

  @override
  void initState() {
    super.initState();
    _resume();
  }

  /// A payment interrupted by an app restart: show its result.
  Future<void> _resume() async {
    final outcome = await TrCheckout.resumePending(
      client: _client,
      resumeStore: widget.resumeStore,
    );
    if (outcome != null && mounted) _showResult(outcome);
  }

  Future<void> _pay() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final order = await widget.api.createOrder(_quantities);
      final sessionId = await widget.api.checkout(
        order.id,
        provider: _provider,
      );
      if (!mounted) return;
      final outcome = await TrCheckout.present(
        context,
        client: _client,
        sessionId: sessionId,
        returnUrl: widget.api.returnUrl,
        opener: widget.opener,
        resumeStore: widget.resumeStore,
      );
      if (mounted) _showResult(outcome);
    } on Exception catch (e) {
      if (mounted) setState(() => _error = 'Sipariş oluşturulamadı ($e)');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showResult(CheckoutOutcome outcome) => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => ResultScreen(outcome: outcome)),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final empty = _quantities.values.every((q) => q == 0);
    return Scaffold(
      appBar: AppBar(title: const Text('Sepet')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final p in products)
            Card(
              child: ListTile(
                title: Text(p.name),
                subtitle: Text(p.displayPrice.toString()),
                trailing: _Stepper(
                  value: _quantities[p.id]!,
                  label: p.name,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _quantities[p.id] = v),
                ),
              ),
            ),
          const SizedBox(height: 16),
          Text('Ödeme sağlayıcısı', style: text.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<ProviderType>(
            segments: const [
              ButtonSegment(value: ProviderType.iyzico, label: Text('iyzico')),
              ButtonSegment(value: ProviderType.paytr, label: Text('PayTR')),
            ],
            selected: {_provider},
            onSelectionChanged: _busy
                ? null
                : (s) => setState(() => _provider = s.single),
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(
              _error!,
              style: text.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: _busy || empty ? null : _pay,
            style: FilledButton.styleFrom(minimumSize: const Size(48, 52)),
            child: _busy
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text('Öde · $_displayTotal'),
          ),
        ),
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.value,
    required this.label,
    required this.onChanged,
  });

  final int value;
  final String label;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: '$label azalt',
        onPressed: onChanged == null || value == 0
            ? null
            : () => onChanged!(value - 1),
        icon: const Icon(Icons.remove),
      ),
      Text('$value'),
      IconButton(
        tooltip: '$label artır',
        onPressed: onChanged == null ? null : () => onChanged!(value + 1),
        icon: const Icon(Icons.add),
      ),
    ],
  );
}

class ResultScreen extends StatelessWidget {
  const ResultScreen({required this.outcome, super.key});

  final CheckoutOutcome outcome;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, color, title, detail) = switch (outcome) {
      CheckoutSucceeded() => (
        Icons.check_circle_outline,
        scheme.primary,
        'Ödeme alındı',
        'Siparişiniz hazırlanıyor.',
      ),
      CheckoutFailed(:final reason) => (
        Icons.error_outline,
        scheme.error,
        'Ödeme başarısız',
        _reasonText(reason),
      ),
      CheckoutCanceledByUser() => (
        Icons.close,
        scheme.onSurfaceVariant,
        'Ödeme iptal edildi',
        'Kartınızdan para çekilmedi.',
      ),
      CheckoutPending() => (
        Icons.hourglass_empty,
        scheme.tertiary,
        'Ödeme sonucu bekleniyor',
        'Sonuç gelince size haber vereceğiz.',
      ),
    };
    return Scaffold(
      appBar: AppBar(),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 64, color: color),
              const SizedBox(height: 16),
              Text(
                title,
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(detail, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }

  static String _reasonText(String? code) {
    final reason = code == null
        ? null
        : PaymentDeclinedException.reasonForCode(code);
    final messages = PaymentMessages.turkish.declines;
    return messages[reason ?? DeclineReason.other] ??
        messages[DeclineReason.other]!;
  }
}
