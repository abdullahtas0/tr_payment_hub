import 'dart:convert';

import 'package:http/http.dart' as http;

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
import '../../utils/log_sanitizer.dart';
import '../../utils/security_utils.dart';
import 'iyzico_auth.dart';
import 'iyzico_endpoints.dart';
import 'iyzico_error_mapper.dart';
import 'iyzico_mapper.dart';

/// iyzico Payment Provider
///
/// ## Usage with Default HTTP Client
///
/// ```dart
/// final provider = IyzicoProvider();
/// await provider.initialize(config);
/// ```
///
/// ## Usage with Custom NetworkClient (e.g., Dio)
///
/// ```dart
/// final dioClient = DioNetworkClient(); // Your custom implementation
/// final provider = IyzicoProvider(networkClient: dioClient);
/// await provider.initialize(config);
/// ```
///
/// ## Usage with Resilience (Retry + Circuit Breaker)
///
/// ```dart
/// final provider = IyzicoProvider(
///   resilienceConfig: ResilienceConfig.forPayments,
///   onResilienceEvent: (event) => print('Resilience: $event'),
/// );
/// await provider.initialize(config);
/// ```
///
/// ## Usage with Metrics Collection
///
/// ```dart
/// final metrics = InMemoryMetricsCollector();
/// final provider = IyzicoProvider(metricsCollector: metrics);
/// await provider.initialize(config);
///
/// // Later, get aggregated stats
/// final stats = metrics.getAggregated(ProviderType.iyzico);
/// ```
///
/// ## Testing with Mock HTTP Client
///
/// ```dart
/// final mockClient = PaymentMockClient.iyzico(secretKey: config.secretKey);
/// final provider = IyzicoProvider(httpClient: mockClient);
/// ```
class IyzicoProvider
    implements PaymentProvider, PaymentHostedCheckout, PaymentCancellation {
  /// Creates an [IyzicoProvider] with optional custom [NetworkClient].
  ///
  /// [networkClient] - Custom network client (Dio, etc.)
  /// [httpClient] - Legacy: http.Client for backward compatibility
  /// [resilienceConfig] - Optional resilience configuration for retry/circuit breaker
  /// [onResilienceEvent] - Optional callback for resilience events
  /// [metricsCollector] - Optional metrics collector for monitoring
  IyzicoProvider({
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
  late IyzicoConfig _config;
  late IyzicoAuth _auth;
  NetworkClient? _networkClient;
  ResilientNetworkClient? _resilientClient;
  bool _initialized = false;

  @override
  ProviderType get providerType => ProviderType.iyzico;

  @override
  ProviderCapabilities get capabilities => ProviderCapabilities.iyzico;

  @override
  Future<void> initialize(PaymentConfig config) async {
    if (config is! IyzicoConfig) {
      throw PaymentException.configError(
        message: 'IyzicoProvider requires IyzicoConfig',
        provider: ProviderType.iyzico,
      );
    }

    if (!config.validate()) {
      throw PaymentException.configError(
        message: 'Invalid iyzico configuration',
        provider: ProviderType.iyzico,
      );
    }

    _config = config;
    _auth = IyzicoAuth(apiKey: config.apiKey, secretKey: config.secretKey);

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
        circuitName: 'iyzico',
        config: _resilienceConfig,
        onEvent: _onResilienceEvent,
      );
      _networkClient = _resilientClient;
    } else {
      _networkClient = baseClient;
    }

    _initialized = true;
  }

  @override
  Future<PaymentResult> createPayment(PaymentRequest request) async {
    _checkInitialized();
    _recordMetric(MetricNames.paymentAttempt);
    final stopwatch = Stopwatch()..start();

    try {
      final conversationId = _generateConversationId();
      final body = IyzicoMapper.toPaymentRequest(request, conversationId);

      final response = await _post(IyzicoEndpoints.createPayment, body);

      if (response['status'] == 'success') {
        _verifySignature(
          response,
          IyzicoMapper.paymentSignatureParams(response),
        );
        final result = IyzicoMapper.fromPaymentResponse(response);
        stopwatch.stop();
        _recordMetric(
          MetricNames.paymentSuccess,
          value: result.amount,
          duration: stopwatch.elapsed,
        );
        return result;
      } else {
        final errorCode = response['errorCode']?.toString() ?? 'unknown';
        _recordMetric(
          MetricNames.paymentFailed,
          tags: {'error_code': errorCode},
        );
        throw IyzicoErrorMapper.mapError(
          errorCode: errorCode,
          errorMessage: response['errorMessage']?.toString() ?? 'Unknown error',
        );
      }
    } catch (e) {
      if (e is! PaymentException) {
        _recordMetric(
          MetricNames.paymentFailed,
          tags: {'error_code': 'exception'},
        );
      }
      rethrow;
    }
  }

  @override
  Future<ThreeDSInitResult> init3DSPayment(PaymentRequest request) async {
    _checkInitialized();
    _recordMetric(MetricNames.threeDSInitAttempt);

    if (request.callbackUrl == null || request.callbackUrl!.isEmpty) {
      throw PaymentException.configError(
        message: 'callbackUrl is required for 3DS payment',
        provider: ProviderType.iyzico,
      );
    }

    try {
      final conversationId = _generateConversationId();
      final body = IyzicoMapper.to3DSInitRequest(
        request,
        conversationId,
        request.callbackUrl!,
      );

      final response = await _post(IyzicoEndpoints.init3DS, body);
      if (response['status'] == 'success') {
        _verifySignature(
          response,
          IyzicoMapper.threeDSInitSignatureParams(response),
        );
      }
      final result = IyzicoMapper.from3DSInitResponse(response);

      if (result.isSuccess || result.status == ThreeDSStatus.pending) {
        _recordMetric(MetricNames.threeDSInitSuccess);
      } else {
        _recordMetric(
          MetricNames.threeDSInitFailed,
          tags: {'error_code': result.errorCode ?? 'unknown'},
        );
      }
      return result;
    } catch (e) {
      _recordMetric(
        MetricNames.threeDSInitFailed,
        tags: {'error_code': 'exception'},
      );
      rethrow;
    }
  }

  @override
  Future<PaymentResult> complete3DSPayment(
    String transactionId, {
    Map<String, dynamic>? callbackData,
  }) async {
    _checkInitialized();
    _recordMetric(MetricNames.threeDSCompleteAttempt);
    final stopwatch = Stopwatch()..start();

    // Fail closed: the callback must carry a valid signature and a
    // successful mdStatus before the 3DS auth call is made.
    // https://docs.iyzico.com/en/advanced/response-signature-validation
    String field(String key) => callbackData?[key]?.toString() ?? '';
    final signatureValid =
        callbackData != null &&
        _auth.verifyCallbackSignature(
          conversationData: field('conversationData'),
          conversationId: field('conversationId'),
          mdStatus: field('mdStatus'),
          paymentId: field('paymentId'),
          status: field('status'),
          receivedSignature: field('signature'),
        );
    if (!signatureValid) {
      _recordMetric(
        MetricNames.threeDSCompleteFailed,
        tags: {'error_code': 'invalid_hash'},
      );
      throw PaymentException(
        code: 'invalid_hash',
        message: '3DS callback signature verification failed',
        provider: ProviderType.iyzico,
      );
    }
    if (field('mdStatus') != '1' || field('status') != 'success') {
      _recordMetric(
        MetricNames.threeDSCompleteFailed,
        tags: {'error_code': 'threeds_failed'},
      );
      throw PaymentException.threeDSFailed(
        providerCode: 'mdStatus=${field('mdStatus')}',
        provider: ProviderType.iyzico,
      );
    }

    try {
      final paymentId = field('paymentId');

      final body = {
        'locale': 'tr',
        'conversationId': _generateConversationId(),
        'paymentId': paymentId,
      };

      // Eğer callback'ten gelen data varsa, onu kullan
      if (field('conversationData').isNotEmpty) {
        body['conversationData'] = field('conversationData');
      }

      final response = await _post(IyzicoEndpoints.complete3DS, body);

      if (response['status'] == 'success') {
        _verifySignature(
          response,
          IyzicoMapper.paymentSignatureParams(response),
        );
        final result = IyzicoMapper.fromPaymentResponse(response);
        stopwatch.stop();
        _recordMetric(
          MetricNames.threeDSCompleteSuccess,
          value: result.amount,
          duration: stopwatch.elapsed,
        );
        return result;
      } else {
        final errorCode = response['errorCode']?.toString() ?? 'unknown';
        _recordMetric(
          MetricNames.threeDSCompleteFailed,
          tags: {'error_code': errorCode},
        );
        throw IyzicoErrorMapper.mapError(
          errorCode: errorCode,
          errorMessage: response['errorMessage']?.toString() ?? 'Unknown error',
        );
      }
    } catch (e) {
      if (e is! PaymentException) {
        _recordMetric(
          MetricNames.threeDSCompleteFailed,
          tags: {'error_code': 'exception'},
        );
      }
      rethrow;
    }
  }

  /// Amount-based refund over the iyzico `paymentId`
  /// ([PaymentResult.transactionId]) with `/v2/payment/refund`. iyzico does
  /// not recommend it for baskets with more than one item.
  /// https://docs.iyzico.com/en/advanced/refund-and-cancel
  @override
  Future<RefundResult> refund(RefundRequest request) async {
    _checkInitialized();
    _recordMetric(MetricNames.refundAttempt);

    try {
      final conversationId = _generateConversationId();
      final body = IyzicoMapper.toRefundRequest(request, conversationId);

      final response = await _post(IyzicoEndpoints.refundV2, body);
      if (response['status'] == 'success') {
        _verifySignature(
          response,
          IyzicoMapper.refundSignatureParams(response),
        );
      }
      final result = IyzicoMapper.fromRefundResponse(response);

      if (result.isSuccess) {
        _recordMetric(MetricNames.refundSuccess, value: result.refundedAmount);
      } else {
        _recordMetric(
          MetricNames.refundFailed,
          tags: {'error_code': result.errorCode ?? 'unknown'},
        );
      }
      return result;
    } catch (e) {
      _recordMetric(
        MetricNames.refundFailed,
        tags: {'error_code': 'exception'},
      );
      rethrow;
    }
  }

  @override
  Future<InstallmentInfo> getInstallments({
    required String binNumber,
    required double amount,
  }) => RequestSafety.retryable(() async {
    _checkInitialized();

    // BIN numarası 6 veya 8 hane olmalı
    if (binNumber.length < 6) {
      throw PaymentException(
        code: 'invalid_bin',
        message: 'BIN number must be at least 6 digits',
        provider: ProviderType.iyzico,
      );
    }

    final body = IyzicoMapper.toInstallmentRequest(
      binNumber: binNumber.substring(0, 6),
      price: amount,
    );

    final response = await _post(IyzicoEndpoints.installmentInfo, body);

    if (response['status'] != 'success') {
      throw IyzicoErrorMapper.mapError(
        errorCode: response['errorCode']?.toString() ?? 'unknown',
        errorMessage: response['errorMessage']?.toString() ?? 'Unknown error',
      );
    }

    final installmentInfo = IyzicoMapper.fromInstallmentResponse(response);

    if (installmentInfo == null) {
      throw PaymentException(
        code: 'no_installment_info',
        message: 'No installment information found for this card',
        provider: ProviderType.iyzico,
      );
    }

    return installmentInfo;
  });

  @override
  Future<PaymentStatus> getPaymentStatus(
    String transactionId,
  ) => RequestSafety.retryable(() async {
    _checkInitialized();

    final body = {
      'locale': 'tr',
      'conversationId': _generateConversationId(),
      'paymentId': transactionId,
    };

    final response = await _post(IyzicoEndpoints.paymentDetail, body);

    if (response['status'] != 'success') {
      throw IyzicoErrorMapper.mapError(
        errorCode: response['errorCode']?.toString() ?? 'unknown',
        errorMessage: response['errorMessage']?.toString() ?? 'Unknown error',
      );
    }
    _verifySignature(response, IyzicoMapper.paymentSignatureParams(response));

    switch (response['paymentStatus']) {
      case 'SUCCESS':
        // fraudStatus 0: under review, -1: rejected, 1: approved.
        return switch (response['fraudStatus']) {
          -1 => PaymentStatus.failed,
          0 => PaymentStatus.processing,
          _ => PaymentStatus.succeeded,
        };
      case 'FAILURE':
        return PaymentStatus.failed;
      case 'INIT_THREEDS':
      case 'CALLBACK_THREEDS':
        return PaymentStatus.requiresAction;
      default:
        return PaymentStatus.unknown;
    }
  });

  // ============================================
  // HOSTED CHECKOUT, CANCEL, WEBHOOK
  // ============================================

  /// Creates an iyzico Checkout Form (hosted payment page).
  ///
  /// [CheckoutRequest.callbackUrl] is required: iyzico posts the `token`
  /// there; call [retrieveHostedCheckout] with it to get the result.
  /// https://docs.iyzico.com/en/payment-methods/checkoutform/cf-implementation/cf-initialize
  @override
  Future<HostedCheckoutSession> createHostedCheckout(
    CheckoutRequest request,
  ) async {
    _checkInitialized();
    request.validate();
    final callbackUrl = request.callbackUrl;
    if (callbackUrl == null || callbackUrl.isEmpty) {
      throw const ValidationException(
        errors: ['callbackUrl is required for the iyzico Checkout Form'],
        field: 'callbackUrl',
      );
    }
    final body = IyzicoMapper.toCheckoutFormRequest(
      request,
      IyzicoMapper.generateConversationId(),
      callbackUrl,
    );
    final response = await _post(IyzicoEndpoints.checkoutFormInit, body);
    if (response['status'] != 'success') {
      throw IyzicoErrorMapper.mapError(
        errorCode: response['errorCode']?.toString() ?? 'unknown',
        errorMessage: response['errorMessage']?.toString() ?? 'Unknown error',
      );
    }
    _verifySignature(
      response,
      IyzicoMapper.checkoutInitSignatureParams(response),
    );
    final token = response['token']?.toString() ?? '';
    final pageUrl = response['paymentPageUrl']?.toString() ?? '';
    return HostedCheckoutSession(
      provider: ProviderType.iyzico,
      url: pageUrl,
      token: token,
      transactionId: token,
    );
  }

  /// Retrieves the result of a Checkout Form payment by its [token] and
  /// verifies the response signature.
  /// https://docs.iyzico.com/en/payment-methods/checkoutform/cf-implementation/cf-retrieve
  Future<PaymentResult> retrieveHostedCheckout(String token) =>
      RequestSafety.retryable(() async {
        _checkInitialized();
        final response = await _post(IyzicoEndpoints.checkoutFormRetrieve, {
          'locale': 'tr',
          'conversationId': IyzicoMapper.generateConversationId(),
          'token': token,
        });
        if (response['status'] != 'success') {
          throw IyzicoErrorMapper.mapError(
            errorCode: response['errorCode']?.toString() ?? 'unknown',
            errorMessage:
                response['errorMessage']?.toString() ?? 'Unknown error',
          );
        }
        _verifySignature(
          response,
          IyzicoMapper.checkoutRetrieveSignatureParams(response),
        );
        if (response['token']?.toString() != token) {
          throw PaymentException(
            code: 'invalid_signature',
            message: 'Checkout Form token mismatch',
            provider: ProviderType.iyzico,
          );
        }
        return IyzicoMapper.fromPaymentResponse(response);
      });

  /// Cancels a payment (same day, full amount) with `/payment/cancel`.
  /// https://docs.iyzico.com/en/advanced/refund-and-cancel
  @override
  Future<RefundResult> cancelPayment(String transactionId, {String? ip}) async {
    _checkInitialized();
    final response = await _post(
      IyzicoEndpoints.cancel,
      IyzicoMapper.toCancelRequest(
        transactionId,
        IyzicoMapper.generateConversationId(),
        ip: ip,
      ),
    );
    return IyzicoMapper.fromRefundResponse(response);
  }

  /// Verifies the `X-IYZ-SIGNATURE-V3` header of an iyzico webhook.
  ///
  /// Hosted payments (payload has a `token`) use
  /// `secretKey + iyziEventType + iyziPaymentId + token +
  /// paymentConversationId + status`, direct payments use
  /// `secretKey + iyziEventType + paymentId + paymentConversationId +
  /// status`; the HMAC-SHA256 key is the secret key, hex encoded.
  /// The feature has to be enabled by iyzico for the merchant.
  /// https://docs.iyzico.com/en/advanced/webhook
  bool verifyWebhookSignature({
    required Map<String, dynamic> payload,
    required String signature,
  }) {
    _checkInitialized();
    if (signature.isEmpty) return false;
    String field(String key) => payload[key]?.toString() ?? '';
    final token = payload['token']?.toString();
    final expected = _auth.calculateWebhookSignatureV3(
      iyziEventType: field('iyziEventType'),
      paymentId: token != null ? field('iyziPaymentId') : field('paymentId'),
      paymentConversationId: field('paymentConversationId'),
      status: field('status'),
      token: token,
    );
    return SecurityUtils.constantTimeEquals(expected, signature.toLowerCase());
  }

  // ============================================
  // SAVED CARD / TOKENIZATION METHODS  // ============================================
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
    _checkInitialized();

    if (cardUserKey == null) {
      throw PaymentException.configError(
        message: 'cardUserKey is required for iyzico saved card payments',
        provider: ProviderType.iyzico,
      );
    }

    final conversationId = _generateConversationId();
    final body = IyzicoMapper.toSavedCardPaymentRequest(
      cardToken: cardToken,
      cardUserKey: cardUserKey,
      orderId: orderId,
      amount: amount,
      buyer: buyer,
      conversationId: conversationId,
      installment: installment,
      currency: currency,
    );

    final response = await _post(IyzicoEndpoints.payment, body);
    return IyzicoMapper.fromPaymentResponse(response);
  }

  @override
  Future<List<SavedCard>> getSavedCards(String cardUserKey) =>
      RequestSafety.retryable(() async {
        _checkInitialized();

        final conversationId = _generateConversationId();
        final body = {
          'locale': 'tr',
          'conversationId': conversationId,
          'cardUserKey': cardUserKey,
        };

        final response = await _post(IyzicoEndpoints.cardList, body);

        if (response['status'] != 'success') {
          final errorCode = response['errorCode']?.toString() ?? 'unknown';
          final errorMessage =
              response['errorMessage']?.toString() ??
              'Failed to retrieve cards';
          throw IyzicoErrorMapper.mapError(
            errorCode: errorCode,
            errorMessage: errorMessage,
          );
        }

        final cardDetails = response['cardDetails'] as List<dynamic>?;
        if (cardDetails == null) return [];

        return cardDetails
            .map(
              (card) => IyzicoMapper.fromSavedCardResponse(
                card as Map<String, dynamic>,
                cardUserKey,
              ),
            )
            .toList();
      });

  @override
  Future<bool> deleteSavedCard({
    required String cardToken,
    String? cardUserKey,
  }) async {
    _checkInitialized();

    if (cardUserKey == null) {
      throw PaymentException.configError(
        message: 'cardUserKey is required for iyzico card deletion',
        provider: ProviderType.iyzico,
      );
    }

    final conversationId = _generateConversationId();
    final body = {
      'locale': 'tr',
      'conversationId': conversationId,
      'cardUserKey': cardUserKey,
      'cardToken': cardToken,
    };

    // Card deletion is an HTTP DELETE with a JSON body.
    // https://docs.iyzico.com/en/advanced/card-storage
    final response = await _send(
      IyzicoEndpoints.cardDelete,
      body,
      delete: true,
    );
    if (response['status'] == 'success') return true;
    throw IyzicoErrorMapper.mapError(
      errorCode: response['errorCode']?.toString() ?? 'unknown',
      errorMessage: response['errorMessage']?.toString() ?? 'Unknown error',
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
  ///
  /// Use this when you know the service has recovered.
  void resetCircuit() => _resilientClient?.resetCircuit();

  /// Force the circuit to open state.
  ///
  /// Use this to manually stop requests to the service.
  void forceCircuitOpen() => _resilientClient?.forceCircuitOpen();

  @override
  void dispose() {
    if (_initialized) {
      _networkClient?.dispose();
      _networkClient = null;
      _resilientClient = null;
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
        provider: ProviderType.iyzico,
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
        provider: ProviderType.iyzico,
        duration: duration,
        tags: tags,
      );
    } else {
      _metricsCollector.increment(
        name,
        provider: ProviderType.iyzico,
        value: value ?? 1,
        tags: tags,
      );
    }
  }

  String _generateConversationId() => IyzicoMapper.generateConversationId();

  /// Fails closed unless the response `signature` matches [params].
  /// https://docs.iyzico.com/en/advanced/response-signature-validation
  void _verifySignature(Map<String, dynamic> response, List<String> params) {
    final received = response['signature']?.toString() ?? '';
    if (!_auth.verifyResponseSignature(params, received)) {
      throw PaymentException(
        code: 'invalid_signature',
        message: 'iyzico response signature verification failed',
        provider: ProviderType.iyzico,
      );
    }
  }

  Future<Map<String, dynamic>> _post(
    String endpoint,
    Map<String, dynamic> body,
  ) => _send(endpoint, body);

  Future<Map<String, dynamic>> _send(
    String endpoint,
    Map<String, dynamic> body, {
    bool delete = false,
  }) async {
    final url = '${_config.baseUrl}$endpoint';
    final jsonBody = jsonEncode(body);
    final authHeader = _auth.generateAuthorizationHeader(endpoint, jsonBody);
    final headers = {
      'Content-Type': 'application/json',
      'Authorization': authHeader,
      'x-iyzi-rnd': _auth.lastRandomKey,
    };

    try {
      final response = delete
          ? await _networkClient!.delete(
              url,
              headers: headers,
              body: jsonBody,
              timeout: const Duration(seconds: 30),
            )
          : await _networkClient!.post(
              url,
              headers: headers,
              body: jsonBody,
              timeout: const Duration(seconds: 30),
            );

      if (response.isSuccess) {
        Object? decoded;
        try {
          decoded = jsonDecode(response.body);
        } on FormatException {
          decoded = null;
        }
        if (decoded is! Map<String, dynamic>) {
          throw PaymentException(
            code: 'invalid_response',
            message: 'iyzico returned an unexpected (non-JSON) response',
            provider: ProviderType.iyzico,
          );
        }
        return decoded;
      } else {
        throw PaymentException.networkError(
          providerMessage: 'HTTP ${response.statusCode}',
          debugBody: LogSanitizer.sanitize(response.body),
          provider: ProviderType.iyzico,
        );
      }
    } on PaymentException {
      rethrow;
    } on NetworkException catch (e) {
      if (e.message.contains('timeout') || e.message.contains('Timeout')) {
        throw PaymentException.timeout(provider: ProviderType.iyzico);
      }
      throw PaymentException.networkError(
        providerMessage: e.message,
        provider: ProviderType.iyzico,
      );
    } catch (e) {
      throw PaymentException.networkError(
        providerMessage: e.toString(),
        provider: ProviderType.iyzico,
      );
    }
  }
}
