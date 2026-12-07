# TR Payment Hub

[![Pub Version](https://img.shields.io/pub/v/tr_payment_hub)](https://pub.dev/packages/tr_payment_hub)
[![CI](https://github.com/abdullahtas0/tr_payment_hub/actions/workflows/ci.yml/badge.svg)](https://github.com/abdullahtas0/tr_payment_hub/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

**[English](README.md)**

**iyzico veya PayTR ile Dart backend'den ve Flutter uygulamasından ödeme
alın; kart bilgisi hiçbir zaman sizin kodunuza değmesin.**

## Neden

| Sorun | Çözüm |
|---|---|
| Bir ödeme sağlayıcısını bağlamak günler sürüyor: hash formülleri, 3DS yönlendirmeleri, callback'ler, test hesapları. | `trph init` çalışan bir sunucu ve uygulama üretir; `trph mock` iyzico ve PayTR'yi yerelde taklit eder. Hedef: sağlayıcı hesabı olmadan 15 dakikada ilk test ödemesi. |
| Entegrasyonun güvenli olup olmadığını para kaybolana kadar bilemiyorsunuz. | Callback'ler doğrulanır (PayTR hash, iyzico imzalı retrieve), tutar siparişle karşılaştırılır ve her durum değişikliği tam bir kez olur. `trph verify` backend'inize sahte, değiştirilmiş, tekrarlanan ve sırası bozuk callback'ler gönderir. `trph doctor` yapılandırmayı denetler. |
| Sağlayıcı değiştirmek entegrasyonu yeniden yazmak demek. | Tüm sağlayıcılar için tek protokol (`/v1/sessions`) ve tek Flutter çağrısı (`TrCheckout.present`). Hata kodları sağlayıcıdan bağımsızdır (`insufficient_funds`, `threeds_failed`, ...). |

## Üç komutla ilk ödeme

```sh
dart pub global activate tr_payment_hub
trph init --provider iyzico --dir my_shop
trph mock --paytr-callback-url http://localhost:8080/pay/v1/providers/paytr/callback
```

Sunucuyu ve Flutter uygulamasını emülatöre karşı başlatan iki komut
`my_shop/README.md` içinde. Taklit 3DS sayfasında bir test kartıyla
ödeyin. Adım adım anlatım: [doc/quickstart.md](doc/quickstart.md)
(İngilizce).

## Nasıl çalışır

```
Flutter uygulaması ── TrCheckout.present ──► sunucunuz (TrPaymentServer)
     │                                          │  session oluşturur,
     │ sağlayıcının ödeme sayfası               │  tutar sizin siparişinizden
     ▼                                          ▼
 iyzico Checkout Form / PayTR iFrame ──► callback, sunucuda doğrulanır
                                                │
                         imzalı webhook ◄───────┘  sipariş burada "ödendi" olur
```

* Kart numarası yalnızca sağlayıcının sayfasına girilir; uygulamanız ve
  sunucunuz onu hiç görmez ([PCI notları](doc/pci.md)).
* Sağlayıcı anahtarları sunucuda kalır; uygulama yalnızca session id'yi
  bilir.
* Tutar her zaman sunucudaki siparişten gelir, uygulamadan değil.

### Sunucu (saf Dart, shelf)

```dart
import 'package:shelf/shelf_io.dart' as io;
import 'package:tr_payment_hub/server.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

final iyzico = IyzicoProvider();
await iyzico.initialize(IyzicoConfig(
  merchantId: 'shop',
  apiKey: env['TRPH_IYZICO_API_KEY']!,
  secretKey: env['TRPH_IYZICO_SECRET_KEY']!,
  isSandbox: true,
));

final payments = TrPaymentServer(
  providers: {ProviderType.iyzico: iyzico},
  orderLookup: (id) => orders.find(id), // ServerOrder(orderId, amount) döner
  publicBaseUrl: Uri.parse('https://api.shop.com/pay/'),
  webhooks: HttpWebhookSender(
    url: Uri.parse('https://api.shop.com/webhooks/trph'),
    secret: env['TRPH_WEBHOOK_SECRET']!,
  ),
);
await io.serve(trphHandler(payments), 'localhost', 8080);
```

Session'ı kendi uç noktanız oluşturur
(`payments.createSession(CreateSessionRequest(...))`); webhook alıcınız
siparişi ödendi yapmadan önce `WebhookSignature.verify` ile imzayı
doğrular. Eksiksiz bir mağaza backend'i: [`example/server`](example/server).

### Flutter uygulaması

```dart
import 'package:tr_payment_hub_flutter/tr_payment_hub_flutter.dart';

final outcome = await TrCheckout.present(
  context,
  client: TrCheckoutClient(baseUrl: Uri.parse('https://api.shop.com/pay/')),
  sessionId: sessionId, // sunucunuzdan
  returnUrl: Uri.parse('https://api.shop.com/return'),
);
switch (outcome) {
  case CheckoutSucceeded():
    // Makbuzu gösterin; sipariş webhook ile ödendi olur.
  case CheckoutFailed(:final reason):
    // Müşteri tekrar denesin.
  case CheckoutCanceledByUser():
  case CheckoutPending():
    // Sonucu daha sonra TrCheckout.resumePending ile okuyun.
}
```

## Sağlayıcılar

**Birinci sınıf: iyzico ve PayTR.** Emülatöre karşı test edilir,
sağlayıcıların resmi dokümanlarına göre doğrulanır
([kaynaklar](docs/provider-sources.md)) ve her sürümde bakımı yapılır.

**Experimental: Param ve Sipay** (`package:tr_payment_hub/experimental.dart`).
İmza formülleri resmi dokümanlarla doğrulanamadığı için bunlara dayanan
akışlar güvenli tarafta kalarak reddeder. Canlıda kullanmayın.

<!-- capability-matrix:start -->
| Capability | iyzico | PayTR | Param | Sipay |
|---|---|---|---|---|
| `hostedCheckout` | yes | yes | – | – |
| `threeDs` | yes | yes | – | experimental |
| `nonThreeDs` | yes | activation | experimental | experimental |
| `installments` | yes | yes | experimental | experimental |
| `binLookup` | – | yes | – | – |
| `savedCards` | yes | activation | – | experimental |
| `refund` | yes | yes | experimental | experimental |
| `partialRefund` | yes | yes | experimental | experimental |
| `cancel` | yes | – | – | – |
| `statusQuery` | yes | yes | experimental | experimental |
| `webhookSignature` | activation | yes | – | experimental |
<!-- capability-matrix:end -->

`activation`: sağlayıcı bu özelliği üye işyeri hesabınız için talep
üzerine açar. Aynı bilgi çalışma anında `provider.capabilities` ile
okunur.

## Hangi paket

| Paket | Nerede çalışır | Ne için |
|---|---|---|
| [`tr_payment_hub`](https://pub.dev/packages/tr_payment_hub) | Dart sunucu, CLI | `TrPaymentServer`, sağlayıcılar, `trph` araçları, protokol tipleri |
| [`tr_payment_hub_flutter`](https://pub.dev/packages/tr_payment_hub_flutter) | Flutter uygulaması | `TrCheckout`, ödeme sayfası, sonuç ekranları |

Backend'iniz Dart değil mi? [Protokolü](doc/protocol.md) konuşması
yeterli (`POST /v1/sessions`, `GET /v1/sessions/{id}`, sağlayıcı
callback'leri). `TrCheckout` bunu yapan her sunucuyla çalışır,
`trph verify` de onu test eder.

## Araçlar

| Komut | Ne yapar |
|---|---|
| `trph init` | Mağaza sunucusu ve Flutter uygulaması üretir |
| `trph mock` | 3DS test sayfalı, hata senaryolu yerel iyzico / PayTR emülatörü |
| `trph verify` | Backend'inize karşı sözleşme ve güvenlik testleri |
| `trph doctor` | Anahtarları, sandbox modunu, URL'leri, secret'ları ve açığı bilinen sürümleri denetler |

Ayrıntılar: [doc/cli.md](doc/cli.md).

## Güvenlik

* Geçerli imzası olmayan ya da tutarı farklı callback'ler reddedilir;
  session'lar durumunu tam bir kez değiştirir.
* Ödeme çağrıları otomatik tekrar denenmez; zaman aşımı `unknown` olarak
  bildirilir ve durum sorgusuyla çözülür, asla red olarak değil.
* Loglar ve hata mesajları maskelenir.
* 3.2.0 ve öncesi sürümler
  [GHSA-3mjv-wmmq-j534](https://github.com/abdullahtas0/tr_payment_hub/security/advisories/GHSA-3mjv-wmmq-j534)
  açığından etkilenir; 3.2.1 veya 4.x'e yükseltin. `trph doctor` bunları
  işaretler.

Güvenlik açıklarını
[GitHub security advisories](https://github.com/abdullahtas0/tr_payment_hub/security/advisories/new)
üzerinden gizli olarak bildirin.

## Dokümantasyon

* [Hızlı başlangıç](doc/quickstart.md)
* [Turkey payments 101](doc/turkey-payments-101.md): yabancı geliştiriciler
  için taksit, BIN, Troy, 3DS, kimlik numarası, üye işyeri hesabı
* [PCI DSS kapsamı](doc/pci.md)
* [Doğrulama pasaportu](doc/verification.md): her sağlayıcı işleminin nasıl test edildiği
* [Protokol v1](doc/protocol.md) ve [OpenAPI](protocol/openapi.yaml)
* [CLI](doc/cli.md)
* [3.x'ten geçiş](MIGRATION.md) ve [değişiklik günlüğü](CHANGELOG.md)
* Kodlama asistanları için [llms.txt](llms.txt)

> **Dikkat:** pub.dev'deki `si_pay_flutter` bir Sipay SDK'sı değildir.
> İlgisiz bir yayıncının yüklediği, yerel Android eklentisi içeren bir
> "dependency confusion" canary paketidir (sürüm 99.9.0). Projenize
> eklemeyin.

## Katkı

Issue ve pull request'ler memnuniyetle karşılanır. Değişiklik göndermeden
önce `dart format`, `dart analyze` ve `dart test` çalıştırın. Sağlayıcı
formülleri sağlayıcının resmi dokümanına atıf yapmalıdır.

## Lisans

MIT. Bkz. [LICENSE](LICENSE).
