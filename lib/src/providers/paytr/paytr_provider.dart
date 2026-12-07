import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

import '../../core/capabilities.dart';
import '../../core/config.dart';
import '../../core/enums.dart';
import '../../core/exceptions/payment_exception.dart';
import '../../core/metrics/payment_metrics.dart';
import '../../core/models/buyer_info.dart';
import '../../core/models/hosted_checkout.dart';
import '../../core/models/installment_info.dart';
import '../../core/models/payment_request.dart';
import '../../core/models/payment_result.dart';
import '../../core/models/refund_request.dart';
import '../../core/models/saved_card.dart';
import '../../core/models/three_ds_result.dart';
import '../../core/network/circuit_breaker.dart';
import '../../core/network/http_network_client.dart';
import '../../core/network/idempotency.dart';
import '../../core/network/network_client.dart';
import '../../core/network/resilient_network_client.dart';
import '../../core/payment_provider.dart';
import '../../core/utils/payment_utils.dart';
import '../../utils/log_sanitizer.dart';
import 'paytr_auth.dart';
import 'paytr_endpoints.dart';
import 'paytr_error_mapper.dart';
import 'paytr_mapper.dart';

/// Internal class to track pending payments with timestamps for TTL cleanup.
class _PendingPaymentEntry {
  _PendingPaymentEntry(this.request) : createdAt = DateTime.now();

  final PaymentRequest request;
  final DateTime createdAt;

  /// Check if this entry has expired based on TTL
  bool isExpired(int ttlMinutes) =>
      DateTime.now().difference(createdAt).inMinutes > ttlMinutes;
}

/// PayTR Payment Provider
///
/// Prefer [createHostedCheckout] (PayTR iFrame API): card data never touches
/// your server. [createPayment] uses the Direct API, where card data passes
/// through your server (PCI DSS SAQ D); it is experimental.
///
/// Sources: https://dev.paytr.com/iframe-api,
/// https://dev.paytr.com/direkt-api, https://dev.paytr.com/iade-api,
/// https://dev.paytr.com/durum-sorgu
///
/// ## Usage with Default HTTP Client
///
/// ```dart
/// final provider = PayTRProvider();
/// await provider.initialize(config);
/// ```
///
/// ## Usage with Custom NetworkClient (e.g., Dio)
///
/// ```dart
/// final dioClient = DioNetworkClient(); // Your custom implementation
/// final provider = PayTRProvider(networkClient: dioClient);
/// await provider.initialize(config);
/// ```
///
/// ## Usage with Resilience (Retry + Circuit Breaker)
///
/// ```dart
/// final provider = PayTRProvider(
///   resilienceConfig: ResilienceConfig.forPayments,
///   onResilienceEvent: (event) => print('Resilience: $event'),
/// );
/// await provider.initialize(config);
/// ```
///
/// ## Testing with Mock HTTP Client
///
/// ```dart
/// final mockClient = PaymentMockClient.paytr(shouldSucceed: true);
/// final provider = PayTRProvider(httpClient: mockClient);
/// ```
class PayTRProvider
    implements PaymentProvider, PaymentHostedCheckout, PaymentBinLookup {
  /// Creates a [PayTRProvider] with optional custom [NetworkClient].
  ///
  /// [networkClient] - Custom network client (Dio, etc.)
  /// [httpClient] - Legacy: http.Client for backward compatibility
  /// [resilienceConfig] - Optional resilience configuration for retry/circuit breaker
  /// [onResilienceEvent] - Optional callback for resilience events
  /// [metricsCollector] - Optional metrics collector for monitoring
  PayTRProvider({
    NetworkClient? networkClient,
    http.Client? httpClient,
    ResilienceConfig? resilienceConfig,
    ResilienceCallback? onResilienceEvent,
    MetricsCollector? metricsCollector,
  }) : _customNetworkClient = networkClient,
       _customHttpClient = httpClient,
       _resilienceConfig = resilienceConfig,
       _onResilienceEvent = onResilienceEvent,
       _metricsCollector = metricsCollector;

  final NetworkClient? _customNetworkClient;
  final http.Client? _customHttpClient;
  final ResilienceConfig? _resilienceConfig;
  final ResilienceCallback? _onResilienceEvent;
  final MetricsCollector? _metricsCollector;
  late PayTRConfig _config;
  late PayTRAuth _auth;
  NetworkClient? _networkClient;
  ResilientNetworkClient? _resilientClient;
  bool _initialized = false;

  /// Maximum number of pending payments to store (prevents unbounded growth)
  static const _maxPendingPayments = 1000;

  /// TTL for pending payments in minutes (default: 30 minutes)
  static const _pendingPaymentTtlMinutes = 30;

  /// Bekleyen işlemleri takip etmek için (with timestamps for cleanup)
  final Map<String, _PendingPaymentEntry> _pendingPayments = {};

  @override
  ProviderType get providerType => ProviderType.paytr;

  @override
  ProviderCapabilities get capabilities => ProviderCapabilities.paytr;

  @override
  Future<void> initialize(PaymentConfig config) async {
    if (config is! PayTRConfig) {
      throw PaymentException.configError(
        message: 'PayTRProvider requires PayTRConfig',
        provider: ProviderType.paytr,
      );
    }

    if (!config.validate()) {
      throw PaymentException.configError(
        message: 'Invalid PayTR configuration',
        provider: ProviderType.paytr,
      );
    }

    _config = config;
    _auth = PayTRAuth(
      merchantId: config.merchantId,
      merchantKey: config.apiKey,
      merchantSalt: config.secretKey,
    );

    // Priority: custom NetworkClient > legacy http.Client > default
    NetworkClient baseClient;
    if (_customNetworkClient != null) {
      baseClient = _customNetworkClient;
    } else if (_customHttpClient != null) {
      baseClient = HttpNetworkClient(client: _customHttpClient);
    } else {
      baseClient = HttpNetworkClient();
    }

    // Wrap with resilience if configured
    if (_resilienceConfig != null) {
      _resilientClient = ResilientNetworkClient(
        client: baseClient,
        circuitName: 'paytr',
        config: _resilienceConfig,
        onEvent: _onResilienceEvent,
      );
      _networkClient = _resilientClient;
    } else {
      _networkClient = baseClient;
    }

    _initialized = true;
  }

  /// Direct API card payment.
  ///
  /// **PCI DSS SAQ D:** the full card number and CVV pass through your
  /// server. Use [createHostedCheckout] unless you are PCI DSS certified.
  /// The result is pending until the signed callback arrives.
  @experimental
  @override
  Future<PaymentResult> createPayment(PaymentRequest request) async {
    _checkInitialized();
    _recordMetric(MetricNames.paymentAttempt);
    final stopwatch = Stopwatch()..start();

    // PayTR Direct API ile non-3DS ödeme
    // NOT: PayTR genellikle 3DS zorunlu tutar, bu yüzden çoğu durumda
    // init3DSPayment kullanılmalı

    final merchantOid =
        PayTRMapper.merchantOidFor(request.orderId) ?? _generateMerchantOid();

    // The token is computed from exactly the values that are posted.
    final unsigned = PayTRMapper.toDirectPaymentRequest(
      request: request,
      merchantId: _config.merchantId,
      paytrToken: '',
      merchantOid: merchantOid,
      successUrl: _config.successUrl,
      failUrl: _config.failUrl,
      testMode: _config.isSandbox,
    );
    final token = _auth.generatePaymentToken(
      userIp: unsigned['user_ip']!,
      merchantOid: merchantOid,
      email: unsigned['email']!,
      paymentAmount: unsigned['payment_amount']!,
      paymentType: unsigned['payment_type']!,
      installmentCount: unsigned['installment_count']!,
      currency: unsigned['currency']!,
      testMode: unsigned['test_mode']!,
      non3d: unsigned['non_3d']!,
    );
    final body = {...unsigned, 'paytr_token': token};

    try {
      final response = await _postForm(PayTREndpoints.directPayment, body);

      // PayTR direct API senkron yanıt döndürmez
      // Callback beklemek gerekir
      // Bu durumda pending döndürüyoruz
      if (response['status'] == 'success') {
        _addPendingPayment(merchantOid, request);
        stopwatch.stop();

        // The request was accepted but the payment is only final once the
        // signed notification (callback) arrives. Never report success here.
        return PaymentResult(
          isSuccess: false,
          transactionId: merchantOid,
          amount: request.effectivePaidTotal.toDouble(),
          errorCode: 'pending',
          errorMessage: 'Payment pending: awaiting the signed PayTR callback',
          rawResponse: response,
        );
      } else {
        stopwatch.stop();
        _recordMetric(
          MetricNames.paymentFailed,
          duration: stopwatch.elapsed,
          tags: {'error_code': response['reason']?.toString() ?? 'unknown'},
        );
        throw PayTRErrorMapper.mapError(
          errorCode: response['reason']?.toString() ?? 'unknown',
          errorMessage: response['reason']?.toString() ?? 'Ödeme başlatılamadı',
        );
      }
    } catch (e) {
      stopwatch.stop();
      if (e is PaymentException) {
        _recordMetric(
          MetricNames.paymentFailed,
          duration: stopwatch.elapsed,
          tags: {'error_code': e.code},
        );
        rethrow;
      }
      _recordMetric(
        MetricNames.paymentFailed,
        duration: stopwatch.elapsed,
        tags: {'error_code': 'network_error'},
      );
      throw PaymentException.networkError(
        providerMessage: e.toString(),
        provider: ProviderType.paytr,
      );
    }
  }

  /// Creates a PayTR iFrame (hosted) payment page.
  ///
  /// The page URL is `https://www.paytr.com/odeme/guvenli/<token>`; the
  /// result arrives at the notification URL set in the PayTR panel and is
  /// verified with [complete3DSPayment].
  /// https://dev.paytr.com/iframe-api/iframe-api-1-adim
  @override
  Future<HostedCheckoutSession> createHostedCheckout(
    CheckoutRequest request,
  ) async {
    _checkInitialized();
    request.validate();
    final merchantOid =
        PayTRMapper.merchantOidFor(request.orderId) ?? _generateMerchantOid();

    final unsigned = PayTRMapper.toIframeTokenRequest(
      request: request,
      merchantId: _config.merchantId,
      paytrToken: '',
      merchantOid: merchantOid,
      successUrl: _config.successUrl,
      failUrl: _config.failUrl,
      testMode: _config.isSandbox,
    );
    final token = _auth.generateIframeToken(
      userIp: unsigned['user_ip']!,
      merchantOid: merchantOid,
      email: unsigned['email']!,
      paymentAmount: unsigned['payment_amount']!,
      userBasket: unsigned['user_basket']!,
      noInstallment: unsigned['no_installment']!,
      maxInstallment: unsigned['max_installment']!,
      currency: unsigned['currency']!,
      testMode: unsigned['test_mode']!,
    );

    final response = await _postForm(PayTREndpoints.iframeToken, {
      ...unsigned,
      'paytr_token': token,
    });
    final iframeToken = response['token']?.toString();
    if (response['status'] != 'success' || iframeToken == null) {
      throw PayTRErrorMapper.mapError(
        errorCode: response['reason']?.toString() ?? 'token_error',
        errorMessage: response['reason']?.toString() ?? 'Token alınamadı',
      );
    }
    final minutes = int.parse(unsigned['timeout_limit']!);
    return HostedCheckoutSession(
      provider: ProviderType.paytr,
      url: 'https://www.paytr.com/odeme/guvenli/$iframeToken',
      token: iframeToken,
      transactionId: merchantOid,
      expiresAt: DateTime.now().toUtc().add(Duration(minutes: minutes)),
    );
  }

  /// Starts a 3DS payment on the PayTR iFrame page (see
  /// [createHostedCheckout]); card data in [request] is not used.
  @override
  Future<ThreeDSInitResult> init3DSPayment(PaymentRequest request) async {
    _checkInitialized();
    _recordMetric(MetricNames.threeDSInitAttempt);
    final stopwatch = Stopwatch()..start();
    try {
      final session = await createHostedCheckout(
        CheckoutRequest.fromPaymentRequest(request),
      );
      _addPendingPayment(session.transactionId, request);
      stopwatch.stop();
      _recordMetric(
        MetricNames.threeDSInitSuccess,
        duration: stopwatch.elapsed,
      );
      return ThreeDSInitResult.pending(
        redirectUrl: session.url,
        transactionId: session.transactionId,
      );
    } on PaymentNetworkException {
      rethrow;
    } on PaymentException catch (e) {
      stopwatch.stop();
      _recordMetric(
        MetricNames.threeDSInitFailed,
        duration: stopwatch.elapsed,
        tags: {'error_code': e.code},
      );
      return ThreeDSInitResult.failed(
        errorCode: e.code,
        errorMessage: e.message,
      );
    }
  }

  @override
  Future<PaymentResult> complete3DSPayment(
    String transactionId, {
    Map<String, dynamic>? callbackData,
  }) async {
    _checkInitialized();
    _recordMetric(MetricNames.threeDSCompleteAttempt);

    if (callbackData == null) {
      _recordMetric(
        MetricNames.threeDSCompleteFailed,
        tags: {'error_code': 'missing_callback_data'},
      );
      throw PaymentException(
        code: 'missing_callback_data',
        message: 'PayTR requires callback data to complete 3DS payment',
        provider: ProviderType.paytr,
      );
    }

    // Callback hash doğrulama
    final merchantOid =
        callbackData['merchant_oid']?.toString() ?? transactionId;
    final status = callbackData['status']?.toString() ?? '';
    final totalAmount = callbackData['total_amount']?.toString() ?? '';
    final receivedHash = callbackData['hash']?.toString() ?? '';

    // Fail closed: a missing or empty hash is treated as invalid.
    final isValid =
        receivedHash.isNotEmpty &&
        _auth.verifyCallbackHash(
          merchantOid: merchantOid,
          status: status,
          totalAmount: totalAmount,
          receivedHash: receivedHash,
        );

    if (!isValid) {
      _recordMetric(
        MetricNames.threeDSCompleteFailed,
        tags: {'error_code': 'invalid_hash'},
      );
      throw PaymentException(
        code: 'invalid_hash',
        message: 'Callback hash doğrulaması başarısız',
        provider: ProviderType.paytr,
      );
    }

    // Pending payment'ı temizle
    _pendingPayments.remove(merchantOid);

    final result = PayTRMapper.fromCallbackData(callbackData);
    if (result.isSuccess) {
      _recordMetric(MetricNames.threeDSCompleteSuccess, value: result.amount);
    } else {
      _recordMetric(
        MetricNames.threeDSCompleteFailed,
        tags: {'error_code': result.errorCode ?? 'unknown'},
      );
    }
    return result;
  }

  @override
  Future<RefundResult> refund(RefundRequest request) async {
    _checkInitialized();
    _recordMetric(MetricNames.refundAttempt);
    final stopwatch = Stopwatch()..start();

    // Refund API expects a decimal amount with a dot, e.g. "10.25".
    // https://dev.paytr.com/en/iade-api
    final token = _auth.generateRefundToken(
      merchantOid: request.transactionId,
      returnAmount: PaymentUtils.formatPaytrDecimal(request.total),
    );

    final body = PayTRMapper.toRefundRequest(
      merchantId: _config.merchantId,
      merchantOid: request.transactionId,
      amount: request.total,
      paytrToken: token,
      referenceNo: request.effectiveIdempotencyKey
          .replaceAll(RegExp('[^A-Za-z0-9]'), '')
          .padRight(1, '0'),
    );

    try {
      final response = await _postForm(PayTREndpoints.refund, body);
      final result = PayTRMapper.fromRefundResponse(response);
      stopwatch.stop();
      if (result.isSuccess) {
        _recordMetric(
          MetricNames.refundSuccess,
          value: request.total.toDouble(),
          duration: stopwatch.elapsed,
        );
      } else {
        _recordMetric(
          MetricNames.refundFailed,
          duration: stopwatch.elapsed,
          tags: {'error_code': result.errorCode ?? 'unknown'},
        );
      }
      return result;
    } catch (e) {
      stopwatch.stop();
      _recordMetric(
        MetricNames.refundFailed,
        duration: stopwatch.elapsed,
        tags: {'error_code': 'network_error'},
      );
      if (e is PaymentException) rethrow;
      // The outcome is unknown: surface it, never report failure.
      throw PaymentException.networkError(
        providerMessage: e.toString(),
        provider: ProviderType.paytr,
      );
    }
  }

  @override
  Future<InstallmentInfo> getInstallments({
    required String binNumber,
    required double amount,
  }) => RequestSafety.retryable(() async {
    _checkInitialized();

    final requestId = _generateRequestId();
    final token = _auth.generateInstallmentToken(requestId: requestId);

    final body = PayTRMapper.toInstallmentRequest(
      merchantId: _config.merchantId,
      requestId: requestId,
      paytrToken: token,
    );

    // Errors are not swallowed: invented default rates must never be shown.
    final response = await _postForm(PayTREndpoints.installmentRates, body);
    if (response['status'] != 'success') {
      throw PayTRErrorMapper.mapError(
        errorCode: response['err_no']?.toString() ?? 'installment_error',
        errorMessage:
            response['err_msg']?.toString() ?? 'Taksit sorgusu başarısız',
      );
    }
    return PayTRMapper.fromInstallmentResponse(
      response: response,
      binNumber: binNumber,
      amount: amount,
    );
  });

  @override
  Future<PaymentStatus> getPaymentStatus(String transactionId) =>
      RequestSafety.retryable(() async {
        _checkInitialized();

        final token = _auth.generateStatusToken(merchantOid: transactionId);

        final body = PayTRMapper.toStatusRequest(
          merchantId: _config.merchantId,
          merchantOid: transactionId,
          paytrToken: token,
        );

        // Errors are not swallowed: an unknown status must never look "failed".
        final response = await _postForm(PayTREndpoints.statusQuery, body);
        final status = PayTRMapper.fromStatusResponse(response);
        if (status != null) return status;
        throw PayTRErrorMapper.mapError(
          errorCode: response['err_no']?.toString() ?? 'status_error',
          errorMessage:
              response['err_msg']?.toString() ?? 'Durum sorgusu başarısız',
        );
      });

  /// Looks up card information for the first 6 or 8 digits of a card.
  /// https://dev.paytr.com/direkt-api/bin-sorgulama-servisi
  @override
  Future<BinInfo> getBinInfo(String binNumber) =>
      RequestSafety.retryable(() async {
        _checkInitialized();
        if (!RegExp(r'^\d{6}(\d{2})?$').hasMatch(binNumber)) {
          throw const ValidationException(
            errors: ['binNumber must be 6 or 8 digits'],
            field: 'binNumber',
          );
        }
        final response = await _postForm(PayTREndpoints.binLookup, {
          'merchant_id': _config.merchantId,
          'bin_number': binNumber,
          'paytr_token': _auth.generateBinToken(binNumber: binNumber),
        });
        if (response['status'] != 'success') {
          throw PayTRErrorMapper.mapError(
            errorCode: response['status']?.toString() ?? 'bin_error',
            errorMessage: response['err_msg']?.toString() ?? 'BIN bulunamadı',
          );
        }
        return PayTRMapper.fromBinResponse(binNumber, response);
      });

  // ============================================
  // SAVED CARD / TOKENIZATION METHODS
  // ============================================

  @override
  Future<PaymentResult> chargeWithSavedCard({
    required String cardToken,
    required String orderId,
    required double amount,
    required BuyerInfo buyer,
    String? cardUserKey,
    int installment = 1,
    Currency currency = Currency.tryLira,
  }) async {
    throw UnsupportedError(
      'PayTR Direct API does not support saved card payments. '
      'Use the hosted checkout (iFrame) integration for recurring payments.',
    );
  }

  /// Lists the cards stored for a PayTR user token (`utoken`) with the Card
  /// Storage API (CAPI). PayTR has to enable CAPI for the merchant.
  /// https://dev.paytr.com/direkt-api/kart-saklama-api/kayitli-kart-listesi
  @override
  Future<List<SavedCard>> getSavedCards(String cardUserKey) =>
      RequestSafety.retryable(() async {
        _checkInitialized();
        final decoded = await _postRaw(PayTREndpoints.capiList, {
          'merchant_id': _config.merchantId,
          'utoken': cardUserKey,
          'paytr_token': _auth.generateCapiListToken(utoken: cardUserKey),
        });
        if (decoded is Map<String, dynamic>) {
          if (decoded['status'] == 'error') {
            throw PayTRErrorMapper.mapError(
              errorCode: 'capi_error',
              errorMessage: decoded['err_msg']?.toString() ?? 'CAPI error',
            );
          }
          // An empty object means no stored cards.
          if (decoded.isEmpty) return const <SavedCard>[];
        }
        if (decoded is! List) {
          throw PaymentException(
            code: 'invalid_response',
            message: 'PayTR returned an unexpected card list',
            provider: ProviderType.paytr,
          );
        }
        return [
          for (final card in decoded.whereType<Map<String, dynamic>>())
            PayTRMapper.fromCapiCard(card, cardUserKey),
        ];
      });

  /// Deletes a stored card. [cardUserKey] is the PayTR `utoken`.
  /// https://dev.paytr.com/direkt-api/kart-saklama-api/kayitli-kart-silme
  @override
  Future<bool> deleteSavedCard({
    required String cardToken,
    String? cardUserKey,
  }) async {
    _checkInitialized();
    if (cardUserKey == null || cardUserKey.isEmpty) {
      throw const ValidationException(
        errors: ['cardUserKey (PayTR utoken) is required'],
        field: 'cardUserKey',
      );
    }
    final response = await _postForm(PayTREndpoints.capiDelete, {
      'merchant_id': _config.merchantId,
      'ctoken': cardToken,
      'utoken': cardUserKey,
      'paytr_token': _auth.generateCapiDeleteToken(
        ctoken: cardToken,
        utoken: cardUserKey,
      ),
    });
    if (response['status'] == 'success') return true;
    throw PayTRErrorMapper.mapError(
      errorCode: 'capi_error',
      errorMessage: response['err_msg']?.toString() ?? 'Kart silinemedi',
    );
  }

  // ============================================
  // RESILIENCE METHODS
  // ============================================

  /// Whether resilience (retry/circuit breaker) is enabled.
  bool get isResilienceEnabled => _resilientClient != null;

  /// Current circuit breaker state (null if resilience not enabled).
  CircuitState? get circuitState => _resilientClient?.circuitState;

  /// Whether the circuit is currently open (service unavailable).
  bool get isCircuitOpen => _resilientClient?.isCircuitOpen ?? false;

  /// Manually reset the circuit breaker to closed state.
  void resetCircuit() => _resilientClient?.resetCircuit();

  /// Force the circuit to open state.
  void forceCircuitOpen() => _resilientClient?.forceCircuitOpen();

  @override
  void dispose() {
    if (_initialized) {
      _networkClient?.dispose();
      _networkClient = null;
      _resilientClient = null;
      _pendingPayments.clear();
      _initialized = false;
    }
  }

  // ============================================
  // PRIVATE METHODS
  // ============================================

  void _checkInitialized() {
    if (!_initialized) {
      throw PaymentException.configError(
        message: 'Provider not initialized. Call initialize() first.',
        provider: ProviderType.paytr,
      );
    }
  }

  /// Records a metric event if metrics collector is configured.
  void _recordMetric(
    String name, {
    double? value,
    Duration? duration,
    Map<String, String> tags = const {},
  }) {
    if (_metricsCollector == null) return;
    if (duration != null) {
      _metricsCollector.timing(
        name,
        provider: ProviderType.paytr,
        duration: duration,
        tags: tags,
      );
    } else {
      _metricsCollector.increment(
        name,
        provider: ProviderType.paytr,
        value: value ?? 1,
        tags: tags,
      );
    }
  }

  /// Generates a unique merchant order ID using PaymentUtils
  String _generateMerchantOid() => PaymentUtils.generateOrderId(prefix: 'SP');

  /// Generates a unique request ID using PaymentUtils
  String _generateRequestId() =>
      PaymentUtils.generateConversationId(prefix: 'REQ');

  /// Adds a payment to the pending payments map with TTL and size limits.
  ///
  /// This method prevents memory leaks by:
  /// - Cleaning up expired payments before adding new ones
  /// - Enforcing a maximum size limit on the pending payments map
  void _addPendingPayment(String merchantOid, PaymentRequest request) {
    // Clean up expired payments first
    _cleanupExpiredPayments();

    // Enforce size limit - remove oldest entries if at capacity
    if (_pendingPayments.length >= _maxPendingPayments) {
      _removeOldestPayments(_pendingPayments.length - _maxPendingPayments + 1);
    }

    _pendingPayments[merchantOid] = _PendingPaymentEntry(request);
  }

  /// Removes expired pending payments based on TTL.
  void _cleanupExpiredPayments() {
    final expiredKeys = <String>[];
    for (final entry in _pendingPayments.entries) {
      if (entry.value.isExpired(_pendingPaymentTtlMinutes)) {
        expiredKeys.add(entry.key);
      }
    }
    expiredKeys.forEach(_pendingPayments.remove);
  }

  /// Removes the oldest n payments from the map.
  void _removeOldestPayments(int count) {
    if (count <= 0 || _pendingPayments.isEmpty) return;

    // Sort by creation time and remove oldest
    final sortedEntries = _pendingPayments.entries.toList()
      ..sort((a, b) => a.value.createdAt.compareTo(b.value.createdAt));

    sortedEntries
        .take(count)
        .map((e) => e.key)
        .toList()
        .forEach(_pendingPayments.remove);
  }

  Future<Map<String, dynamic>> _postForm(
    String endpoint,
    Map<String, String> body,
  ) async {
    final decoded = await _postRaw(endpoint, body);
    if (decoded is! Map<String, dynamic> || decoded['status'] == null) {
      // Never treat an unexpected body (HTML error page, empty body, ...)
      // as a successful response.
      throw PaymentException(
        code: 'invalid_response',
        message: 'PayTR returned an unexpected (non-JSON) response',
        provider: ProviderType.paytr,
      );
    }
    return decoded;
  }

  /// Posts a form and returns the decoded JSON body.
  Future<Object?> _postRaw(String endpoint, Map<String, String> body) async {
    final url = '${PayTREndpoints.baseUrl}$endpoint';

    try {
      final response = await _networkClient!.postForm(
        url,
        fields: body,
        timeout: const Duration(seconds: 30),
      );

      if (!response.isSuccess) {
        throw PaymentException.networkError(
          providerMessage: 'HTTP ${response.statusCode}',
          debugBody: LogSanitizer.sanitize(response.body),
          provider: ProviderType.paytr,
        );
      }
      try {
        return jsonDecode(response.body);
      } on FormatException {
        throw PaymentException(
          code: 'invalid_response',
          message: 'PayTR returned an unexpected (non-JSON) response',
          provider: ProviderType.paytr,
        );
      }
    } on PaymentException {
      rethrow;
    } on NetworkException catch (e) {
      if (e.message.contains('timeout') || e.message.contains('Timeout')) {
        throw PaymentException.timeout(provider: ProviderType.paytr);
      }
      throw PaymentException.networkError(
        providerMessage: e.message,
        provider: ProviderType.paytr,
      );
    } catch (e) {
      throw PaymentException.networkError(
        providerMessage: e.toString(),
        provider: ProviderType.paytr,
      );
    }
  }
}
