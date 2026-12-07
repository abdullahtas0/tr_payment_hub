import 'dart:io';

import 'package:test/test.dart';
import 'package:tr_payment_hub/experimental.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

void main() {
  test('every built-in adapter declares every capability with a reason', () {
    for (final p in ProviderCapabilities.all) {
      for (final c in Capability.values) {
        expect(p.values.containsKey(c), isTrue, reason: '${p.provider} $c');
        expect(p[c].reason, isNotEmpty, reason: '${p.provider} $c');
      }
    }
  });

  test('providers expose their own table', () {
    expect(IyzicoProvider().capabilities, same(ProviderCapabilities.iyzico));
    expect(PayTRProvider().capabilities, same(ProviderCapabilities.paytr));
    expect(ParamProvider().capabilities, same(ProviderCapabilities.param));
    expect(SipayProvider().capabilities, same(ProviderCapabilities.sipay));
    for (final t in ProviderType.values) {
      expect(ProviderCapabilities.of(t).provider, t);
    }
  });

  test('Param and Sipay are never marked supported', () {
    for (final p in [ProviderCapabilities.param, ProviderCapabilities.sipay]) {
      for (final c in Capability.values) {
        expect(p[c].support, isNot(Support.supported), reason: '$c');
      }
    }
    // Param 3DS completion fails closed.
    expect(
      ProviderCapabilities.param[Capability.threeDs].support,
      Support.unavailable,
    );
  });

  test('a missing feature is unavailable with a reason', () {
    final saved = ProviderCapabilities.param[Capability.savedCards];
    expect(saved.support, Support.unavailable);
    expect(saved.reason, isNotEmpty);
    expect(ProviderCapabilities.param.supports(Capability.savedCards), isFalse);
  });

  test('supports() counts requiresActivation as usable', () {
    expect(ProviderCapabilities.paytr.supports(Capability.nonThreeDs), isTrue);
    expect(ProviderCapabilities.paytr.supports(Capability.cancel), isFalse);
    expect(
      ProviderCapabilities.sipay.supports(Capability.refund),
      isFalse,
      reason: 'experimental is not usable by default',
    );
  });

  test('README matrix matches the generated one', () {
    final readme = File('README.md').readAsStringSync();
    const start = '<!-- capability-matrix:start -->\n';
    const end = '<!-- capability-matrix:end -->';
    final from = readme.indexOf(start);
    final to = readme.indexOf(end);
    expect(from, greaterThanOrEqualTo(0));
    expect(
      readme.substring(from + start.length, to),
      renderCapabilityMatrix(),
      reason: 'run: dart run tool/gen_capability_matrix.dart',
    );
  });
}
