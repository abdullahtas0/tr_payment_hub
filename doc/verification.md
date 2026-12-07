# Verification passport

How each provider operation is checked. Three independent kinds of
evidence:

* **KAT** (known-answer tests): signature and token formulas are checked
  against fixed vectors in `test/fixtures/kat/`. Each vector cites the
  provider's documentation page; `doc` vectors are copied from that page,
  `derived` vectors were computed independently from the documented
  formula ([sources](../docs/provider-sources.md)). The number is the
  vector count.
* **Mock:** the operation runs end to end against `trph mock` in CI,
  including the reference server (`example/server`) and `trph verify`.
* **Real sandbox:** date of the last passing run against the provider's
  own sandbox (`test/integration`), or `pending`.

<!-- verification:start -->
| Provider | Operation | KAT | Mock | Real sandbox | Docs |
|---|---|---|---|---|---|
| iyzico | `IYZWSv2` request signing | ✓ 2 | ✓ | pending | [docs](https://docs.iyzico.com/en/getting-started/preliminaries/authentication/hmacsha256-auth) |
| iyzico | Checkout Form initialize | – | ✓ | pending | [docs](https://docs.iyzico.com/en/payment-methods/checkoutform/cf-implementation/cf-initialize) |
| iyzico | Checkout Form retrieve (callback) | – | ✓ | pending | [docs](https://docs.iyzico.com/en/payment-methods/checkoutform/cf-implementation/cf-retrieve) |
| iyzico | Response `signature` validation | ✓ 2 | ✓ | pending | [docs](https://docs.iyzico.com/en/advanced/response-signature-validation) |
| iyzico | 3DS callback signature | ✓ 2 | – | pending | [docs](https://docs.iyzico.com/en/advanced/response-signature-validation) |
| iyzico | Refund | – | ✓ | pending | [docs](https://docs.iyzico.com/en/advanced/refund-and-cancel) |
| iyzico | Cancel | – | ✓ | pending | [docs](https://docs.iyzico.com/en/advanced/refund-and-cancel) |
| iyzico | Webhook `X-IYZ-SIGNATURE-V3` | ✓ 2 | – | pending | [docs](https://docs.iyzico.com/en/advanced/webhook) |
| PayTR | iFrame token | ✓ 1 | ✓ | pending | [docs](https://dev.paytr.com/iframe-api/iframe-api-1-adim) |
| PayTR | Notification (callback) hash | ✓ 2 | ✓ | pending | [docs](https://dev.paytr.com/iframe-api/iframe-api-2-adim) |
| PayTR | Status query | ✓ 1 | ✓ | pending | [docs](https://dev.paytr.com/durum-sorgu) |
| PayTR | Refund | ✓ 1 | ✓ | pending | [docs](https://dev.paytr.com/iade-api) |
| PayTR | Installment rates | ✓ 1 | – | pending | [docs](https://dev.paytr.com/direkt-api/taksit-sorgulama) |
| PayTR | BIN query | ✓ 1 | – | pending | [docs](https://dev.paytr.com/direkt-api/bin-sorgulama-servisi) |
| PayTR | Card storage (list, delete) | ✓ 2 | – | pending | [docs](https://dev.paytr.com/direkt-api/kart-saklama-api/kayitli-kart-listesi) |
| PayTR | Direct API payment (experimental) | ✓ 1 | – | pending | [docs](https://dev.paytr.com/direkt-api/direkt-api-1-adim) |
<!-- verification:end -->

Param and Sipay are experimental and not listed; their unverified flows
fail closed.

## Updating

The table is generated:

```sh
dart run tool/update_verification.dart --report sandbox_report.json
```

The report comes from the sandbox tests and lists
`{"provider", "operation", "passed", "date"}` results; passing results
update the dates kept in `doc/verification.json`. KAT counts are read from
the fixtures, so adding a vector updates the table on the next run. CI
fails when the table is out of date (`--check`).
