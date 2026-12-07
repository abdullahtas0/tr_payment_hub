# Turkey payments 101

What a developer from outside Turkey should know before taking payments
here. Rules change; confirm the details with your provider and your
bank.

## Installments (taksit)

Turkish customers routinely split a credit card purchase into monthly
installments: "3 taksit", "6 taksit". Shops show the options and the
monthly amount before the customer pays.

* Installments work with credit cards, not debit or prepaid cards.
* What is offered depends on the card's issuer and card family (below)
  and on your merchant agreement. Who pays the interest (you or the
  customer) is a commercial choice.
* Regulation caps the number of installments in some product categories,
  and some categories get none.
* `getInstallments` returns the options for a card's BIN and amount. With
  the hosted page the provider shows them for you.

## BIN and card families

The first 6 to 8 digits of a card number (BIN) identify the issuing bank
and the card type. Turkish banks group their credit cards into families
with shared campaigns and installment deals, for example Bonus, World,
Maximum, Axess, CardFinans, Paraf, Advantage and Bankkart. A campaign
such as "+3 extra installments with Bonus" depends on the family.

## Troy

Troy is Turkey's domestic card scheme, run by the Interbank Card Center
(BKM). Turkish providers accept it like Visa and Mastercard. Do not assume
Troy cards work with providers or acquirers outside Turkey.

## 3D Secure in practice

Most online card payments in Turkey go through 3D Secure: the bank
confirms the payment with an SMS code or in its mobile app. Payments
without 3DS are usually allowed only after the provider enables them for
your account (`activation` in the capability matrix). Plan for the 3DS
step: it redirects the customer, it can fail on its own (`threeds_failed`)
and the customer can abandon it. The hosted page handles it for you.

## Identity numbers (TCKN, passport)

Some providers ask for the buyer's identity:

* Turkish citizens have an 11-digit T.C. Kimlik No (TCKN) with a
  checksum (`BuyerIdentity.tckn`).
* Foreign residents have a foreigner identity number in the same format.
* Foreign customers without one use their passport number
  (`BuyerIdentity.passport`).

iyzico requires a buyer identity; this package no longer sends a made-up
number when it is missing. Collect it on your server from your customer
records, not from the payment screen of the app.

## Invoices are out of scope

Turkish e-invoicing (e-Fatura, e-Arşiv) is a separate obligation handled
through an authorised integrator. This package takes payments; it does not
issue invoices.

## Opening a merchant account as a foreign company

iyzico and PayTR onboard businesses established in Turkey, with a Turkish
tax number and a Turkish bank account. A company without a Turkish entity
usually cannot open a live merchant account directly; the common routes
are a Turkish subsidiary or a partner that is already a merchant. Ask the
provider before you build.

You can still develop without an account: `trph mock` emulates both
providers locally, and iyzico offers a sandbox you can sign up for.

## Money

Amounts are Turkish lira (`TRY`) by default; providers also support some
foreign currencies. Use `Money.minor` (kuruş) to avoid floating point
errors: `Money.minor(18000, Currency.tryLira)` is 180.00 TL.
