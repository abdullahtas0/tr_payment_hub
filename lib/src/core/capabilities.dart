/// What each provider adapter supports.
library;

import 'enums.dart';

/// A feature a payment provider adapter may offer.
enum Capability {
  /// Provider-hosted payment page (no card data in your app or server).
  hostedCheckout,

  /// 3D Secure card payment.
  threeDs,

  /// Card payment without 3D Secure.
  nonThreeDs,

  /// Installment options for a card.
  installments,

  /// Card BIN lookup (bank, card type, scheme).
  binLookup,

  /// Stored cards (tokenized).
  savedCards,

  /// Full refund.
  refund,

  /// Partial refund.
  partialRefund,

  /// Cancel (void) before settlement.
  cancel,

  /// Server-side payment status query.
  statusQuery,

  /// Verifiable signature on callbacks/webhooks.
  webhookSignature,
}

/// How well a [Capability] is supported.
enum Support {
  /// Implemented and verified against the provider documentation.
  supported,

  /// Not available through this package.
  unavailable,

  /// Implemented, but the provider must enable it for the merchant.
  requiresActivation,

  /// Implemented but not verified against provider docs or sandbox.
  experimental,

  /// Support is not known.
  unknown,
}

/// Support level of one capability with a short explanation.
final class CapabilityStatus {
  /// Creates a capability status.
  const CapabilityStatus(this.support, this.reason);

  /// Support level.
  final Support support;

  /// Why the capability has this level.
  final String reason;

  /// Whether the capability can be used (supported or requiresActivation).
  bool get isUsable =>
      support == Support.supported || support == Support.requiresActivation;
}

const _notYet = 'Not implemented in this package.';

/// The capability table of a provider adapter.
final class ProviderCapabilities {
  /// Creates a capability table. Missing capabilities count as
  /// [Support.unknown].
  const ProviderCapabilities(this.provider, this.values);

  /// The provider described by this table.
  final ProviderType provider;

  /// Status per capability.
  final Map<Capability, CapabilityStatus> values;

  /// Status of [capability].
  CapabilityStatus operator [](Capability capability) =>
      values[capability] ??
      const CapabilityStatus(Support.unknown, 'Not documented.');

  /// Whether [capability] is supported (including `requiresActivation`).
  bool supports(Capability capability) => this[capability].isUsable;

  /// Capabilities of the built-in adapter for [type].
  static ProviderCapabilities of(ProviderType type) => switch (type) {
    ProviderType.iyzico => iyzico,
    ProviderType.paytr => paytr,
    ProviderType.param => param,
    ProviderType.sipay => sipay,
  };

  /// iyzico adapter.
  static const iyzico = ProviderCapabilities(ProviderType.iyzico, {
    Capability.hostedCheckout: CapabilityStatus(
      Support.supported,
      'Checkout Form initialize/retrieve with response signatures.',
    ),
    Capability.threeDs: CapabilityStatus(
      Support.supported,
      'Callback mdStatus and response signature are verified.',
    ),
    Capability.nonThreeDs: CapabilityStatus(
      Support.supported,
      'Card data passes through your server (PCI DSS scope).',
    ),
    Capability.installments: CapabilityStatus(
      Support.supported,
      'Installment info endpoint.',
    ),
    Capability.binLookup: CapabilityStatus(Support.unavailable, _notYet),
    Capability.savedCards: CapabilityStatus(
      Support.supported,
      'iyzico card storage.',
    ),
    Capability.refund: CapabilityStatus(
      Support.supported,
      'Amount-based refund (/v2/payment/refund) over paymentId.',
    ),
    Capability.partialRefund: CapabilityStatus(
      Support.supported,
      'Amount-based refund; not recommended for multi-item baskets.',
    ),
    Capability.cancel: CapabilityStatus(
      Support.supported,
      'Same-day cancel of the full payment.',
    ),
    Capability.statusQuery: CapabilityStatus(
      Support.supported,
      'Payment retrieve endpoint.',
    ),
    Capability.webhookSignature: CapabilityStatus(
      Support.requiresActivation,
      'X-IYZ-SIGNATURE-V3; iyzico must enable it for the merchant.',
    ),
  });

  /// PayTR adapter.
  static const paytr = ProviderCapabilities(ProviderType.paytr, {
    Capability.hostedCheckout: CapabilityStatus(
      Support.supported,
      'iFrame API; result from the hash-verified notification.',
    ),
    Capability.threeDs: CapabilityStatus(
      Support.supported,
      'Result comes from the hash-verified callback.',
    ),
    Capability.nonThreeDs: CapabilityStatus(
      Support.requiresActivation,
      'Direct API (experimental, PCI DSS SAQ D); PayTR must enable Non-3D.',
    ),
    Capability.installments: CapabilityStatus(
      Support.supported,
      'Installment rates endpoint.',
    ),
    Capability.binLookup: CapabilityStatus(
      Support.supported,
      'BIN query service.',
    ),
    Capability.savedCards: CapabilityStatus(
      Support.requiresActivation,
      'Card Storage API (list, delete); PayTR must enable CAPI.',
    ),
    Capability.refund: CapabilityStatus(Support.supported, 'Refund API.'),
    Capability.partialRefund: CapabilityStatus(
      Support.supported,
      'Refund API with return_amount.',
    ),
    Capability.cancel: CapabilityStatus(
      Support.unavailable,
      'PayTR uses the refund API for cancellations.',
    ),
    Capability.statusQuery: CapabilityStatus(
      Support.supported,
      'Status query API.',
    ),
    Capability.webhookSignature: CapabilityStatus(
      Support.supported,
      'Callback hash (HMAC-SHA256) is verified.',
    ),
  });

  static const _unverified =
      'Signature formulas are not verified against official documentation or '
      'a sandbox.';

  /// Param adapter (experimental).
  static const param = ProviderCapabilities(ProviderType.param, {
    Capability.hostedCheckout: CapabilityStatus(Support.unavailable, _notYet),
    Capability.threeDs: CapabilityStatus(
      Support.unavailable,
      '3DS completion fails closed (provider_unverified).',
    ),
    Capability.nonThreeDs: CapabilityStatus(Support.experimental, _unverified),
    Capability.installments: CapabilityStatus(
      Support.experimental,
      _unverified,
    ),
    Capability.binLookup: CapabilityStatus(Support.unavailable, _notYet),
    Capability.savedCards: CapabilityStatus(Support.unavailable, _notYet),
    Capability.refund: CapabilityStatus(Support.experimental, _unverified),
    Capability.partialRefund: CapabilityStatus(
      Support.experimental,
      _unverified,
    ),
    Capability.cancel: CapabilityStatus(Support.unavailable, _notYet),
    Capability.statusQuery: CapabilityStatus(Support.experimental, _unverified),
    Capability.webhookSignature: CapabilityStatus(
      Support.unavailable,
      _unverified,
    ),
  });

  /// Sipay adapter (experimental).
  static const sipay = ProviderCapabilities(ProviderType.sipay, {
    Capability.hostedCheckout: CapabilityStatus(Support.unavailable, _notYet),
    Capability.threeDs: CapabilityStatus(
      Support.experimental,
      'hash_key v2 is checked and the result comes from a status query; '
      'not verified against a sandbox.',
    ),
    Capability.nonThreeDs: CapabilityStatus(Support.experimental, _unverified),
    Capability.installments: CapabilityStatus(
      Support.experimental,
      _unverified,
    ),
    Capability.binLookup: CapabilityStatus(Support.unavailable, _notYet),
    Capability.savedCards: CapabilityStatus(Support.experimental, _unverified),
    Capability.refund: CapabilityStatus(Support.experimental, _unverified),
    Capability.partialRefund: CapabilityStatus(
      Support.experimental,
      _unverified,
    ),
    Capability.cancel: CapabilityStatus(Support.unavailable, _notYet),
    Capability.statusQuery: CapabilityStatus(Support.experimental, _unverified),
    Capability.webhookSignature: CapabilityStatus(
      Support.experimental,
      'hash_key v2 per https://apidocs.sipay.com.tr/hash-validation-2106880m0',
    ),
  });

  /// All built-in adapters, in README order.
  static const all = [iyzico, paytr, param, sipay];
}

/// Renders the README capability matrix (Markdown table).
String renderCapabilityMatrix([
  List<ProviderCapabilities> providers = ProviderCapabilities.all,
]) {
  const labels = {
    Support.supported: 'yes',
    Support.unavailable: '–',
    Support.requiresActivation: 'activation',
    Support.experimental: 'experimental',
    Support.unknown: '?',
  };
  final buffer = StringBuffer()
    ..writeln('| Capability | ${providers.map(_name).join(' | ')} |')
    ..writeln('|---|${providers.map((_) => '---').join('|')}|');
  for (final c in Capability.values) {
    buffer.writeln(
      '| `${c.name}` | '
      '${providers.map((p) => labels[p[c].support]).join(' | ')} |',
    );
  }
  return buffer.toString();
}

String _name(ProviderCapabilities p) => switch (p.provider) {
  ProviderType.iyzico => 'iyzico',
  ProviderType.paytr => 'PayTR',
  ProviderType.param => 'Param',
  ProviderType.sipay => 'Sipay',
};
