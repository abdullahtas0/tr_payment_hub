# Migration Guide

[Türkçe](#türkçe) | [English](#english)

---

## English

### v3.x to v4.0.0 Migration

Upgrade to 3.2.1 first if you have not: it fixes
[GHSA-3mjv-wmmq-j534](https://github.com/abdullahtas0/tr_payment_hub/security/advisories/GHSA-3mjv-wmmq-j534).
`trph doctor` flags affected versions.

#### 1. Package split

The core package is pure Dart and runs on your server. Flutter widgets
moved to `tr_payment_hub_flutter`.

```yaml
# server
dependencies:
  tr_payment_hub: ^4.0.0
# Flutter app
dependencies:
  tr_payment_hub_flutter: ^4.0.0
```

```dart
// 3.x
import 'package:tr_payment_hub/tr_payment_hub.dart'; // PaymentWebView
// 4.0
import 'package:tr_payment_hub_flutter/tr_payment_hub_flutter.dart';
```

Dart 3.10 or newer is required (Flutter package: Flutter 3.47).

#### 2. Money

Amounts are `Money` in integer minor units (kuruş) instead of `double`.

| 3.x | 4.0 |
|---|---|
| `PaymentRequest(amount: 150.5, paidPrice: 150.5, ...)` | `PaymentRequest(total: Money.parse('150.50', Currency.tryLira), ...)` (`paidTotal` optional) |
| `BasketItem(price: 18.0, ...)` | `BasketItem(unitPrice: Money.minor(1800, Currency.tryLira), ...)` |
| `RefundRequest(amount: 10.0, ...)` | `RefundRequest(total: Money.minor(1000, Currency.tryLira), ...)` |

The old `double` getters (`amount`, `paidPrice`, `price`, `totalPrice`)
still work and are deprecated; they will be removed in 5.0. Provider
formats are handled for you (PayTR kuruş or decimal, iyzico without
trailing zeros).

#### 3. Exceptions

`PaymentException` is a sealed class. Catch the subtypes you can act on:

```dart
try {
  await provider.createPayment(request);
} on PaymentDeclinedException catch (e) {
  // e.reason: DeclineReason.insufficientFunds, threeDsFailed, ...
} on PaymentNetworkException catch (e) {
  // The outcome is unknown (e.paymentStatus == PaymentStatus.unknown).
  // Do not retry the payment; query its status.
} on PaymentSecurityException {
  // A signature or hash did not verify.
} on ValidationException catch (e) {
  // e.errors lists invalid fields.
}
```

* Network failures and timeouts are thrown, not returned as failed
  results. A timed-out payment is never reported as a decline.
* Payment, 3DS, refund and cancel calls are no longer retried.
* `PaymentException(...)` is no longer `const`; exception messages do not
  contain raw HTTP bodies (use `debugBody`, which is sanitized).
* `PaymentStatus` gained `created`, `requiresAction`, `processing`,
  `succeeded`, `unknown`, `partiallyRefunded` and `canceled`. `pending`
  and `success` are deprecated aliases of `processing` and `succeeded`.
* `PaymentMessages` has Turkish and English texts for every error code.

#### 4. Param and Sipay are experimental

```dart
// 3.x
import 'package:tr_payment_hub/tr_payment_hub.dart'; // ParamProvider
// 4.0
import 'package:tr_payment_hub/experimental.dart';
```

Their callback verification could not be checked against official
documentation, so the affected flows fail closed (as in 3.2.1). Do not use
them in production. iyzico and PayTR are the supported providers.

#### 5. Proxy mode to TrCheckout

`ProxyPaymentProvider`, `ProxyConfig` and `TrPaymentHub.createProxy` are
deprecated and will be removed in 5.0. In proxy mode the app collected the
card and your backend received it (PCI DSS SAQ D). The hosted checkout
keeps card data on the provider's page:

```dart
// 3.x, Flutter app
final provider = TrPaymentHub.createProxy(baseUrl: backendUrl, provider: ProviderType.iyzico);
final result = await provider.createPayment(requestWithCard);

// 4.0, Flutter app: your backend creates the session for an order
final sessionId = await myBackend.checkout(orderId);
final outcome = await TrCheckout.present(
  context,
  client: TrCheckoutClient(baseUrl: Uri.parse('https://api.shop.com/pay/')),
  sessionId: sessionId,
  returnUrl: Uri.parse('https://api.shop.com/return'),
);
```

On the server, `TrPaymentServer` + `trphHandler` replace your proxy
endpoints; see `example/server` or run `trph init`. If you keep proxy mode
for now: `ProxyConfig` rejects plain `http://` base URLs (except local
hosts) unless `allowInsecure: true`, and POST calls are not retried but
send an `Idempotency-Key` header your backend should honour.

#### 6. iyzico buyer identity

The fake `11111111111` identity number and `34000` zip code are gone.
iyzico requires a buyer identity; a missing one throws
`ValidationException`.

```dart
BuyerInfo(
  // ...
  identity: BuyerIdentity.tckn('10000000146'), // or BuyerIdentity.passport('U1234567')
)
```

Load it on the server from your customer records. Also: iyzico
`transactionId` is the `paymentId`, refunds use the amount-based v2
endpoint and every response signature is verified.

#### 7. WebView behaviour

* `PaymentWebView` matches the callback URL exactly (scheme, host, port
  and path). A prefix such as `https://shop.com` no longer matches
  `https://shop.com.evil/...`; make sure your configured URL is the exact
  URL the provider redirects to.
* `TrCheckout` never decides the result from the URL. It reads
  `GET /v1/sessions/{id}` from your backend; a payment whose result is not
  known yet comes back as `CheckoutPending`.

#### 8. PayTR

* The callback `total_amount` is read as kuruş (3.x reported 100 times the
  amount).
* Direct API (`createPayment`) is `@experimental`; prefer the iFrame
  (hosted checkout).
* `getInstallments` and `getPaymentStatus` throw on errors instead of
  returning defaults.

#### 9. Backend examples

The Node.js (Express) and Python (FastAPI) proxy backends in
`backend-examples/` were removed. The 3.x proxy examples remain at the
[`release-v3.2.1`](https://github.com/abdullahtas0/tr_payment_hub/tree/release-v3.2.1/backend-examples)
tag; a sidecar and Node/PHP clients are coming in 4.1. The reference
backend for 4.0 is `example/server` (shelf + `TrPaymentServer`), also
generated by `trph init`.

### v2.x to v3.0.0 Migration

**Good news: No breaking changes!** All existing v2.x code continues to work without modification.

v3.0.0 introduces **Proxy Mode** for Flutter + Custom Backend architecture. This is an additive feature - existing Direct Mode usage remains unchanged.

#### What's New in v3.0.0

##### 1. Proxy Mode (Optional)

If you want to use Proxy Mode (recommended for Flutter apps):

```dart
// OLD: Direct Mode (still works)
import 'package:tr_payment_hub/tr_payment_hub.dart';

final provider = TrPaymentHub.create(ProviderType.iyzico);
await provider.initialize(IyzicoConfig(
  apiKey: 'xxx',      // Credentials in Flutter app
  secretKey: 'xxx',
  merchantId: 'xxx',
));

// NEW: Proxy Mode (v3.0+)
import 'package:tr_payment_hub/tr_payment_hub_client.dart';

final provider = TrPaymentHub.createProxy(
  baseUrl: 'https://api.yourbackend.com/payment',
  provider: ProviderType.iyzico,
  authToken: 'user_jwt_token',  // Optional
);
await provider.initializeWithProvider(ProviderType.iyzico);
```

**Benefits of Proxy Mode:**
- API credentials stay on your secure backend
- Backend can be any language (Node.js, Python, Go, PHP, etc.)
- Unified Flutter code regardless of provider

##### 2. Client-Side Validation (Optional)

New validators for card and request validation:

```dart
import 'package:tr_payment_hub/tr_payment_hub_client.dart';

// Card validation
final cardResult = CardValidator.validate(
  cardNumber: '5528790000000008',
  expireMonth: '12',
  expireYear: '2030',
  cvv: '123',
  holderName: 'Ahmet Yilmaz',
);

if (!cardResult.isValid) {
  print(cardResult.errors); // {'cardNumber': 'Invalid card number'}
}
print('Card brand: ${cardResult.cardBrand.displayName}'); // Mastercard

// Request validation
final reqResult = RequestValidator.validate(paymentRequest);
if (!reqResult.isValid) {
  print(reqResult.errors);
}
```

##### 3. New Export File

For client-only usage (no provider credentials needed):

```dart
// Full SDK (Direct Mode)
import 'package:tr_payment_hub/tr_payment_hub.dart';

// Client-only SDK (Proxy Mode)
import 'package:tr_payment_hub/tr_payment_hub_client.dart';
```

##### 4. JSON Serialization

All models now have `toJson()` and `fromJson()`:

```dart
// NEW in v3.0
final json = paymentRequest.toJson();
final request = PaymentRequest.fromJson(json);

final json = paymentResult.toJson();
final result = PaymentResult.fromJson(json);
```

#### Migration Steps

1. **Update pubspec.yaml:**
   ```yaml
   dependencies:
     tr_payment_hub: ^3.0.0
   ```

2. **Run `dart pub get`**

3. **No code changes required!** All existing code works as-is.

4. **Optional:** Adopt Proxy Mode for better security in Flutter apps.

---

### v1.x to v2.0.0 Migration

This guide explains the changes required when upgrading `tr_payment_hub` from v1.x to v2.0.0.

### Breaking Changes

#### 1. Validation is Now Mandatory

All model classes now have a `validate()` method that throws `ValidationException` for invalid input.

```dart
// v1.x - No validation
final request = PaymentRequest(amount: -100, ...); // Was allowed

// v2.0.0 - Strict validation
final request = PaymentRequest(amount: -100, ...);
request.validate(); // Throws ValidationException!
```

**Solution:** Call `validate()` before payment operations or use try-catch:

```dart
try {
  request.validate();
  final result = await provider.createPayment(request);
} on ValidationException catch (e) {
  print('Validation error: ${e.allErrors}');
} on PaymentException catch (e) {
  print('Payment error: ${e.message}');
}
```

#### 2. New Config Parameters

All config classes now have `connectionTimeout` and `enableRetry` parameters (optional with defaults).

```dart
// v1.x
final config = IyzicoConfig(
  merchantId: '...',
  apiKey: '...',
  secretKey: '...',
);

// v2.0.0 - New parameters (optional, with defaults)
final config = IyzicoConfig(
  merchantId: '...',
  apiKey: '...',
  secretKey: '...',
  connectionTimeout: Duration(seconds: 30), // Default
  enableRetry: true, // Default
);
```

#### 3. CardInfo.toJson() is Now @internal

The `toJson()` method is marked as `@internal` since it contains sensitive data. Use `toSafeJson()` for logging.

```dart
// v1.x - toJson() was unsafe
print(card.toJson()); // Exposed CVV and full card number!

// v2.0.0 - Use toSafeJson() for logging
print(card.toSafeJson()); // CVV: '***', cardNumber: masked
```

#### 4. New Exception Types

`ValidationException` and `CircuitBreakerOpenException` are now available.

```dart
// v2.0.0 - New exception handling
try {
  request.validate();
  await provider.createPayment(request);
} on ValidationException catch (e) {
  // Input validation error
  print('Invalid data: ${e.allErrors}');
} on CircuitBreakerOpenException catch (e) {
  // Service temporarily unavailable
  print('Retry in ${e.remainingTime.inSeconds} seconds');
} on PaymentException catch (e) {
  // Payment error
  print('Payment error: ${e.message}');
}
```

### New Features

#### 1. Input Validation

Comprehensive validation on all model classes:

```dart
// CardInfo validation
card.validate(); // Luhn check, expiry date, CVC format

// BuyerInfo validation
buyer.validate(); // Email, phone (Turkish format), TC Kimlik

// PaymentRequest validation
request.validate(); // Amount > 0, basket total, 3DS callback

// RefundRequest validation
refund.validate(); // Amount > 0, transaction ID
```

#### 2. RetryHandler - Exponential Backoff

Automatic retry for transient errors:

```dart
final handler = RetryHandler(
  config: RetryConfig.conservative, // Safe for payment operations
);

final result = await handler.execute(
  () => makeHttpRequest(),
  onRetry: (attempt, error, delay) {
    print('Retry $attempt: $error');
  },
);
```

#### 3. CircuitBreaker Pattern

Prevent cascading failures:

```dart
final breaker = CircuitBreaker(
  name: 'payment-service',
  config: CircuitBreakerConfig(
    failureThreshold: 5,
    timeout: Duration(seconds: 30),
  ),
);

try {
  await breaker.execute(() => makePayment());
} on CircuitBreakerOpenException catch (e) {
  print('Service temporarily unavailable');
}
```

#### 4. PaymentLogger - Secure Logging

Automatic sensitive data masking:

```dart
PaymentLogger.initialize(
  logCallback: (entry) => print(entry),
  minLevel: LogLevel.info,
);

PaymentLogger.info('Payment started', data: {
  'orderId': '123',
  'cardNumber': '5528790000000008', // Automatically masked
});
```

#### 5. CardInfo.isExpired

Check card expiration:

```dart
if (card.isExpired) {
  print('Card has expired');
}
```

### Migration Steps

1. **Update pubspec.yaml:**
   ```yaml
   dependencies:
     tr_payment_hub: ^2.0.0
   ```

2. **Run `dart pub get`**

3. **Import ValidationException:**
   ```dart
   import 'package:tr_payment_hub/tr_payment_hub.dart';
   // ValidationException is now included
   ```

4. **Update exception handling:**
   ```dart
   try {
     request.validate();
     await provider.createPayment(request);
   } on ValidationException catch (e) {
     // Handle validation error
   } on PaymentException catch (e) {
     // Handle payment error
   }
   ```

5. **Update logging code:**
   ```dart
   // Old
   print(card.toJson());

   // New
   print(card.toSafeJson());
   ```

6. **Test in sandbox environment**

7. **Deploy to production**

### Backward Compatibility

- Existing `PaymentException` handling is preserved
- Config class existing parameters unchanged
- Provider APIs unchanged (`createPayment`, `refund`, etc.)

---

## Türkçe

### v3.x'ten v4.0.0'a Geçiş

Henüz yapmadıysanız önce 3.2.1'e yükseltin:
[GHSA-3mjv-wmmq-j534](https://github.com/abdullahtas0/tr_payment_hub/security/advisories/GHSA-3mjv-wmmq-j534)
açığını kapatır. `trph doctor` etkilenen sürümleri işaretler. Kod
örnekleri İngilizce bölümle aynıdır.

#### 1. Paket bölünmesi

Çekirdek paket saf Dart'tır ve sunucunuzda çalışır. Flutter widget'ları
`tr_payment_hub_flutter` paketine taşındı: `PaymentWebView` için
`package:tr_payment_hub_flutter/tr_payment_hub_flutter.dart` import edin.
En az Dart 3.10 (Flutter paketi için Flutter 3.47) gerekir.

#### 2. Money

Tutarlar `double` yerine tamsayı alt birimli (kuruş) `Money` tipindedir:
`PaymentRequest.total`/`paidTotal`, `BasketItem.unitPrice`,
`RefundRequest.total`. Örnek: `Money.parse('150.50', Currency.tryLira)`
ya da `Money.minor(15050, Currency.tryLira)`. Eski `double` getter'lar
(`amount`, `paidPrice`, `price`, `totalPrice`) deprecated olarak duruyor,
5.0'da kalkacak. Sağlayıcı biçimleri (PayTR kuruş/ondalık, iyzico sondaki
sıfırlar olmadan) paket tarafından üretilir.

#### 3. Exception tipleri

`PaymentException` artık sealed: `PaymentDeclinedException` (`reason`:
`DeclineReason`), `PaymentNetworkException`, `PaymentSecurityException`,
`PaymentProviderException`, `ValidationException`.

* Ağ hataları ve zaman aşımları başarısız sonuç olarak dönmez, exception
  olarak fırlatılır. Zaman aşımına uğrayan ödeme `unknown`'dur, asla red
  sayılmaz; ödemeyi tekrar göndermeyin, durumunu sorgulayın.
* Ödeme, 3DS, iade ve iptal çağrıları otomatik tekrar denenmez.
* `PaymentStatus` yeni durumlar aldı; `pending` ve `success`, `processing`
  ve `succeeded` için deprecated takma adlardır.

#### 4. Param ve Sipay experimental

`ParamProvider` ve `SipayProvider` artık
`package:tr_payment_hub/experimental.dart` altında. Callback doğrulamaları
resmi dokümanla doğrulanamadığı için ilgili akışlar 3.2.1'deki gibi
güvenli tarafta kalarak reddeder. Canlıda kullanmayın.

#### 5. Proxy modundan TrCheckout'a

`ProxyPaymentProvider`, `ProxyConfig` ve `TrPaymentHub.createProxy`
deprecated; 5.0'da kalkacak. Proxy modunda kart bilgisi uygulamanızdan
backend'inize geçiyordu (PCI DSS SAQ D). Hosted checkout'ta kart bilgisi
yalnızca sağlayıcının sayfasına girilir: backend'iniz sipariş için
session oluşturur, uygulama `TrCheckout.present` ile sayfayı açar ve
sonucu backend'den okur. Sunucu tarafında proxy uç noktalarınızın yerini
`TrPaymentServer` + `trphHandler` alır (`example/server` ya da
`trph init`). Proxy'de kalacaksanız: `ProxyConfig` yerel host'lar dışında
düz `http://` adresi `allowInsecure: true` olmadan kabul etmez; POST
çağrıları tekrar denenmez ve `Idempotency-Key` başlığı gönderir.

#### 6. iyzico kimlik alanı

Sahte `11111111111` kimlik numarası ve `34000` posta kodu kaldırıldı.
iyzico alıcı kimliği ister; yoksa `ValidationException` fırlatılır.
`BuyerInfo(identity: BuyerIdentity.tckn(...))` ya da
`BuyerIdentity.passport(...)` kullanın ve değeri sunucuda müşteri
kayıtlarınızdan alın. Ayrıca iyzico `transactionId` artık `paymentId`,
iadeler tutar bazlı v2 uç noktasını kullanıyor ve her yanıt imzası
doğrulanıyor.

#### 7. WebView davranışı

* `PaymentWebView` callback URL'ini birebir eşler (scheme, host, port,
  path). `https://shop.com` gibi bir önek artık `https://shop.com.evil/...`
  ile eşleşmez; yapılandırdığınız URL, sağlayıcının yönlendirdiği URL ile
  tam aynı olmalı.
* `TrCheckout` sonucu URL'den belirlemez; backend'inizdeki
  `GET /v1/sessions/{id}`'den okur. Sonucu henüz belli olmayan ödeme
  `CheckoutPending` döner.

#### 8. PayTR

* Callback'teki `total_amount` kuruş olarak okunur (3.x tutarın 100
  katını bildiriyordu).
* Direct API (`createPayment`) `@experimental`; iFrame'i (hosted checkout)
  tercih edin.
* `getInstallments` ve `getPaymentStatus` hata durumunda varsayılan değer
  döndürmek yerine exception fırlatır.

#### 9. Backend örnekleri

3.x proxy örnekleri [`release-v3.2.1`](https://github.com/abdullahtas0/tr_payment_hub/tree/release-v3.2.1/backend-examples)
tag'inde duruyor; 4.1'de sidecar ve Node/PHP istemcileri geliyor.
`backend-examples/` (Node.js Express ve Python FastAPI) 4.0'da kaldırıldı.
4.0'ın referans backend'i `example/server` (shelf + `TrPaymentServer`);
`trph init` aynı kodu üretir.

### v2.x'ten v3.0.0'a Geçiş

**İyi haber: Breaking change yok!** Mevcut v2.x kodunuz hiçbir değişiklik yapmadan çalışmaya devam eder.

v3.0.0, Flutter + Custom Backend mimarisi için **Proxy Mode** özelliğini tanıtır. Bu ek bir özelliktir - mevcut Direct Mode kullanımı aynı şekilde çalışmaya devam eder.

#### v3.0.0'daki Yenilikler

##### 1. Proxy Mode (Opsiyonel)

Proxy Mode kullanmak istiyorsanız (Flutter uygulamaları için önerilir):

```dart
// ESKİ: Direct Mode (hala çalışır)
import 'package:tr_payment_hub/tr_payment_hub.dart';

final provider = TrPaymentHub.create(ProviderType.iyzico);
await provider.initialize(IyzicoConfig(
  apiKey: 'xxx',      // Credentials Flutter app'te
  secretKey: 'xxx',
  merchantId: 'xxx',
));

// YENİ: Proxy Mode (v3.0+)
import 'package:tr_payment_hub/tr_payment_hub_client.dart';

final provider = TrPaymentHub.createProxy(
  baseUrl: 'https://api.yourbackend.com/payment',
  provider: ProviderType.iyzico,
  authToken: 'user_jwt_token',  // Opsiyonel
);
await provider.initializeWithProvider(ProviderType.iyzico);
```

**Proxy Mode'un Avantajları:**
- API credential'ları güvenli backend'inizde kalır
- Backend herhangi bir dilde olabilir (Node.js, Python, Go, PHP, vb.)
- Provider'dan bağımsız birleşik Flutter kodu

##### 2. Client-Side Validation (Opsiyonel)

Kart ve istek doğrulaması için yeni validator'lar:

```dart
import 'package:tr_payment_hub/tr_payment_hub_client.dart';

// Kart doğrulama
final cardResult = CardValidator.validate(
  cardNumber: '5528790000000008',
  expireMonth: '12',
  expireYear: '2030',
  cvv: '123',
  holderName: 'Ahmet Yilmaz',
);

if (!cardResult.isValid) {
  print(cardResult.errors); // {'cardNumber': 'Geçersiz kart numarası'}
}
print('Kart markası: ${cardResult.cardBrand.displayName}'); // Mastercard

// İstek doğrulama
final reqResult = RequestValidator.validate(paymentRequest);
if (!reqResult.isValid) {
  print(reqResult.errors);
}
```

##### 3. Yeni Export Dosyası

Client-only kullanım için (provider credential'ları gerekmez):

```dart
// Tam SDK (Direct Mode)
import 'package:tr_payment_hub/tr_payment_hub.dart';

// Client-only SDK (Proxy Mode)
import 'package:tr_payment_hub/tr_payment_hub_client.dart';
```

##### 4. JSON Serileştirme

Tüm modellerde artık `toJson()` ve `fromJson()` var:

```dart
// v3.0'da YENİ
final json = paymentRequest.toJson();
final request = PaymentRequest.fromJson(json);

final json = paymentResult.toJson();
final result = PaymentResult.fromJson(json);
```

#### Geçiş Adımları

1. **pubspec.yaml güncelle:**
   ```yaml
   dependencies:
     tr_payment_hub: ^3.0.0
   ```

2. **`dart pub get` çalıştır**

3. **Kod değişikliği gerekli değil!** Mevcut kod olduğu gibi çalışır.

4. **Opsiyonel:** Flutter uygulamalarında daha iyi güvenlik için Proxy Mode'u benimseyin.

---

### v1.x'ten v2.0.0'a Geçiş

Bu rehber, `tr_payment_hub` paketini v1.x'ten v2.0.0'a yükseltirken yapılması gereken değişiklikleri açıklar.

### Breaking Changes

#### 1. Validation Artık Zorunlu

Tüm model sınıflarında `validate()` metodu eklendi ve geçersiz input'larda `ValidationException` fırlatılır.

```dart
// v1.x - Validation yok
final request = PaymentRequest(amount: -100, ...); // İzin veriliyordu

// v2.0.0 - Strict validation
final request = PaymentRequest(amount: -100, ...);
request.validate(); // ValidationException fırlatır!
```

**Çözüm:** Ödeme işlemlerinden önce `validate()` çağırın veya try-catch bloğu kullanın:

```dart
try {
  request.validate();
  final result = await provider.createPayment(request);
} on ValidationException catch (e) {
  print('Validation hatası: ${e.allErrors}');
} on PaymentException catch (e) {
  print('Ödeme hatası: ${e.message}');
}
```

#### 2. Config Sınıflarına Yeni Parametreler Eklendi

Tüm config sınıflarına `connectionTimeout` ve `enableRetry` parametreleri eklendi.

```dart
// v1.x
final config = IyzicoConfig(
  merchantId: '...',
  apiKey: '...',
  secretKey: '...',
);

// v2.0.0 - Yeni parametreler (opsiyonel, varsayılan değerler var)
final config = IyzicoConfig(
  merchantId: '...',
  apiKey: '...',
  secretKey: '...',
  connectionTimeout: Duration(seconds: 30), // Varsayılan
  enableRetry: true, // Varsayılan
);
```

#### 3. CardInfo.toJson() Artık @internal

`toJson()` metodu hassas veri içerdiği için `@internal` olarak işaretlendi. Loglama için `toSafeJson()` kullanın.

```dart
// v1.x - toJson() güvenli değildi
print(card.toJson()); // CVV dahil tüm veriler!

// v2.0.0 - Loglama için toSafeJson() kullanın
print(card.toSafeJson()); // CVV: '***', cardNumber: masked
```

#### 4. Yeni Exception Tipleri

`ValidationException` ve `CircuitBreakerOpenException` eklendi.

```dart
// v2.0.0 - Yeni exception handling
try {
  request.validate();
  await provider.createPayment(request);
} on ValidationException catch (e) {
  // Input validation hatası
  print('Geçersiz veri: ${e.allErrors}');
} on CircuitBreakerOpenException catch (e) {
  // Servis geçici olarak kullanılamıyor
  print('${e.remainingTime.inSeconds} saniye sonra tekrar deneyin');
} on PaymentException catch (e) {
  // Ödeme hatası
  print('Ödeme hatası: ${e.message}');
}
```

### Yeni Özellikler

#### 1. Input Validation

Tüm model sınıflarında kapsamlı validation:

```dart
// CardInfo validation
card.validate(); // Luhn check, expiry date, CVC format

// BuyerInfo validation
buyer.validate(); // Email, phone (Türk format), TC Kimlik

// PaymentRequest validation
request.validate(); // Amount > 0, basket total, 3DS callback

// RefundRequest validation
refund.validate(); // Amount > 0, transaction ID
```

#### 2. RetryHandler - Exponential Backoff

Transient hatalar için otomatik retry:

```dart
final handler = RetryHandler(
  config: RetryConfig.conservative, // Ödeme işlemleri için
);

final result = await handler.execute(
  () => makeHttpRequest(),
  onRetry: (attempt, error, delay) {
    print('Retry $attempt: $error');
  },
);
```

#### 3. CircuitBreaker Pattern

Cascading failure'ları önlemek için circuit breaker:

```dart
final breaker = CircuitBreaker(
  name: 'payment-service',
  config: CircuitBreakerConfig(
    failureThreshold: 5,
    timeout: Duration(seconds: 30),
  ),
);

try {
  await breaker.execute(() => makePayment());
} on CircuitBreakerOpenException catch (e) {
  print('Servis geçici olarak kullanılamıyor');
}
```

#### 4. PaymentLogger - Güvenli Loglama

Otomatik hassas veri maskeleme:

```dart
PaymentLogger.initialize(
  logCallback: (entry) => print(entry),
  minLevel: LogLevel.info,
);

PaymentLogger.info('Payment started', data: {
  'orderId': '123',
  'cardNumber': '5528790000000008', // Otomatik maskelenir
});
```

#### 5. CardInfo.isExpired

Kart son kullanma tarihi kontrolü:

```dart
if (card.isExpired) {
  print('Kart süresi dolmuş');
}
```

### Migration Adımları

1. **pubspec.yaml güncelle:**
   ```yaml
   dependencies:
     tr_payment_hub: ^2.0.0
   ```

2. **`dart pub get` çalıştır**

3. **ValidationException import et:**
   ```dart
   import 'package:tr_payment_hub/tr_payment_hub.dart';
   // ValidationException artık dahil
   ```

4. **Exception handling güncelle:**
   ```dart
   try {
     request.validate();
     await provider.createPayment(request);
   } on ValidationException catch (e) {
     // Handle validation error
   } on PaymentException catch (e) {
     // Handle payment error
   }
   ```

5. **Loglama kodunu güncelle:**
   ```dart
   // Eski
   print(card.toJson());

   // Yeni
   print(card.toSafeJson());
   ```

6. **Test ortamında test et**

7. **Production'a deploy et**

### Geriye Uyumluluk

- Mevcut `PaymentException` handling korundu
- Config sınıflarının mevcut parametreleri aynı
- Provider API'leri değişmedi (`createPayment`, `refund`, vb.)

---

## Help / Yardım

For questions / Sorularınız için:
- GitHub Issues: https://github.com/abdullah017/tr_payment_hub/issues
