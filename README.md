# TR Payment Hub

[![Pub Version](https://img.shields.io/pub/v/tr_payment_hub)](https://pub.dev/packages/tr_payment_hub)
[![CI](https://github.com/abdullahtas0/tr_payment_hub/actions/workflows/ci.yml/badge.svg)](https://github.com/abdullahtas0/tr_payment_hub/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

**[Türkçe](README_TR.md)**

**Take payments in Turkey from a Dart backend and a Flutter app, with
iyzico or PayTR, without card data ever touching your code.**

## Why

| Problem | What you get |
|---|---|
| Wiring a Turkish payment provider takes days: hash formulas, 3DS redirects, callbacks, test accounts. | `trph init` creates a working server and app; `trph mock` emulates iyzico and PayTR locally. The goal: a first test payment within 15 minutes, no provider account needed. |
| You cannot tell whether your integration is safe until money goes missing. | Callbacks are verified (PayTR hash, iyzico signed retrieve), amounts are compared with the order and every state change happens exactly once. `trph verify` attacks your backend with forged, tampered, duplicate and out-of-order callbacks. `trph doctor` checks your configuration. |
| Switching providers means rewriting the integration. | One protocol (`/v1/sessions`) and one Flutter call (`TrCheckout.present`) for every provider. Failure codes are provider-neutral (`insufficient_funds`, `threeds_failed`, ...). |

## First payment in three commands

<!-- quickstart:start -->
```sh
dart pub global activate tr_payment_hub
trph init --provider iyzico --dir my_shop
trph mock --paytr-callback-url http://localhost:8080/pay/v1/providers/paytr/callback
```
<!-- quickstart:end -->

`my_shop/README.md` has the two commands that start the shop server and
the Flutter app against the emulator. Pay with a test card on the
emulated 3DS page. The full walk-through is in
[doc/quickstart.md](doc/quickstart.md).

## How it fits together

```
Flutter app ── TrCheckout.present ──► your server (TrPaymentServer)
     │                                    │  creates the session,
     │ provider's hosted page             │  amount from your order
     ▼                                    ▼
 iyzico Checkout Form / PayTR iFrame ──► callback, verified on the server
                                          │
                     signed webhook ◄─────┘  order becomes paid here
```

* Card numbers are entered only on the provider's page. Your app and your
  server never see them ([PCI notes](doc/pci.md)).
* Provider keys stay on the server. The app only knows the session id.
* Amounts come from your order on the server, never from the app.

### Server (pure Dart, shelf)

```dart
import 'package:shelf/shelf_io.dart' as io;
import 'package:tr_payment_hub/server.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

final iyzico = IyzicoProvider();
await iyzico.initialize(IyzicoConfig(
  merchantId: 'shop',
  apiKey: env['TRPH_IYZICO_API_KEY']!,
  secretKey: env['TRPH_IYZICO_SECRET_KEY']!,
  isSandbox: true,
));

final payments = TrPaymentServer(
  providers: {ProviderType.iyzico: iyzico},
  orderLookup: (id) => orders.find(id), // returns ServerOrder(orderId, amount)
  publicBaseUrl: Uri.parse('https://api.shop.com/pay/'),
  webhooks: HttpWebhookSender(
    url: Uri.parse('https://api.shop.com/webhooks/trph'),
    secret: env['TRPH_WEBHOOK_SECRET']!,
  ),
);
await io.serve(trphHandler(payments), 'localhost', 8080);
```

Your own endpoint creates the session for an order
(`payments.createSession(CreateSessionRequest(...))`) and your webhook
receiver checks `WebhookSignature.verify` before marking the order paid.
[`example/server`](example/server) is a complete shop backend.

### Flutter app

```dart
import 'package:tr_payment_hub_flutter/tr_payment_hub_flutter.dart';

final outcome = await TrCheckout.present(
  context,
  client: TrCheckoutClient(baseUrl: Uri.parse('https://api.shop.com/pay/')),
  sessionId: sessionId, // from your server
  returnUrl: Uri.parse('https://api.shop.com/return'),
);
switch (outcome) {
  case CheckoutSucceeded():
    // Show the receipt; the order is paid via the webhook.
  case CheckoutFailed(:final reason):
    // Let the customer try again.
  case CheckoutCanceledByUser():
  case CheckoutPending():
    // Read the result later with TrCheckout.resumePending.
}
```

## Providers

**First class: iyzico and PayTR.** They are tested against the emulator,
verified against the providers' documentation ([sources](docs/provider-sources.md))
and maintained with every release.

**Experimental: Param and Sipay** (`package:tr_payment_hub/experimental.dart`).
Their signature formulas could not be verified against official
documentation, so the flows that depend on them fail closed. Do not use
them in production.

<!-- capability-matrix:start -->
| Capability | iyzico | PayTR | Param | Sipay |
|---|---|---|---|---|
| `hostedCheckout` | yes | yes | – | – |
| `threeDs` | yes | yes | – | experimental |
| `nonThreeDs` | yes | activation | experimental | experimental |
| `installments` | yes | yes | experimental | experimental |
| `binLookup` | – | yes | – | – |
| `savedCards` | yes | activation | – | experimental |
| `refund` | yes | yes | experimental | experimental |
| `partialRefund` | yes | yes | experimental | experimental |
| `cancel` | yes | – | – | – |
| `statusQuery` | yes | yes | experimental | experimental |
| `webhookSignature` | activation | yes | – | experimental |
<!-- capability-matrix:end -->

`activation`: the provider enables it on request for your merchant
account. `provider.capabilities` reports the same at runtime.

## Which package

| Package | Where it runs | Use it for |
|---|---|---|
| [`tr_payment_hub`](https://pub.dev/packages/tr_payment_hub) | Dart server, CLI | `TrPaymentServer`, providers, `trph` tools, protocol types |
| [`tr_payment_hub_flutter`](https://pub.dev/packages/tr_payment_hub_flutter) | Flutter app | `TrCheckout`, hosted page, result screens |

Your backend is not in Dart? It only has to speak the
[protocol](doc/protocol.md) (`POST /v1/sessions`, `GET /v1/sessions/{id}`,
provider callbacks); `TrCheckout` works with any server that does, and
`trph verify` tests it.

## Tools

| Command | What it does |
|---|---|
| `trph init` | Creates a shop server and Flutter app ([details](doc/cli.md#init)) |
| `trph mock` | Local iyzico / PayTR emulator with a 3DS test page and failure scenarios |
| `trph verify` | Contract and security tests against your backend |
| `trph doctor` | Checks keys, sandbox mode, URLs, secrets and known-vulnerable versions |

See [doc/cli.md](doc/cli.md).

## Security

* Callbacks without a valid signature or with a different amount are
  rejected; sessions change state exactly once.
* Payment calls are never retried automatically; a timeout is reported as
  `unknown` and resolved by a status query, never as a decline.
* Logs and exception messages are masked.
* Versions up to 3.2.0 are affected by
  [GHSA-3mjv-wmmq-j534](https://github.com/abdullahtas0/tr_payment_hub/security/advisories/GHSA-3mjv-wmmq-j534);
  upgrade to 3.2.1 or 4.x. `trph doctor` flags them.

Report vulnerabilities privately through
[GitHub security advisories](https://github.com/abdullahtas0/tr_payment_hub/security/advisories/new).

## Documentation

* [Quickstart](doc/quickstart.md)
* [Turkey payments 101](doc/turkey-payments-101.md): installments, BIN,
  Troy, 3DS, identity numbers, opening a merchant account
* [PCI DSS scope](doc/pci.md)
* [Verification passport](doc/verification.md): how each provider operation is tested
* [Protocol v1](doc/protocol.md) and [OpenAPI](protocol/openapi.yaml)
* [CLI](doc/cli.md)
* [Migrating from 3.x](MIGRATION.md) and [changelog](CHANGELOG.md)
* [llms.txt](llms.txt) for coding assistants

> **Watch out:** `si_pay_flutter` on pub.dev is not a Sipay SDK. It is a
> dependency-confusion canary (version 99.9.0) with a native Android
> plugin, published by an unrelated party. Do not add it.

## Contributing

Issues and pull requests are welcome. Run `dart format`, `dart analyze`
and `dart test` before sending a change. Provider formulas must cite the
provider's official documentation.

## License

MIT. See [LICENSE](LICENSE).
