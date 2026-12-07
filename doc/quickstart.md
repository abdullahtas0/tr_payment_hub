# Quickstart

From nothing to a paid test order, against the local provider emulator.
You need Dart 3.10+ and, for the app, Flutter 3.47+.

## 1. Install the tools and create a project

```sh
dart pub global activate tr_payment_hub
trph init --provider iyzico --dir my_shop
```

`my_shop/` now contains:

| Path | What it is |
|---|---|
| `server/` | Shop backend: shelf + `TrPaymentServer`, orders priced on the server, signed webhook receiver |
| `app/` | Flutter app: products, **Öde**, `TrCheckout.present`, result screen |
| `.env.example` | Server settings. Provider keys go only here, never into the app |
| `README.md` | The commands below |

Use `--provider paytr` for PayTR. Running `trph init` again on a non-empty
directory does nothing unless you pass `--force`.

## 2. Start the provider emulator

```sh
trph mock --paytr-callback-url http://localhost:8080/pay/v1/providers/paytr/callback
```

It emulates the iyzico Checkout Form and PayTR iFrame APIs on
`http://localhost:8787`, with a 3DS test page. `trph mock cards` lists the
test cards. `--scenario insufficient_funds` (or `3ds_fail`, `timeout`,
`duplicate_callback`, `out_of_order`) changes what happens.

## 3. Start the server

```sh
cd my_shop/server && dart pub get && env $(grep -v '^#' ../.env.example | xargs) dart run bin/server.dart
```

`.env.example` points the server at the emulator
(`TRPH_BASE_URL_OVERRIDE`) with the emulator's test keys.

## 4. Run the app

```sh
cd my_shop/app && flutter create --platforms=android,ios . && flutter run
```

On the Android emulator add `--dart-define=SHOP_URL=http://10.0.2.2:8080/`.
Pick a product, tap **Öde**, choose a card on the 3DS page and approve.
The app shows the result read from the server; the server marks the order
paid when its webhook arrives.

## 5. Test your backend

`trph verify` runs its own emulator on port 8787, so stop `trph mock`
first and keep the server running. Create an order, then attack it:

```sh
curl -X POST localhost:8080/orders -H 'content-type: application/json' -d '{"items":[{"productId":"book","quantity":1}]}'
trph verify --target http://localhost:8080/pay --provider iyzico --order-id ORDER-1000 --amount 180.00
```

It sends valid, unsigned, wrongly signed, amount-tampered,
foreign-merchant, duplicate and out-of-order callbacks and checks that
every session ends in the right state.

## 6. Go to the sandbox, then live

1. Copy `.env.example` to `.env`, put in your sandbox keys, remove
   `TRPH_BASE_URL_OVERRIDE` and set `TRPH_PUBLIC_BASE_URL` to a public
   `https://` URL (providers must reach your callback).
2. `trph doctor --env-file .env --online` checks the configuration.
3. For PayTR, set the notification URL in the merchant panel to
   `<TRPH_PUBLIC_BASE_URL>pay/v1/providers/paytr/callback`.
4. For live keys set `TRPH_SANDBOX=false`. Run `trph doctor --ci` in
   your deployment pipeline: it fails on settings such as an iyzico
   sandbox key with `TRPH_SANDBOX=false` (and the reverse), a short
   webhook secret or a mock override left in place.
