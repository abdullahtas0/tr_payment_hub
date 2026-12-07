# Provider formula sources

Every hash and signature formula in this package comes from the provider's
official documentation. Each formula is covered by known-answer tests in
`test/kat_test.dart` (fixtures in `test/fixtures/kat/`).

- `doc` vectors are copied from the documentation page.
- `derived` vectors were computed with an independent Python
  `hmac`/`hashlib` implementation of the documented formula, because the
  provider publishes no sample values (or no sample secret key).

All pages were accessed on 2026-12-07.

## iyzico

| Operation | Formula | Source | Vectors |
|---|---|---|---|
| `IYZWSv2` Authorization header | `hex(HMAC_SHA256(secretKey, randomKey + uriPath + body))`, then `"IYZWSv2 " + base64("apiKey:" + apiKey + "&randomKey:" + randomKey + "&signature:" + hex)` | https://docs.iyzico.com/en/getting-started/preliminaries/authentication/hmacsha256-auth | 2 derived |
| Response `signature` | `hex(HMAC_SHA256(secretKey, params.join(':')))`; order per operation (3DS/non-3DS: paymentId, currency, basketId, conversationId, paidPrice, price; Checkout Form retrieve: paymentStatus, paymentId, currency, basketId, conversationId, paidPrice, price, token; CF initialize: conversationId, token; refund: paymentId, price, currency, conversationId). Prices without trailing zeros. | https://docs.iyzico.com/en/advanced/response-signature-validation | 1 doc, 1 derived |
| 3DS callbackURL `signature` | same algorithm, order conversationData, conversationId, mdStatus, paymentId, status | https://docs.iyzico.com/en/advanced/response-signature-validation | 2 derived |
| Webhook `X-IYZ-SIGNATURE-V3` | `hex(HMAC_SHA256(secretKey, secretKey + iyziEventType + paymentId + paymentConversationId + status))`; hosted payments (Checkout Form, PWI): `secretKey + iyziEventType + iyziPaymentId + token + paymentConversationId + status`. Must be enabled by iyzico for the merchant. | https://docs.iyzico.com/en/advanced/webhook | 2 derived |
| Error codes | `DeclineReason` mapping | https://docs.iyzico.com/en/add-ons/error-codes | – |

## PayTR

| Operation | Formula | Source | Vectors |
|---|---|---|---|
| iFrame token | `base64(HMAC_SHA256(merchant_id + user_ip + merchant_oid + email + payment_amount + user_basket + no_installment + max_installment + currency + test_mode + merchant_salt, merchant_key))`; `payment_amount` in kuruş, `user_basket` base64 JSON | https://dev.paytr.com/iframe-api/iframe-api-1-adim | 1 derived |
| Notification (callback) hash | `base64(HMAC_SHA256(merchant_oid + merchant_salt + status + total_amount, merchant_key))` | https://dev.paytr.com/iframe-api/iframe-api-2-adim | 2 derived |
| Direct API token | `base64(HMAC_SHA256(merchant_id + user_ip + merchant_oid + email + payment_amount + payment_type + installment_count + currency + test_mode + non_3d + merchant_salt, merchant_key))`; `payment_amount` decimal (`100.99`), `user_basket` plain JSON | https://dev.paytr.com/direkt-api/direkt-api-1-adim | 1 derived |
| Status query token | `base64(HMAC_SHA256(merchant_id + merchant_oid + merchant_salt, merchant_key))` | https://dev.paytr.com/durum-sorgu | 1 derived |
| Refund token | `base64(HMAC_SHA256(merchant_id + merchant_oid + return_amount + merchant_salt, merchant_key))`; `return_amount` decimal (`10.25`) | https://dev.paytr.com/iade-api | 1 derived |
| Installment rates token | `base64(HMAC_SHA256(merchant_id + request_id + merchant_salt, merchant_key))`; rates under `oranlar` | https://dev.paytr.com/direkt-api/taksit-sorgulama | 1 derived |
| Card Storage list token | `base64(HMAC_SHA256(utoken + merchant_salt, merchant_key))` | https://dev.paytr.com/direkt-api/kart-saklama-api/kayitli-kart-listesi | 1 derived |
| Card Storage delete token | `base64(HMAC_SHA256(ctoken + utoken + merchant_salt, merchant_key))` | https://dev.paytr.com/direkt-api/kart-saklama-api/kayitli-kart-silme | 1 derived |
| BIN query token | `base64(HMAC_SHA256(bin_number + merchant_id + merchant_salt, merchant_key))` | https://dev.paytr.com/direkt-api/bin-sorgulama-servisi | 1 derived |

## Sipay (experimental)

| Operation | Formula | Source | Vectors |
|---|---|---|---|
| Hash v2 (callback `hash_key`) | `hex(HMAC_SHA256(app_secret, payment_status|total|invoice_id|order_id|currency_code))` | https://apidocs.sipay.com.tr/hash-validation-2106880m0 | 1 doc |

Other Sipay request hashes are not verified against documentation or a
sandbox.

## Param (experimental)

The Param documentation (dev.param.com.tr) was not reachable (HTTP 403), so
no Param formula is verified. 3DS completion fails closed with
`provider_unverified`.
