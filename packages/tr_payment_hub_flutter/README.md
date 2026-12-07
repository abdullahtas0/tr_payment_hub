# tr_payment_hub_flutter

Flutter checkout for [`tr_payment_hub`](https://pub.dev/packages/tr_payment_hub):
iyzico Checkout Form and PayTR iFrame payments without card data or
provider keys in your app.

```yaml
dependencies:
  tr_payment_hub_flutter: ^4.0.0
```

Your server runs `TrPaymentServer` (or anything that speaks the
[checkout protocol](https://github.com/abdullahtas0/tr_payment_hub/blob/master/doc/protocol.md))
and returns a session id. The app opens the provider's page and reads the
result:

```dart
import 'package:tr_payment_hub_flutter/tr_payment_hub_flutter.dart';

final outcome = await TrCheckout.present(
  context,
  client: TrCheckoutClient(baseUrl: Uri.parse('https://api.shop.com/pay/')),
  sessionId: sessionId,
  returnUrl: Uri.parse('https://api.shop.com/return'),
);
switch (outcome) {
  case CheckoutSucceeded():
    // Paid. Your server learns it from the signed webhook.
  case CheckoutFailed(:final reason):
    // reason: insufficient_funds, threeds_failed, ...
  case CheckoutCanceledByUser():
    // The customer closed the page.
  case CheckoutPending():
    // No result yet; try TrCheckout.resumePending later.
}
```

* **Return URL:** matched by scheme, host, port and path exactly. Navigation
  inside the provider's page is never blocked.
* **Result:** read from `GET /v1/sessions/{id}` with backoff for up to
  30 seconds, never from URL parameters.
* **App restarts:** the pending session is remembered (with
  `shared_preferences` by default), and `TrCheckout.resumePending`
  returns the outcome of a checkout that was interrupted.
* **Presentation:** in-app WebView (default) or the device browser
  (`presentation: TrCheckoutPresentation.externalBrowser`).
* **Look and language:** `TrCheckoutTheme` and `TrCheckoutStrings`
  (Turkish and English, by locale). The loading, error and verifying
  screens work with screen readers and meet the 48 dp tap target guideline.

The [example app](example) is a small shop. Generate your own server and
app with `trph init` ([quickstart](https://github.com/abdullahtas0/tr_payment_hub/blob/master/doc/quickstart.md)).

`PaymentWebView`, the 3.x widget, is still available for existing
integrations.
