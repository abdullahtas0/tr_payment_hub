# Payment requirements

Lasting requirements of `tr_payment_hub` and `tr_payment_hub_flutter`.
Every requirement has an automated check, listed under it; a change that
breaks one of them is a bug, not a behaviour change.

## callback: verification fails closed

A callback without a hash or signature, with an invalid one, or with a
failed `mdStatus` throws `PaymentSecurityException` (3.2.1:
`PaymentException(code: 'invalid_hash')`). The result is never `success`.

- `test/paytr_provider_test.dart`: "rejects a callback without hash"
- `test/iyzico_hosted_test.dart`: "a non-3DS response without a signature fails closed"
- `test/server_test.dart`: "a forged callback is rejected and changes nothing", "a forged retrieve signature is rejected"
- `test/cli/verify_test.dart`: "exit 1 against a backend that trusts unsigned callbacks"

## callback: the status field of a callback is not trusted

A Param or Sipay callback that says `Sonuc=1` or `status=success` but
whose signature cannot be verified is not a success. Success is decided
only by signature verification and a server-side status query; otherwise
an exception is thrown.

- `test/param_provider_test.dart`: "forged Sonuc=1 callback never returns success"
- `test/sipay_provider_test.dart`: "forged status=success without hash_key is rejected"

## sandbox: the environment comes from the config

With `isSandbox: false` no request sends `test_mode=1` or `debug_on=1`.

- `test/paytr_provider_test.dart`: "iFrame request sends test_mode=0 and debug_on=0 in live mode", "direct request sends debug_on=0 in live mode"

## money: amounts are integer minor units

1,50 TL is `Money.minor(150, TRY)`. Formats sent to providers: PayTR
iFrame `"150"`, PayTR refund `"1.50"`, iyzico as documented without
trailing zeros; `0.1 + 0.2` is `"0.3"`.

- `test/money_test.dart`: "provider formats" group, "0.10 + 0.20 is exactly 0.30"
- `test/paytr_provider_test.dart`: "refund sends return_amount as decimal with a dot"
- `test/paytr_hosted_test.dart`: "returns the iFrame URL and signs the posted fields"

## state: a timeout is not a failure

A payment request that times out is `unknown`. It is not sent again
automatically; a status query resolves it.

- `test/state_test.dart`: "a timed-out createPayment is sent exactly once", "a timed-out refund is sent exactly once", "unknown can be resolved by a status query"
- `test/resilient_network_client_test.dart`: "non-idempotent POST that times out is sent exactly once"

## idempotency: no double charge

Two sessions created with the same `idempotencyKey` are the same session.
The same callback arriving twice completes the order once.

- `test/server_test.dart`: "the same idempotency key returns the same session", "a duplicate callback changes nothing and sends no webhook"
- `example/server/test/shop_test.dart`: contract tests (duplicate and out-of-order callbacks)

## pci: card data never reaches the merchant in the default flow

With `TrCheckout` in hosted mode, card numbers and CVVs are not part of
any Dart model, merchant API or log.

- `test/protocol_test.dart`: "no protocol schema can carry card data"

## platform: the core is pure Dart

The package imports and runs with `dart run` on a Dart VM without
Flutter.

- `tool/pure_dart_smoke.dart` (CI step "Pure Dart smoke test")

## webview: the WebView does not decide the result

The return URL is accepted only when scheme, host, port and path match
exactly; a look-alike host is rejected. The result is read from the
backend.

- `packages/tr_payment_hub_flutter/test/checkout/tr_checkout_test.dart`: "needs the same scheme, host, port and path", "a look-alike host is not the return URL; the real one is, ..."

## logging: sensitive data is masked

Card numbers (also with spaces or dashes), CVV, salt, secret, token,
password and TCKN are masked in logs.

- `test/security_test.dart`: "masks card numbers written with spaces or dashes", "masks provider-specific secret keys in maps", "should mask CVV in various formats", "masks secrets inside JSON and form strings"

## doctor: dangerous configuration breaks the build

Live keys with `isSandbox: true`, an `http://` callback or disabled masking
make `trph doctor --ci` exit with a non-zero code.

- `test/cli/doctor_test.dart`: "trph doctor --ci" group

## capabilities: unsupported features are reported honestly

A provider without saved cards reports `savedCards` as `unavailable`
with a reason, so the UI can hide the feature.

- `test/capabilities_test.dart`: "a missing feature is unavailable with a reason", "every built-in adapter declares every capability with a reason"
