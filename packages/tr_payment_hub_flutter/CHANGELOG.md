# Changelog

## 4.0.0

First release. Requires Flutter 3.47 and `tr_payment_hub` 4.0.

### Breaking
- The payment WebView widgets (`PaymentWebView` and its result types)
  moved here from `tr_payment_hub`, whose core is now pure Dart. Import
  `package:tr_payment_hub_flutter/tr_payment_hub_flutter.dart`.

### Security
- `PaymentWebView` matches the callback URL exactly instead of by prefix
  (`https://shop.com.evil/...` no longer matches `https://shop.com`).
- `TrCheckout` accepts the return URL only when scheme, host, port and path
  match exactly, and reads the result from the backend, never from the
  URL. `TrCheckoutClient` refuses plain `http://` except for local hosts.

### Added
- `TrCheckout.present`: hosted-first checkout against a protocol v1
  backend (`TrCheckoutClient`). The hosted page opens in a WebView (or the
  device browser); navigation inside it is never blocked. The result is
  read from `GET /v1/sessions/{id}` with backoff for up to 30 seconds
  (`CheckoutSucceeded`, `CheckoutFailed`, `CheckoutCanceledByUser`,
  `CheckoutPending`).
- `TrCheckout.resumePending` reads the result of a checkout interrupted by
  an app restart (`CheckoutResumeStore`, stored with `shared_preferences`).
- `TrCheckoutTheme` (colors, corner radius, title) and `TrCheckoutStrings`
  (Turkish and English, chosen by locale, overridable) for the hosted page
  and the `TrCheckoutLoadingView`, `TrCheckoutErrorView` and
  `TrCheckoutVerifyingView` screens. The screens announce themselves to
  screen readers (live regions, a header on the error screen) and their
  buttons meet the 48 dp tap target guideline. A main-frame load error
  shows the error screen with retry.
- Example app: a small shop that pays with `TrCheckout` against
  `example/server` of `tr_payment_hub`; it holds no provider credentials.
