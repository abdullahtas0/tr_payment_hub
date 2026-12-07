/// Merchant backend for the TR Payment Hub checkout protocol v1.
///
/// ```dart
/// import 'package:shelf/shelf_io.dart' as io;
/// import 'package:tr_payment_hub/server.dart';
///
/// final server = TrPaymentServer(
///   providers: {ProviderType.paytr: paytr},
///   orderLookup: (id) => orders.find(id),
///   publicBaseUrl: Uri.parse('https://api.shop.test/pay/'),
///   webhooks: HttpWebhookSender(url: webhookUrl, secret: secret),
/// );
/// await io.serve(trphHandler(server), 'localhost', 8080);
/// ```
library;

import 'dart:async';
import 'dart:convert';

import 'package:shelf/shelf.dart';

import 'src/core/enums.dart';
import 'src/protocol/checkout_session.dart';
import 'src/server/tr_payment_server.dart';

export 'src/protocol/checkout_session.dart';
export 'src/protocol/next_action.dart';
export 'src/protocol/webhook_event.dart';
export 'src/server/session_store.dart';
export 'src/server/tr_payment_server.dart';

/// Decides whether a client request (everything except provider callbacks)
/// may proceed, e.g. by checking your session cookie or bearer token.
typedef TrphAuthorizer = FutureOr<bool> Function(Request request);

/// A shelf [Handler] serving the protocol endpoints of [server]:
///
/// * `POST /v1/sessions`
/// * `GET /v1/sessions/{id}`
/// * `POST /v1/sessions/{id}/refunds`
/// * `POST /v1/providers/{provider}/callback`
/// * `GET /v1/capabilities`
///
/// Mount it under the path of `TrPaymentServer.publicBaseUrl`. Refunds
/// should only be allowed for staff; use [authorize] (and [authorizeRefund]
/// for refunds).
Handler trphHandler(
  TrPaymentServer server, {
  TrphAuthorizer? authorize,
  TrphAuthorizer? authorizeRefund,
}) => (request) async {
  final segments = request.url.pathSegments.where((s) => s.isNotEmpty).toList();
  try {
    if (segments.length == 4 &&
        segments[0] == 'v1' &&
        segments[1] == 'providers' &&
        segments[3] == 'callback' &&
        request.method == 'POST') {
      return await _callback(server, request, segments[2]);
    }
    if (authorize != null && !await authorize(request)) {
      return _error(401, 'unauthorized', 'Not allowed');
    }
    switch ((request.method, segments)) {
      case ('POST', ['v1', 'sessions']):
        final body = await _json(request);
        final session = await server.createSession(
          CreateSessionRequest.fromJson(body),
        );
        return _ok(session.toJson());
      case ('GET', ['v1', 'sessions', final id]):
        final session = await server.getSession(id);
        if (session == null) {
          return _error(404, 'session_not_found', 'Unknown id');
        }
        return _ok(session.toJson());
      case ('POST', ['v1', 'sessions', final id, 'refunds']):
        if (authorizeRefund != null && !await authorizeRefund(request)) {
          return _error(403, 'forbidden', 'Refunds are not allowed');
        }
        final body = await _json(request);
        final session = await server.refund(
          id,
          CreateRefundRequest.fromJson(body),
        );
        return _ok(session.toJson());
      case ('GET', ['v1', 'capabilities']):
        return _ok(server.capabilitiesJson());
    }
    return _error(404, 'not_found', 'No such endpoint');
  } on TrServerException catch (e) {
    return Response(
      e.statusCode,
      body: jsonEncode(e.toJson()),
      headers: _jsonHeaders,
    );
  } on FormatException catch (e) {
    return _error(400, 'invalid_json', e.message);
    // Wrong JSON field types surface as TypeError from fromJson.
    // ignore: avoid_catching_errors
  } on TypeError {
    return _error(400, 'invalid_request', 'Missing or invalid fields');
  }
};

Future<Response> _callback(
  TrPaymentServer server,
  Request request,
  String providerName,
) async {
  final provider = ProviderType.values.where((p) => p.name == providerName);
  if (provider.isEmpty) return _error(404, 'not_found', 'Unknown provider');
  final raw = await request.readAsString();
  final fields = Uri.splitQueryString(raw);
  final outcome = await server.handleCallback(provider.single, fields);
  final redirect = outcome.redirectTo;
  if (redirect != null) return Response.seeOther(redirect);
  // PayTR requires the plain text OK.
  return Response.ok('OK', headers: {'content-type': 'text/plain'});
}

const _jsonHeaders = {'content-type': 'application/json'};

Future<Map<String, dynamic>> _json(Request request) async {
  final decoded = jsonDecode(await request.readAsString());
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Expected a JSON object');
  }
  return decoded;
}

Response _ok(Map<String, dynamic> body) =>
    Response.ok(jsonEncode(body), headers: _jsonHeaders);

Response _error(int status, String code, String message) => Response(
  status,
  body: jsonEncode({
    'error': {'code': code, 'message': message},
  }),
  headers: _jsonHeaders,
);
