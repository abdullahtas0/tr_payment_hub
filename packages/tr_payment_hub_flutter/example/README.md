# tr_payment_hub_flutter example

A shop app that pays with `TrCheckout`: products → **Öde** → the
provider's hosted page → result. The app holds no provider credentials;
amounts are computed by the backend in [`example/server`](../../../example/server).

## Run it against the provider emulator

```sh
# 1. Provider emulator (no iyzico / PayTR account needed)
dart run tr_payment_hub:trph mock \
  --paytr-callback-url http://localhost:8080/pay/v1/providers/paytr/callback

# 2. Shop backend, in example/server
TRPH_BASE_URL_OVERRIDE=http://localhost:8787 \
TRPH_IYZICO_API_KEY=mock-iyzico-api-key \
TRPH_IYZICO_SECRET_KEY=mock-iyzico-secret-key \
TRPH_PAYTR_MERCHANT_ID=100001 \
TRPH_PAYTR_MERCHANT_KEY=mock-paytr-merchant-key \
TRPH_PAYTR_MERCHANT_SALT=mock-paytr-merchant-salt \
TRPH_WEBHOOK_SECRET=$(openssl rand -hex 32) \
dart run bin/server.dart

# 3. This app (Android emulator: SHOP_URL=http://10.0.2.2:8080/)
flutter run --dart-define=SHOP_URL=http://localhost:8080/
```

On the emulated 3DS page choose a test card and **3DS onayla** or
**3DS reddet**. `trph mock --scenario insufficient_funds` (or `timeout`,
`duplicate_callback`, ...) changes what the emulator does.

## What to look at

- `lib/shop_api.dart`: the app only sends product ids and quantities.
- `lib/shop_app.dart`: `TrCheckout.present` and `TrCheckout.resumePending`.
- Orders become paid only through the signed webhook on the backend.
