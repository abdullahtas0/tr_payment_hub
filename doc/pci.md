# PCI DSS scope

Taking card payments puts you under PCI DSS. How much of it applies
depends on where card numbers travel. `tr_payment_hub` supports three
integration styles; prefer them in this order.

This page is guidance, not a compliance assessment. Your acquirer or a
Qualified Security Assessor decides which Self-Assessment Questionnaire
(SAQ) applies to you. The SAQ documents are in the
[PCI SSC document library](https://www.pcisecuritystandards.org/document_library/).

## 1. Hosted page (recommended)

`TrCheckout` + `TrPaymentServer`: iyzico Checkout Form, PayTR iFrame.

* The customer types the card number into the provider's page. Your app
  and your server never receive it; they only see a session id, the
  amount and the result.
* For a website that redirects to (or frames) a provider-hosted page, the
  typical questionnaire is **SAQ A**, the shortest one.
* In a mobile app the page opens in a WebView or the device browser. PCI
  SSC guidance for mobile apps is less clear-cut than for websites; ask
  your acquirer which SAQ they expect.

A hosted page **reduces** your PCI scope; it does not remove it. You
still have to keep the server that creates sessions and receives
callbacks secure, and protect the page that sends customers to the
provider.

## 2. Proxy (deprecated, removed in 5.0)

3.x `ProxyPaymentProvider`: the app collects the card and sends it to your
backend, which calls the provider.

* Card numbers pass through your app and your server. Expect **SAQ D**,
  with the full set of requirements for every system on that path.
* Kept in 4.x for existing users; migrate to the hosted page
  ([MIGRATION.md](../MIGRATION.md)).

## 3. Direct API

`provider.createPayment(PaymentRequest(card: ...))` on your server, for
example PayTR Direct API (`@experimental`).

* Your server receives, processes and transmits card numbers: **SAQ D**.
* Only for teams that already operate a PCI DSS compliant environment.

## Whatever you choose

* Never log card numbers, CVVs or full provider responses. The package
  masks its own logs and exception messages (`debugBody` is sanitized);
  keep `TRPH_LOG_MASKING` on.
* Keep provider keys on the server only. `trph init` generates an app
  without any keys.
* Verify every callback (the server does this for you) and check that the
  paid amount matches your order.
