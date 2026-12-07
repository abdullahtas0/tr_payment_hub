# Checkout protocol v1

The HTTP contract between an app (`TrCheckout`), a merchant backend and
the payment provider. `TrPaymentServer` + `trphHandler` implement it in
Dart; a backend in another language can implement it too and test itself
with `trph verify`. The machine-readable version is
[protocol/openapi.yaml](../protocol/openapi.yaml).

## Endpoints

All paths are relative to the backend's payment base URL
(`TrPaymentServer.publicBaseUrl`, for example `https://api.shop.com/pay/`).

| Method and path | Who calls it | Purpose |
|---|---|---|
| `POST /v1/sessions` | your backend or app | Create a checkout session, idempotent by `idempotencyKey` |
| `GET /v1/sessions/{id}` | app | Read the session and its status |
| `POST /v1/sessions/{id}/refunds` | staff | Full or partial refund, idempotent by `idempotencyKey` |
| `POST /v1/providers/{provider}/callback` | provider | PayTR notification, iyzico Checkout Form callback |
| `GET /v1/capabilities` | anyone | What the configured providers support |

`trphHandler(server, authorize: ..., authorizeRefund: ...)` lets you guard
the endpoints. Refunds must be staff-only. A common setup, used by
`example/server`, keeps session creation behind your own endpoint
(`POST /orders/{id}/checkout`) that knows the signed-in customer, and
lets the app only read sessions.

## Sessions

```json
{
  "id": "cs6f0c...",
  "orderId": "ORDER-1000",
  "status": "requiresAction",
  "amount": {"minor": 18000, "currency": "TRY"},
  "provider": "iyzico",
  "nextAction": {"type": "redirect", "url": "https://..."},
  "createdAt": "2026-12-07T10:00:00Z"
}
```

* The amount always comes from the merchant's order (`OrderLookup`). An
  `amount` in the create request is only compared with it; a mismatch is
  rejected.
* `nextAction.url` is the provider's hosted page. The app opens it and
  waits for the `returnUrl`.
* Money is an integer in minor units (kuruş) plus a currency.
* `failureCode` is provider-neutral: `insufficient_funds`,
  `threeds_failed`, `expired_card`, `declined`, ... (`unknown_error` when the
  provider's code is not mapped).

### Status

```
created ─► requiresAction ─► processing ─► succeeded ─► partiallyRefunded ─► refunded
   │              │               │            │
   └──────────────┴───────────────┴─► failed   └─► refunded / canceled
                                  ├─► canceled
                                  └─► unknown ─► (resolved by a status query)
```

`failed`, `refunded` and `canceled` are final. `unknown` means the
outcome is not known yet (for example a timeout); it is resolved by
querying the provider and never reported as `failed`. A session changes
state at most once per event: duplicate and stale callbacks do not move
it again, and each change sends exactly one webhook.

## Provider callbacks

The provider's request is verified before anything changes:

* **PayTR:** the notification hash, then the amount against the session.
  The response is the plain text `OK`.
* **iyzico:** the callback carries only a token. The server retrieves the
  Checkout Form result, verifies the response signature and compares the
  paid amount.

Unsigned, wrongly signed, amount-tampered and foreign-merchant callbacks
are rejected with `400` and leave the session unchanged.

## Merchant webhooks

Each state change sends one `POST` to your webhook URL:

```
Trph-Signature: t=<unix seconds>,v1=<hex HMAC_SHA256(secret, "<t>.<body>")>
```

```json
{"id": "evt_...", "type": "session.succeeded", "data": {<session>}, "createdAt": "..."}
```

Types: `session.succeeded`, `session.failed`, `session.refunded`,
`session.unknown`. Reject a webhook when the signature does not match or
`t` is more than 5 minutes away from now (`WebhookSignature.verify` does
both). Mark the order paid here, not in the app.

## Errors

```json
{"error": {"code": "amount_mismatch", "message": "Amount differs from the server-side order"}}
```

`400` invalid request or signature, `404` unknown session or order
(`order_not_found`), `409` conflict: `amount_mismatch` (the amount differs
from the order), `idempotency_conflict` (the key was used for another
order), `invalid_state` (for example a refund of an unpaid session).
