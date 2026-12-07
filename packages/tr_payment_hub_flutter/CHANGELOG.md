# Changelog

## 4.0.0-dev.1

- Initial split from `tr_payment_hub`: the payment WebView widgets now live
  in this package. The core package is pure Dart.
- `TrCheckout.present`: hosted-first checkout against a protocol v1
  backend (`TrCheckoutClient`). The hosted page opens in a WebView (or the
  device browser); the return URL must match scheme, host, port and path
  exactly and navigation is never blocked. The result is read from
  `GET /v1/sessions/{id}` with backoff for up to 30 seconds
  (`CheckoutSucceeded`, `CheckoutFailed`, `CheckoutCanceledByUser`,
  `CheckoutPending`).
- `TrCheckout.resumePending` reads the result of a checkout interrupted by
  an app restart (`CheckoutResumeStore`, stored with `shared_preferences`).
- `PaymentWebView` matches the callback URL exactly instead of by prefix
  (`https://shop.com.evil/...` no longer matches `https://shop.com`).
- `TrCheckoutTheme` (colors, corner radius, title) and `TrCheckoutStrings`
  (Turkish and English, chosen by locale, overridable) for the hosted page
  and the `TrCheckoutLoadingView`, `TrCheckoutErrorView` and
  `TrCheckoutVerifyingView` screens. The screens announce themselves to
  screen readers (live regions, a header on the error screen) and their
  buttons meet the 48 dp tap target guideline. A main-frame load error
  shows the error screen with retry.
- The example app is a small shop that pays with `TrCheckout` against
  `example/server` of `tr_payment_hub`; it holds no provider credentials.
