import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tr_payment_hub/tr_payment_hub.dart';

/// Talks to your backend's checkout protocol v1 endpoints (served by
/// `TrPaymentServer` from `package:tr_payment_hub/server.dart`, or any
/// backend that implements `protocol/openapi.yaml`).
///
/// The app never sees provider credentials or card data; it only creates a
/// session and reads its status.
class TrCheckoutClient {
  /// Creates a client for [baseUrl] (the path the protocol is mounted on,
  /// e.g. `https://api.shop.com/pay/`). [authHeaders] go with every request,
  /// e.g. `{'Authorization': 'Bearer <user token>'}`.
  TrCheckoutClient({
    required this.baseUrl,
    this.authHeaders = const {},
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 20),
  }) : _http = httpClient ?? http.Client() {
    if (baseUrl.scheme == 'http' && !_localHosts.contains(baseUrl.host)) {
      throw ArgumentError.value(
        baseUrl.toString(),
        'baseUrl',
        'Use https:// (plain http:// is only allowed for local hosts)',
      );
    }
  }

  /// Protocol base URL.
  final Uri baseUrl;

  /// Headers sent with every request (authentication).
  final Map<String, String> authHeaders;

  /// Per-request timeout.
  final Duration timeout;

  final http.Client _http;

  Uri _endpoint(String path) {
    final base = baseUrl.path.endsWith('/')
        ? baseUrl
        : baseUrl.replace(path: '${baseUrl.path}/');
    return base.resolve(path);
  }

  /// `POST /v1/sessions`: creates (or, for a repeated
  /// [CreateSessionRequest.idempotencyKey], returns) a session.
  Future<CheckoutSession> createSession(CreateSessionRequest request) async {
    final response = await _http
        .post(
          _endpoint('v1/sessions'),
          headers: {
            ...authHeaders,
            'content-type': 'application/json',
            'accept': 'application/json',
          },
          body: jsonEncode(request.toJson()),
        )
        .timeout(timeout);
    return CheckoutSession.fromJson(_decode(response));
  }

  /// `GET /v1/sessions/{id}`: the current state of a session.
  Future<CheckoutSession> getSession(String id) async {
    final response = await _http
        .get(
          _endpoint('v1/sessions/${Uri.encodeComponent(id)}'),
          headers: {...authHeaders, 'accept': 'application/json'},
        )
        .timeout(timeout);
    return CheckoutSession.fromJson(_decode(response));
  }

  Map<String, dynamic> _decode(http.Response response) {
    Object? body;
    try {
      body = jsonDecode(response.body);
    } on FormatException {
      body = null;
    }
    if (response.statusCode >= 200 &&
        response.statusCode < 300 &&
        body is Map<String, dynamic>) {
      return body;
    }
    final error = body is Map<String, dynamic> ? body['error'] : null;
    throw TrCheckoutException(
      statusCode: response.statusCode,
      code: error is Map ? '${error['code']}' : 'http_${response.statusCode}',
      message: error is Map ? '${error['message']}' : 'Unexpected response',
    );
  }

  /// Closes the HTTP client.
  void close() => _http.close();
}

/// An error answer of the checkout backend.
class TrCheckoutException implements Exception {
  /// Creates an exception.
  const TrCheckoutException({
    required this.statusCode,
    required this.code,
    required this.message,
  });

  /// HTTP status code.
  final int statusCode;

  /// Protocol error code.
  final String code;

  /// Description.
  final String message;

  @override
  String toString() => 'TrCheckoutException($statusCode, $code): $message';
}

const _localHosts = {'localhost', '127.0.0.1', '::1', '10.0.2.2'};

/// How a checkout ended, as far as the app can tell. The backend session
/// is the source of truth; ship goods only on a backend webhook.
sealed class CheckoutOutcome {
  const CheckoutOutcome(this.sessionId);

  /// Session id.
  final String sessionId;
}

/// The payment succeeded.
final class CheckoutSucceeded extends CheckoutOutcome {
  /// Creates the outcome.
  const CheckoutSucceeded(super.sessionId, this.session);

  /// Final session.
  final CheckoutSession session;
}

/// The payment failed; [reason] is the provider-neutral failure code
/// (see `PaymentMessages` for user-facing texts), when known.
final class CheckoutFailed extends CheckoutOutcome {
  /// Creates the outcome.
  const CheckoutFailed(super.sessionId, {this.reason, this.session});

  /// Failure code, e.g. `insufficient_funds`.
  final String? reason;

  /// Final session, when it could be read.
  final CheckoutSession? session;
}

/// The customer closed the payment page before finishing.
final class CheckoutCanceledByUser extends CheckoutOutcome {
  /// Creates the outcome.
  const CheckoutCanceledByUser(super.sessionId);
}

/// The result is not known yet (the bank or provider is still processing,
/// or the backend could not be reached). Check again later, e.g. with
/// `TrCheckout.resumePending`.
final class CheckoutPending extends CheckoutOutcome {
  /// Creates the outcome.
  const CheckoutPending(super.sessionId, {this.session});

  /// Last known session, when it could be read.
  final CheckoutSession? session;
}
