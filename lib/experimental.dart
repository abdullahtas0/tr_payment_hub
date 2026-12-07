/// Experimental providers: Param and Sipay.
///
/// **Not production ready.** Their hash/signature formulas are not verified
/// against official documentation or a sandbox, so unverifiable flows fail
/// closed:
///
/// * Param 3DS completion always throws `PaymentException` with code
///   `provider_unverified`.
/// * Sipay 3DS completion requires a valid Hash v2 `hash_key` and takes the
///   result from a server-side status query, never from the callback.
///
/// See `ProviderCapabilities.param` / `ProviderCapabilities.sipay` and
/// `docs/provider-sources.md`.
///
/// ```dart
/// import 'package:tr_payment_hub/tr_payment_hub.dart';
/// import 'package:tr_payment_hub/experimental.dart';
///
/// final provider = SipayProvider();
/// ```
library;

export 'src/core/config.dart' show ParamConfig, SipayConfig;
export 'src/providers/param/param_provider.dart';
export 'src/providers/sipay/sipay_provider.dart';
