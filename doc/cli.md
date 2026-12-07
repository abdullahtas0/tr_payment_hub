# trph

`trph` ships with `tr_payment_hub`:

```sh
dart pub global activate tr_payment_hub   # then: trph <command>
dart run tr_payment_hub:trph <command>     # inside a project that depends on it
```

Exit codes: `0` success, `1` a check failed, `64` usage error. Colors are
off when `NO_COLOR` is set or output is not a terminal.

## init

```sh
trph init [--provider iyzico|paytr] [--dir my_shop] [--force]
```

Creates `server/` (shelf + `TrPaymentServer`), `app/` (Flutter +
`TrCheckout`), `.env.example` and `README.md`. The code is generated from
the reference examples (`example/server` and the `tr_payment_hub_flutter`
example app), which CI tests end to end. A non-empty directory is not
touched without `--force`; `--force` rewrites the generated files and
keeps everything else.

## mock

```sh
trph mock [--port 8787] [--host localhost] [--provider iyzico|paytr|all]
          [--scenario success|3ds_fail|insufficient_funds|timeout|duplicate_callback|out_of_order]
          [--paytr-callback-url URL]
trph mock cards
```

A local emulator of the iyzico Checkout Form (initialize, retrieve,
payment detail, refund, cancel; signed requests and responses) and the
PayTR iFrame API (token, status query, refund, notification). Point the
providers at it with `baseUrlOverride` (`TRPH_BASE_URL_OVERRIDE`) and use
its test credentials:

| Provider | Credentials |
|---|---|
| iyzico | API key `mock-iyzico-api-key`, secret `mock-iyzico-secret-key` |
| PayTR | merchant id `100001`, key `mock-paytr-merchant-key`, salt `mock-paytr-merchant-salt` |

| Scenario | Behaviour |
|---|---|
| `success` | The payment succeeds; one callback |
| `3ds_fail` | 3D Secure fails |
| `insufficient_funds` | The bank declines |
| `timeout` | The payment succeeds, but the first status call answers 504 and PayTR sends no notification |
| `duplicate_callback` | The callback arrives twice |
| `out_of_order` | PayTR sends a stale `failed` notification after the success |

The same emulator is available to tests as `MockProviderServer` in
`package:tr_payment_hub/mock.dart`.

## verify

```sh
trph verify --target URL --order-id ID --amount 150.50
            [--provider iyzico|paytr] [--currency TRY] [--scenario all]
            [--header "Authorization: Bearer x"] [--mock-port 8787]
```

Contract tests for a backend that implements the protocol and uses the
emulator. Each scenario creates a session with `POST /v1/sessions`, sends
a callback and reads `GET /v1/sessions/{id}`:

| Scenario | Expected |
|---|---|
| `valid` | `succeeded` |
| `missing-signature`, `broken-signature` | callback rejected, session not succeeded |
| `tampered-amount` | callback rejected |
| `foreign-merchant` | callback rejected |
| `duplicate` | one state change |
| `out-of-order` | stays `succeeded` |

Exit code `1` when any scenario fails. `ContractVerifier` in
`package:tr_payment_hub/mock.dart` runs the same checks from a test.

## doctor

```sh
trph doctor [--env-file .env] [--lockfile pubspec.lock] [--online] [--ci]
```

Reads the `TRPH_*` variables from the file and the environment and checks
for: live keys with `TRPH_SANDBOX=true` and the reverse, plain `http://`
public URLs, an unreachable callback URL (`--online`), disabled log
masking, webhook secrets shorter than 32 bytes, a mock override left in
place, and `tr_payment_hub` versions with a known advisory. With `--ci`
any error exits with `1`.

Variables: `TRPH_PROVIDER`, `TRPH_SANDBOX`, `TRPH_IYZICO_API_KEY`,
`TRPH_IYZICO_SECRET_KEY`, `TRPH_PAYTR_MERCHANT_ID`,
`TRPH_PAYTR_MERCHANT_KEY`, `TRPH_PAYTR_MERCHANT_SALT`,
`TRPH_PUBLIC_BASE_URL`, `TRPH_WEBHOOK_SECRET`, `TRPH_LOG_MASKING`,
`TRPH_BASE_URL_OVERRIDE`.

## version

```sh
trph version
```
