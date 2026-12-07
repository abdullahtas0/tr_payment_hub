# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [4.0.0] - unreleased

The trust release: hosted checkout with a merchant server, provider
emulator and contract tests. Migration guide: MIGRATION.md.

### Breaking
- The core package is pure Dart. Flutter widgets moved to the new
  `tr_payment_hub_flutter` package.
- Minimum Dart SDK is 3.10.
- Amounts use the new `Money` type (integer minor units).
  `PaymentRequest.total`/`paidTotal`, `RefundRequest.total` and
  `BasketItem.unitPrice` replace the `double` fields; the old `double`
  getters remain as deprecated.
- `PaymentProvider` has a new required `capabilities` getter.
- `PaymentException` is a sealed hierarchy: `PaymentDeclinedException`
  (with `DeclineReason`), `PaymentNetworkException`,
  `PaymentSecurityException`, `PaymentProviderException` and
  `ValidationException`. `PaymentException(...)` is no longer `const`.
- Network failures and timeouts are thrown as `PaymentNetworkException`
  instead of being returned as failed results, so an unknown outcome is
  never reported as a decline.
- `PaymentStatus` is now a state machine: `created`, `requiresAction`,
  `processing`, `succeeded`, `failed`, `unknown`, `refunded`,
  `partiallyRefunded`, `canceled`. `pending`/`success` remain as deprecated
  aliases of `processing`/`succeeded`; invalid transitions throw
  `StateError` (`PaymentStatus.transitionTo`).
- `ResilientNetworkClient` no longer retries payment, 3DS, refund or cancel
  calls. Only GET requests and read-only queries (status, installments,
  saved cards) are retried. A timed-out payment surfaces as
  `PaymentNetworkException` with `paymentStatus == PaymentStatus.unknown`.
- PayTR: amounts and baskets follow the documented formats. Direct API
  sends `payment_amount` as a decimal (`100.99`) with a plain JSON basket
  (3.x sent kuruş and Base64); iFrame baskets use decimal unit prices; the
  callback `total_amount` is read as kuruş (3.x reported 100x the amount).
- PayTR `getInstallments` and `getPaymentStatus` throw on errors instead of
  returning invented defaults; the status query maps documented fields
  (`returns`, error `004` -> `unknown`) instead of an undocumented
  `payment_status`. Installment rates are read from `oranlar`.
- PayTR `createPayment` (Direct API, PCI DSS SAQ D) is `@experimental`;
  `merchant_oid` is derived from `orderId` (alphanumeric only).
- Param and Sipay moved to `package:tr_payment_hub/experimental.dart`
  (`ParamProvider`, `SipayProvider`, `ParamConfig`, `SipayConfig`). Their
  fail-closed behaviour from 3.2.1 is unchanged; amounts are taken from
  `Money`.
- iyzico requires a buyer identity: the fake `11111111111` identity number
  and `34000` zip code defaults are removed. Use
  `BuyerInfo.identity` (`BuyerIdentity.tckn` / `BuyerIdentity.passport`);
  a missing identity throws `ValidationException`.
- iyzico `PaymentResult.transactionId` is the `paymentId`; `refund` uses the
  amount-based `/v2/payment/refund`; prices are sent without trailing zeros
  and basket item prices are line totals; conversation ids are UUID v4;
  card deletion is an HTTP DELETE.
- `PaymentMockClient.iyzico` requires `secretKey` and signs its responses.

### Security
- `TrPaymentServer` accepts a provider callback only after verifying it
  (PayTR hash; iyzico signed Checkout Form retrieve) and comparing the
  paid amount with the session; each session changes state exactly once.
  All 3.2.1 fixes (mandatory PayTR hash, fail-closed Param and Sipay
  callbacks, masking) are kept.
- Raw HTTP bodies are no longer part of exception messages; a sanitized copy
  is available in `debugBody`.
- iyzico verifies the response `signature` of payment, 3DS, status,
  refund and Checkout Form calls and fails closed (`invalid_signature`).
- Proxy mode: `ProxyConfig` throws `ArgumentError` for a plain `http://`
  base URL unless `allowInsecure: true` (`localhost`, `127.0.0.1`, `::1`
  and `10.0.2.2` are exempt). Proxy POST calls are never retried and send
  an `Idempotency-Key` header (the request's `idempotencyKey` for create,
  3DS init and refund). `ProxyConfig` is no longer `const`.
- `tr_payment_hub_flutter`: return URLs are matched by scheme, host, port
  and path exactly; the result is read from the backend, never from the
  URL.

### Added
- `Money` with `PaymentUtils.formatPaytrKurus`, `formatPaytrDecimal` and
  `formatIyzico`.
- `DeclineReason` with ISO 8583 bank-code mapping, iyzico error-code and
  PayTR `failed_reason_code` mapping.
- `PaymentMessages` with Turkish and English texts for every error type.
- `PaymentProvider.capabilities` (`ProviderCapabilities`, `Capability`,
  `Support`) and a generated README capability matrix
  (`tool/gen_capability_matrix.dart`).
- Known-answer tests for every iyzico, PayTR and Sipay formula
  (`test/kat_test.dart`) with sources in `docs/provider-sources.md`.
- `IyzicoAuth.calculateWebhookSignatureV3`, `PayTRAuth.generateBinToken`,
  `PayTRAuth.calculateCallbackHash` and `SipayAuth.calculateCallbackHash`.
- Hosted checkout: `CheckoutRequest`, `HostedCheckoutSession` and
  `PaymentHostedCheckout`. PayTR implements it with the iFrame API.
- PayTR BIN lookup (`getBinInfo`) and Card Storage API list/delete
  (`getSavedCards`, `deleteSavedCard`; needs CAPI activation). Refunds
  send the idempotency key as `reference_no`.
- iyzico Checkout Form (`createHostedCheckout`, `retrieveHostedCheckout`),
  `cancelPayment` (`PaymentCancellation`) and
  `verifyWebhookSignature` for `X-IYZ-SIGNATURE-V3`.
- Checkout protocol v1: `protocol/openapi.yaml` and the Dart types
  `CheckoutSession`, `CreateSessionRequest`, `CreateRefundRequest`,
  `NextAction`, `WebhookEvent` and `WebhookSignature` (`Trph-Signature`,
  5 minute tolerance), also exported as `package:tr_payment_hub/protocol.dart`.
- `idempotencyKey` on `PaymentRequest` and `RefundRequest` (a UUID v4 is
  generated when omitted), `generateUuidV4()` and `RequestSafety`.
- `package:tr_payment_hub/server.dart`: `TrPaymentServer` (merchant
  backend of protocol v1) with `SessionStore`/`InMemorySessionStore`,
  `HttpWebhookSender` and the shelf handler `trphHandler`. Amounts come
  from the server-side `OrderLookup`; callbacks are verified (PayTR hash,
  signed iyzico retrieve), compared with the session amount and applied
  exactly once with one signed merchant webhook per state change;
  `unknown` sessions are resolved by querying the provider.
- `trph` command line tool (`dart run tr_payment_hub:trph`, or
  `dart pub global activate tr_payment_hub`) with the `init`, `mock`,
  `verify`, `doctor` and `version` commands. Exit codes: 0 success,
  1 a check failed, 64 usage error; colors honour `NO_COLOR`.
- `trph init [--provider iyzico|paytr] [--dir my_shop] [--force]`:
  creates a shop backend (`server/`, shelf + `TrPaymentServer`), a
  Flutter app (`app/`, `TrCheckout`), a server-only `.env.example` and a
  README. The code is generated from the tested reference examples. A
  non-empty directory is not touched without `--force`.
- `trph mock`: local iyzico / PayTR emulator (Checkout Form initialize /
  retrieve, payment detail, refund, cancel; PayTR iFrame token, status
  query, refund) with real request authentication and response signatures,
  a test 3DS page, `--scenario` (`success`, `3ds_fail`,
  `insufficient_funds`, `timeout`, `duplicate_callback`, `out_of_order`)
  and `trph mock cards`. `IyzicoConfig` and `PayTRConfig` take a
  `baseUrlOverride` to point the providers at it.
- `trph verify`: contract tests against a protocol v1 backend that uses
  the emulator. Sends valid, unsigned, wrongly signed, amount-tampered,
  foreign-merchant, duplicate and out-of-order callbacks (PayTR
  notifications; iyzico signed retrieve results) and checks each session
  with `GET /v1/sessions/{id}`; exit 1 when any scenario fails.
- `trph doctor [--online] [--ci]`: checks a `.env` / environment
  (`TRPH_*` variables) for live keys in sandbox mode and the reverse,
  plain `http://` callback URLs, an unreachable callback URL, disabled log
  masking, webhook secrets shorter than 32 bytes, mock mode
  (`TRPH_BASE_URL_OVERRIDE`) and `tr_payment_hub` versions with a known
  advisory (<= 3.2.0, GHSA-3mjv-wmmq-j534). `--ci` exits 1 on any error.
- `TrPaymentServer` stores provider-neutral failure codes
  (`insufficient_funds`, `threeds_failed`, ...) in `failureCode`.
- `package:tr_payment_hub/mock.dart` exposes the provider emulator
  (`MockProviderServer`) and `ContractVerifier` for use in tests.
- `example/server`: a reference shop backend (orders priced on the
  server, `TrPaymentServer`, signed webhook) with end-to-end tests against
  the emulator. `example/main.dart` runs a complete hosted payment
  against the emulator.

### Changed
- `NetworkClient.delete` takes an optional `body`.
- iyzico code 10057 maps to a restricted-card decline (it was reported as a
  3DS failure) and 10034/10043 to an invalid transaction, as documented at
  https://docs.iyzico.com/en/add-ons/error-codes.
- Documentation: new README (English) and README_TR,
  `doc/quickstart.md`, `doc/pci.md`, `doc/turkey-payments-101.md`,
  `doc/cli.md`, `doc/protocol.md` and `llms.txt`.
- Verification passport `doc/verification.md`: per provider operation, the known-answer test
  vectors, emulator coverage and the date of the last real sandbox run
  (generated by `tool/update_verification.dart`).

### Deprecated
- `ProxyPaymentProvider`, `ProxyConfig` and `TrPaymentHub.createProxy`
  (removed in 5.0). Use the hosted checkout: `TrPaymentServer` on the
  server and `TrCheckout` in the app; see MIGRATION.md.
- `PaymentStatus.pending` and `PaymentStatus.success` (aliases of
  `processing` and `succeeded`) and the `double` amount getters of
  `PaymentRequest`, `RefundRequest` and `BasketItem`.

### Removed
- `backend-examples/` (Node.js Express and Python FastAPI proxy
  backends). They remain at the `release-v3.2.1` tag; see MIGRATION.md.

## [3.2.1] - 2026-12-07

Security release. All 3.x users should upgrade. No public API was removed.

### Security
- **PayTR:** the callback hash is now mandatory. A callback without a
  `hash` field (or with an empty one) is rejected with
  `PaymentException(code: 'invalid_hash')`. The hash is computed with the
  documented formula (`merchant_oid + merchant_salt + status + total_amount`);
  previously the salt was appended twice, so valid callbacks could not be
  verified and the check was effectively optional.
- **PayTR:** `test_mode` and `debug_on` now follow `PayTRConfig.isSandbox`.
  Live iFrame requests no longer send `test_mode=1`.
- **Sipay:** `hash_key` is mandatory and verified with Sipay's Hash v2
  formula. The outcome is taken from a server-side status query, never from
  the callback's `status` field.
- **Param:** the unsigned `Sonuc` field of a 3DS callback is no longer
  trusted. Because the callback signature formula could not be verified
  against the official documentation, `complete3DSPayment` now throws
  `PaymentException(code: 'provider_unverified')`.
- **iyzico:** the 3DS callback `signature` and `mdStatus` are verified
  before the 3DS auth call. Missing or invalid signatures are rejected.
- **Logging:** XML element values (`<KK_CVC>`, `<CLIENT_PASSWORD>`, `<GUID>`,
  ...), card numbers written with spaces or dashes, and keys such as
  `merchant_salt`, `paytr_token`, `app_secret`, `cc_no` and `hash_key` are
  now masked. Maps nested beyond the depth limit are replaced with
  `[TRUNCATED]` instead of being logged unmasked.

### Fixed
- PayTR Direct API: an accepted request now returns a pending result
  (`isSuccess: false`, `errorCode: 'pending'`) instead of success; the
  payment is final only after the signed callback.
- PayTR: non-JSON responses (for example an HTML error page with HTTP 200) or
  responses without a `status` field throw
  `PaymentException(code: 'invalid_response')` instead of being treated as
  success.
- PayTR refunds send `return_amount` as a decimal string (`"1.50"`), as the
  refund API requires.
- PayTR and Sipay `getPaymentStatus` no longer turn errors into
  `PaymentStatus.failed`; the error is thrown.
- `ResilientNetworkClient` awaits wrapped operations, so circuit-breaker
  events are emitted after the request completes.

### Changed
- Param and Sipay are marked **experimental** in the README.
- Package links now point to `github.com/abdullahtas0/tr_payment_hub`.
- `xml` dependency widened to `>=6.5.0 <8.0.0`.

## [3.2.0] - 2026-01-17

### Added

#### Example App - Complete Rewrite
- **Multi-Screen Architecture** - Feature-based folder structure
  - `HomeScreen` - Dashboard with provider status and quick actions
  - `PaymentScreen` - Full payment form with 3DS support
  - `InstallmentsScreen` - BIN-based installment query
  - `SavedCardsScreen` - List, charge, and delete saved cards
  - `RefundScreen` - Full and partial refund processing
  - `TransactionStatusScreen` - Payment status lookup
  - `LogsScreen` - Real-time HTTP request/response viewer
  - `SettingsScreen` - Provider selection and app configuration
- **State Management** - Provider pattern with `AppState`
- **Two Connection Modes**
  - **Direct Mode** - API keys stored in app (development)
  - **Proxy Mode** - API keys on backend server (production)
- **Material Design 3** - Modern theming with light/dark mode support
- **Persistent Storage** - SharedPreferences for settings and history

#### Backend Example (Node.js)
- **Express.js Server** - Complete proxy backend implementation
  - All payment endpoints (create, 3DS, refund, status)
  - Saved cards endpoints (list, charge, delete)
  - Installment queries
- **Multi-Provider Support** - iyzico, PayTR, Sipay, Param
- **Environment Configuration** - `.env.example` template
- **Security** - API keys never exposed to Flutter app

#### Request Logging
- **RequestLogger** - HTTP request/response logging infrastructure
  - `RequestLogEntry` - Log entry model with timing info
  - `RequestLoggerConfig` - Configurable log levels
  - Automatic sensitive data masking via LogSanitizer
  - Callback support for custom log handling

#### Metrics Collection
- **PaymentMetrics** - Operation metrics tracking
  - `PaymentMetricEvent` - Metric event model
  - `MetricsCollector` - Abstract interface
  - `InMemoryMetricsCollector` - Default implementation
  - Provider-level and operation-level metrics
  - Success/failure counters and timing stats

#### Provider Improvements
- **Provider Mixins** - Reusable functionality
  - `InitializedProviderMixin` - Initialization state management
  - `LoggingProviderMixin` - Integrated logging support
  - `MetricsProviderMixin` - Metrics collection support
- **ResilientNetworkClient** - Fault-tolerant HTTP client
  - Built-in RetryHandler integration
  - CircuitBreaker integration
  - Automatic fallback and recovery

#### Security Enhancements
- **SecurityUtils** - Security utility functions
  - `constantTimeEquals()` - Timing-safe string comparison
  - `secureHash()` - Secure hash generation
  - `maskSensitiveData()` - Data masking utilities
- **JsonUtils** - Safe JSON parsing
  - `safeParse()` - Null-safe JSON parsing
  - `safeGetString()`, `safeGetInt()`, etc.

#### Testing
- **Widget Tests** - PaymentWebView widget tests
  - `payment_webview_test.dart` - Core widget tests
  - `payment_webview_theme_test.dart` - Theme tests
  - `payment_webview_result_test.dart` - Result model tests
- **Unit Tests** - New test files
  - `request_logger_test.dart` - Logger tests
  - `payment_metrics_test.dart` - Metrics tests
  - `resilient_network_client_test.dart` - Network client tests

#### CI/CD
- **GitHub Actions Workflows**
  - `ci.yml` - Continuous integration (lint, analyze, test)
  - `test.yml` - Extended test matrix (SDK versions)

### Changed
- **All Providers** - Updated to support optional `metricsCollector` parameter
- **HttpNetworkClient** - Now supports optional `requestLogger` parameter
- **Example pubspec.yaml** - Added provider and shared_preferences dependencies
- **LogSanitizer** - Enhanced patterns for better data masking

### Documentation
- **example/README.md** - Comprehensive usage guide
  - Direct Mode vs Proxy Mode explanation
  - Backend setup instructions
  - Test cards and troubleshooting
- **example/backend/README.md** - Backend API documentation

### Example App Features Summary
| Feature | Description |
|---------|-------------|
| Provider Selection | Mock, iyzico, PayTR, Sipay, Param |
| Connection Mode | Direct API or Proxy (Backend) |
| Payment Form | Card validation, 3DS toggle |
| 3D Secure | Built-in PaymentWebView |
| Installments | BIN-based query with selection |
| Saved Cards | List, charge, delete (iyzico/Sipay) |
| Refunds | Full or partial amount |
| Status Check | Transaction status lookup |
| Request Logs | HTTP request/response viewer |
| Settings | Theme, sandbox mode, logging |

## [3.1.0] - 2026-01-09

### Added
- **PaymentWebView Widget** - Built-in 3D Secure WebView for Flutter apps
  - `PaymentWebView` - Main widget supporting both HTML content (iyzico) and redirect URLs (PayTR)
  - `PaymentWebView.show()` - Full-screen modal display with cancel confirmation
  - `PaymentWebView.showBottomSheet()` - Bottom sheet display option
  - `PaymentWebViewTheme` - Customizable theme configuration (colors, loading text, app bar, etc.)
  - `PaymentWebViewResult` - Result model with status (success, cancelled, timeout, error)
  - Automatic callback URL detection and parameter extraction
  - Configurable timeout (default: 5 minutes)
  - Loading overlay and error states with retry support
  - Turkish localization for UI text

- **NetworkClient Interface** - HTTP client abstraction for custom implementations
  - `NetworkClient` abstract class - Allows using http, Dio, or custom HTTP clients
  - `NetworkResponse` - Unified response wrapper (statusCode, body, headers, isSuccess)
  - `NetworkException` - Network-specific exception type
  - `HttpNetworkClient` - Default implementation using http package
  - All providers now accept optional `NetworkClient` parameter
  - Backward compatible with existing `http.Client` parameter

- **Backend Validation** - Joi validation added to Node.js example
  - Comprehensive validation schemas for all endpoints
  - Card validation (Luhn algorithm, expiry, CVV format)
  - Buyer validation (email, phone, IP address)
  - Basket item validation
  - Custom error messages in Turkish
  - Validation middleware factory function

### Changed
- **All providers migrated to NetworkClient interface**
  - `IyzicoProvider` - Now uses NetworkClient internally
  - `PayTRProvider` - Now uses NetworkClient internally
  - `ParamProvider` - Now uses NetworkClient internally
  - `SipayProvider` - Now uses NetworkClient internally
  - `ProxyPaymentProvider` - Now uses NetworkClient internally
- **pubspec.yaml updated**
  - Added Flutter SDK dependency (required for widgets)
  - Added `webview_flutter: ^4.4.0` dependency
  - Version bumped to 3.1.0
- **Exports updated**
  - `tr_payment_hub.dart` now exports widgets and NetworkClient
  - `tr_payment_hub_client.dart` now exports widgets and NetworkClient

### Custom HTTP Client Usage

```dart
// Using Dio (implement your own DioNetworkClient)
class DioNetworkClient implements NetworkClient {
  final Dio _dio;
  DioNetworkClient({Dio? dio}) : _dio = dio ?? Dio();

  @override
  Future<NetworkResponse> post(String url, {...}) async {
    final response = await _dio.post(url, data: body);
    return NetworkResponse(
      statusCode: response.statusCode ?? 500,
      body: response.data.toString(),
      headers: response.headers.map.map((k, v) => MapEntry(k, v.join(','))),
    );
  }
  // ... implement other methods
}

// Use with any provider
final provider = IyzicoProvider(networkClient: DioNetworkClient());
await provider.initialize(config);
```

### No Breaking Changes
- All existing v3.0.0 code continues to work unchanged
- `http.Client` parameter still supported for backward compatibility
- Providers create default `HttpNetworkClient` if no custom client provided

## [3.0.0] - 2026-01-08

### Added
- **Proxy Mode** - New architecture for Flutter + Custom Backend integration
  - `ProxyPaymentProvider` - HTTP client that forwards requests to your backend
  - `ProxyConfig` - Configuration class for proxy settings (baseUrl, authToken, headers, timeout, retries)
  - `TrPaymentHub.createProxy()` - Factory method for creating proxy providers
  - API credentials stay secure on your backend (Node.js, Python, Go, PHP, etc.)
  - Built-in retry logic with exponential backoff
  - Configurable timeout and max retries

- **Client-Side Validation** - Validate payment data before sending to backend
  - `CardValidator` - Independent card validation utilities
    - `isValidCardNumber()` - Luhn algorithm validation
    - `isValidExpiry()` - Expiry date validation
    - `isValidCVV()` - CVV format validation (3 or 4 digits for Amex)
    - `isValidHolderName()` - Cardholder name validation
    - `detectCardBrand()` - Detect Visa, Mastercard, Amex, Troy
    - `formatCardNumber()` - Add spaces for display
    - `maskCardNumber()` - Show BIN + last 4 digits
    - `extractBin()` - Extract BIN from card number
    - `validate()` - Full validation returning `CardValidationResult`
  - `RequestValidator` - Payment request validation
    - `validate()` - Full request validation returning `RequestValidationResult`
    - `validateBuyer()` - Buyer info validation (email, phone, IP)
  - `CardBrand` enum - visa, mastercard, amex, troy, unknown
  - `CardValidationResult` - Validation result with errors and card brand
  - `RequestValidationResult` - Validation result with field-specific errors

- **Client-Only Export** - `tr_payment_hub_client.dart`
  - Exports only client-safe components (no provider credentials)
  - Includes: models, enums, validators, proxy provider, testing utilities
  - Ideal for Flutter apps that use Proxy Mode

- **JSON Serialization** - Added toJson/fromJson to remaining models
  - `PaymentRequest.toJson()` / `PaymentRequest.fromJson()`
  - `PaymentResult.toJson()` / `PaymentResult.fromJson()`
  - `RefundResult.toJson()` / `RefundResult.fromJson()`
  - `ThreeDSInitResult.toJson()` / `ThreeDSInitResult.fromJson()`
  - `PaymentException.toJson()` / `PaymentException.fromJson()`

- **Backend Examples** - Reference implementations
  - Node.js Express example (`backend-examples/nodejs-express/`)
  - Python FastAPI example (`backend-examples/python-fastapi/`)

### Changed
- Version bumped to 3.0.0 (major version for new feature set)
- README updated with Usage Modes section (Proxy vs Direct)
- Main export file now includes client module exports

### Documentation
- Added comprehensive Proxy Mode documentation in README
- Added Client-Side Validation examples
- Created MIGRATION.md for v2.x → v3.0 upgrade guide
- Backend API contract documentation

### No Breaking Changes
- All existing v2.x code continues to work unchanged
- Proxy Mode is additive - Direct Mode remains fully supported
- Existing tests pass without modification

## [2.0.1] - 2026-01-08

### Added
- **PaymentUtils** - Shared utility class eliminating code duplication across providers
  - `currencyToIso()` - ISO 4217 currency mapping
  - `currencyToProviderCode()` - Provider-specific currency codes (TL vs TRY)
  - `amountToCents()` / `amountToCentsString()` - Amount formatting
  - `parseAmount()` - Safe amount parsing with comma/dot handling
  - `generateSecureHex()` - Cryptographically secure random hex generation
  - `generateOrderId()` / `generateConversationId()` - Unique ID generation
  - `generateDefaultInstallmentOptions()` / `generateDefaultInstallmentInfo()` - Fallback installment data
  - `isValidBin()` / `extractBin()` - BIN number validation utilities
- **PaymentConfigProductionValidation** extension - Production environment safety checks
  - `validateForProduction()` - Returns list of potential issues
  - `assertProduction()` - Throws if sandbox mode in production
- **PaymentException.sanitizedProviderMessage** - Filtered error messages (removes SQL, paths, stack traces)
- **BuyerInfo IPv6 support** - Now validates both IPv4 and IPv6 addresses

### Changed
- **Network timeout reduced** - 30s → 15s (security hardening against resource exhaustion)
- **All providers now use PaymentUtils** - Reduced ~120 lines of duplicate code
  - `PayTRProvider` - Uses PaymentUtils for ID generation, amount formatting, currency mapping
  - `SipayProvider` - Uses PaymentUtils for currency mapping, installment defaults
  - `ParamProvider` - Uses PaymentUtils for ID generation, amount formatting, installment defaults
- **LogSanitizer card pattern improved** - Now correctly masks 13-19 digit card numbers (was 14-20)

### Security
- **CardInfo.toJson() @Deprecated warning** - Warns developers about PAN/CVV exposure risk
- **Param SHA1 security documentation** - Added warning about SHA1 being cryptographically weak (Param API requirement)
- **Provider message sanitization** - Filters potentially sensitive data from error messages

### Documentation
- Added comprehensive dartdoc to PaymentUtils class
- Updated provider classes with PaymentUtils usage examples

## [2.0.0] - 2026-01-08

### Breaking Changes
- **Validation is now mandatory** - All model classes (`CardInfo`, `BuyerInfo`, `PaymentRequest`, `RefundRequest`) now have `validate()` methods that throw `ValidationException` for invalid input
- **CardInfo.toJson() is now @internal** - Use `toSafeJson()` for logging which masks sensitive data (CVV, card number)
- **Config classes updated** - New optional parameters: `connectionTimeout` and `enableRetry`
- **New exception types** - `ValidationException` and `CircuitBreakerOpenException` added

### Added
- **ValidationException** - Comprehensive input validation with detailed error messages
  - `errors` list for multiple validation errors
  - `field` property to identify the invalid field
  - `allErrors` getter for combined error message
- **RetryHandler** - Exponential backoff retry mechanism
  - `RetryConfig.noRetry` - Single attempt only
  - `RetryConfig.conservative` - Safe retry for payment operations
  - `RetryConfig.aggressive` - Fast retry for read operations
  - Jitter support to prevent thundering herd
  - Custom retry predicates
- **CircuitBreaker** - Fault tolerance pattern implementation
  - Three states: `closed`, `open`, `halfOpen`
  - Automatic state transitions
  - `CircuitBreakerManager` for managing multiple breakers
  - `CircuitBreakerOpenException` with remaining time info
- **PaymentLogger** - Secure logging with automatic sanitization
  - Multiple log levels (debug, info, warning, error)
  - Automatic sensitive data masking
  - Payment-specific logging methods
- **CardInfo.isExpired** - Check if card has expired
- **CardInfo.toSafeJson()** - Safe JSON representation with masked CVV and card number
- **BuyerInfo validation** - Turkish phone format, TC Kimlik validation, email regex
- **PaymentRequest validation** - Amount, installment range, basket total verification, 3DS callback URL check
- **RefundRequest validation** - Transaction ID and amount validation
- **Secure random generation** - All providers now use `Random.secure()` for order IDs

### Changed
- All provider files (`IyzicoProvider`, `PayTRProvider`, `ParamProvider`, `SipayProvider`) now use secure random for ID generation
- Config classes now include `connectionTimeout` (default: 30s) and `enableRetry` (default: true)
- **LogSanitizer enhanced** - Now masks additional sensitive data patterns:
  - `api_key`, `apiKey` values
  - `secret_key`, `secretKey` values
  - `token` values
  - `password` values
  - CVV/CVC in various formats (lowercase, uppercase, JSON strings)

### Security
- Replaced weak `Random()` with `Random.secure()` in all providers
- CVV is now never exposed in logs or JSON output
- Card numbers are automatically masked in logging
- API keys, secrets, tokens, and passwords are automatically masked in logs

### Documentation
- Added `MIGRATION.md` for upgrading from v1.x to v2.0.0
- Updated README with security best practices

## [1.0.4] - 2026-01-01

### Added
- **Param POS Provider** - Full SOAP/XML integration
  - Non-3DS and 3D Secure payment support
  - Installment query by BIN number
  - Refund operations
  - Payment status query
- **Sipay Provider** - Full REST/JSON integration
  - Bearer token authentication
  - Non-3DS and 3D Secure payment support
  - Saved card (tokenization) support
  - Installment query
  - Refund operations
- **HTTP Mocking Infrastructure** for testing without real API credentials
  - `PaymentMockClient` factory class with provider-specific mock clients
  - Constructor injection for all providers (`httpClient` parameter)
  - Realistic mock responses for all endpoints
- **Test Fixtures** - JSON/XML response files for all providers
  - `test/fixtures/iyzico/` - 5 fixture files
  - `test/fixtures/paytr/` - 4 fixture files
  - `test/fixtures/param/` - 4 XML fixture files
  - `test/fixtures/sipay/` - 6 fixture files
  - `TestFixtures` helper class for loading fixtures
- **GitHub Actions CI/CD** pipeline
  - Automated testing on push/PR
  - Code formatting check
  - Static analysis
  - SDK compatibility tests (3.0.0, stable, beta)
  - pub.dev score check

### Changed
- Updated README.md with new providers, test cards, and sandbox URLs
- All providers now support dependency injection for testing
- Documentation now includes testing instructions
- **SDK constraint** relaxed from `^3.10.4` to `>=3.0.0 <4.0.0` for wider compatibility
- Removed deprecated lint rules (`package_api_docs`, `avoid_returning_null_for_future`)

### Fixed
- Provider table now correctly shows Param and Sipay as stable
- CI/CD SDK compatibility issue resolved

## [1.0.3] - 2025-12-24

### Added
- Comprehensive dartdoc documentation for all public APIs
- `toJson()` and `fromJson()` methods for all model classes
- `copyWith()` methods for immutable model updates
- `equals` and `hashCode` overrides for value equality
- `toString()` overrides for better debugging
- English README.md with full API documentation
- Turkish README_TR.md for local users
- Enhanced lint rules in analysis_options.yaml
- **Flutter example app** with realistic payment flow:
  - Payment form with card input
  - 3D Secure WebView integration
  - Callback URL interception
  - Result screen

### Changed
- Updated pubspec.yaml description to meet pub.dev guidelines
- Improved code documentation coverage
- Exports are now alphabetically sorted

## [1.0.2] - 2025-12-20

### Changed
- **BREAKING**: Enum naming to follow Dart lowerCamelCase conventions
  - `Currency.TRY` -> `Currency.tryLira`
  - `Currency.USD` -> `Currency.usd`
  - `Currency.EUR` -> `Currency.eur`
  - `Currency.GBP` -> `Currency.gbp`

### Migration Guide

```dart
// Before (1.0.1)
currency: Currency.TRY

// After (1.0.2)
currency: Currency.tryLira
```

## [1.0.1] - 2025-12-18

### Fixed
- Repository URLs in pubspec.yaml
- Homepage and issue tracker links

## [1.0.0] - 2025-12-15

### Added
- Initial release
- **iyzico** payment provider integration
  - Non-3DS and 3D Secure payment support
  - Installment query by BIN number
  - Refund operations
  - Payment status query
- **PayTR** payment provider integration
  - iFrame token based payments
  - 3D Secure payment flow
  - Callback hash verification
  - Refund support
- Core features
  - Unified `PaymentProvider` interface
  - `PaymentRequest`, `PaymentResult`, `RefundRequest` models
  - `CardInfo` with Luhn validation and masking
  - `BuyerInfo`, `BasketItem`, `AddressInfo` models
  - `PaymentException` with standardized error codes
  - `LogSanitizer` for secure logging
- Testing utilities
  - `MockPaymentProvider` for unit testing
  - Configurable success/failure scenarios
  - Custom delay support

[Unreleased]: https://github.com/abdullah017/tr_payment_hub/compare/v3.2.0...HEAD
[3.2.0]: https://github.com/abdullah017/tr_payment_hub/compare/v3.1.0...v3.2.0
[3.1.0]: https://github.com/abdullah017/tr_payment_hub/compare/v3.0.0...v3.1.0
[3.0.0]: https://github.com/abdullah017/tr_payment_hub/compare/v2.0.1...v3.0.0
[2.0.1]: https://github.com/abdullah017/tr_payment_hub/compare/v2.0.0...v2.0.1
[2.0.0]: https://github.com/abdullah017/tr_payment_hub/compare/v1.0.4...v2.0.0
[1.0.4]: https://github.com/abdullah017/tr_payment_hub/compare/v1.0.3...v1.0.4
[1.0.3]: https://github.com/abdullah017/tr_payment_hub/compare/v1.0.2...v1.0.3
[1.0.2]: https://github.com/abdullah017/tr_payment_hub/compare/v1.0.1...v1.0.2
[1.0.1]: https://github.com/abdullah017/tr_payment_hub/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/abdullah017/tr_payment_hub/releases/tag/v1.0.0
