import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';

import '../../core/enums.dart';
import '../../core/models/money.dart';
import '../../providers/iyzico/iyzico_auth.dart';
import '../../providers/iyzico/iyzico_endpoints.dart';
import '../../providers/iyzico/iyzico_mapper.dart';
import 'mock_server.dart';

/// iyzico part of `trph mock`.
///
/// Requests must carry a valid `IYZWSv2` authorization header
/// (`hex(HMAC_SHA256(secretKey, randomKey + uriPath + body))`,
/// https://docs.iyzico.com/en/getting-started/preliminaries/authentication/hmacsha256-auth).
/// Responses are signed like iyzico signs them
/// (https://docs.iyzico.com/en/advanced/response-signature-validation).
class IyzicoMock {
  /// Creates the emulation for [server].
  IyzicoMock(this.server);

  /// Owning emulator.
  final MockProviderServer server;

  IyzicoAuth get _auth => IyzicoAuth(
    apiKey: server.credentials.iyzicoApiKey,
    secretKey: server.credentials.iyzicoSecretKey,
  );

  /// Handles [request] when it is an iyzico endpoint, otherwise `null`.
  Future<Response?> handle(Request request, String path) async {
    if (request.method != 'POST' && request.method != 'DELETE') return null;
    final known = {
      IyzicoEndpoints.checkoutFormInit,
      IyzicoEndpoints.checkoutFormRetrieve,
      IyzicoEndpoints.paymentDetail,
      IyzicoEndpoints.refundV2,
      IyzicoEndpoints.cancel,
    };
    if (!known.contains(path)) return null;

    final raw = await request.readAsString();
    if (!_authorized(request.headers['authorization'], path, raw)) {
      return _json({
        'status': 'failure',
        'errorCode': '1000',
        'errorMessage': 'Invalid signature (trph mock)',
      });
    }
    final body = jsonDecode(raw) as Map<String, dynamic>;
    return switch (path) {
      IyzicoEndpoints.checkoutFormInit => _initialize(body),
      IyzicoEndpoints.checkoutFormRetrieve => _retrieve(body),
      IyzicoEndpoints.paymentDetail => _detail(body),
      IyzicoEndpoints.refundV2 => _refund(body),
      _ => _cancel(body),
    };
  }

  bool _authorized(String? header, String path, String body) {
    const prefix = 'IYZWSv2 ';
    if (header == null || !header.startsWith(prefix)) return false;
    final String decoded;
    try {
      decoded = utf8.decode(base64.decode(header.substring(prefix.length)));
    } on FormatException {
      return false;
    }
    final parts = <String, String>{
      for (final part in decoded.split('&'))
        if (part.contains(':'))
          part.substring(0, part.indexOf(':')): part.substring(
            part.indexOf(':') + 1,
          ),
    };
    if (parts['apiKey'] != server.credentials.iyzicoApiKey) return false;
    final expected = Hmac(
      sha256,
      utf8.encode(server.credentials.iyzicoSecretKey),
    ).convert(utf8.encode('${parts['randomKey']}$path$body')).toString();
    return parts['signature'] == expected;
  }

  Response _initialize(Map<String, dynamic> body) {
    final currency = _currency(body['currency']?.toString());
    final payment = MockPayment(
      provider: ProviderType.iyzico,
      token: server.randomId(32),
      amount: Money.parse('${body['paidPrice']}', currency),
      conversationId: '${body['conversationId'] ?? ''}',
      basketId: '${body['basketId'] ?? ''}',
      callbackUrl: body['callbackUrl']?.toString(),
    );
    server.payments[payment.token] = payment;
    return _signed({
      'status': 'success',
      'locale': body['locale'] ?? 'tr',
      'systemTime': DateTime.now().millisecondsSinceEpoch,
      'conversationId': body['conversationId'],
      'token': payment.token,
      'tokenExpireTime': 1800,
      'paymentPageUrl': server.baseUrl
          .replace(
            path: '/mock/checkout',
            queryParameters: {'token': payment.token},
          )
          .toString(),
    }, IyzicoMapper.checkoutInitSignatureParams);
  }

  Response _retrieve(Map<String, dynamic> body) {
    final payment = server.payments['${body['token']}'];
    if (payment == null || payment.provider != ProviderType.iyzico) {
      return _failure('5000', 'Unknown token (trph mock)');
    }
    if (payment.timeoutsLeft > 0) {
      payment.timeoutsLeft--;
      return Response(504, body: 'Gateway timeout (trph mock)');
    }
    if (payment.state == MockPaymentState.pending) {
      return _failure('5000', 'Payment not completed yet (trph mock)');
    }
    final fields = {..._paymentFields(payment, body), 'token': payment.token};
    const params = IyzicoMapper.checkoutRetrieveSignatureParams;
    return switch (payment.tamper) {
      MockTamper.none => _signed(fields, params),
      MockTamper.missingSignature => _json(fields),
      MockTamper.badSignature => _json({...fields, 'signature': '0' * 64}),
      MockTamper.wrongAmount => _signed({
        ...fields,
        'price': 1.0,
        'paidPrice': 1.0,
      }, params),
      MockTamper.foreignSignature => _json({
        ...fields,
        'signature': IyzicoAuth(
          apiKey: 'another-merchant',
          secretKey: 'another-merchant-secret-key',
        ).calculateResponseSignature(params(fields)),
      }),
    };
  }

  Response _detail(Map<String, dynamic> body) {
    final payment = _byPaymentId('${body['paymentId']}');
    if (payment == null) return _failure('5000', 'Unknown payment (trph mock)');
    if (payment.timeoutsLeft > 0) {
      payment.timeoutsLeft--;
      return Response(504, body: 'Gateway timeout (trph mock)');
    }
    return _signed(
      _paymentFields(payment, body),
      IyzicoMapper.paymentSignatureParams,
    );
  }

  Response _refund(Map<String, dynamic> body) {
    final payment = _byPaymentId('${body['paymentId']}');
    if (payment == null || payment.state != MockPaymentState.succeeded) {
      return _failure('5000', 'Unknown payment (trph mock)');
    }
    final amount = Money.parse('${body['price']}', payment.amount.currency);
    if (amount > payment.amount - payment.refunded) {
      return _failure('5000', 'Refund exceeds the payment (trph mock)');
    }
    payment.refunded = payment.refunded + amount;
    return _signed({
      'status': 'success',
      'locale': body['locale'] ?? 'tr',
      'conversationId': body['conversationId'],
      'paymentId': payment.paymentId,
      'price': amount.toDouble(),
      'currency': _currencyCode(payment.amount.currency),
    }, IyzicoMapper.refundSignatureParams);
  }

  Response _cancel(Map<String, dynamic> body) {
    final payment = _byPaymentId('${body['paymentId']}');
    if (payment == null || payment.state != MockPaymentState.succeeded) {
      return _failure('5000', 'Unknown payment (trph mock)');
    }
    payment.refunded = payment.amount;
    return _json({
      'status': 'success',
      'conversationId': body['conversationId'],
      'paymentId': payment.paymentId,
      'price': payment.amount.toDouble(),
      'currency': _currencyCode(payment.amount.currency),
    });
  }

  /// Completes [payment] with [outcome] and delivers the callback, then
  /// sends the browser where the merchant's callback endpoint sends it.
  Future<Response> complete(MockPayment payment, MockScenario outcome) async {
    switch (outcome) {
      case MockScenario.insufficientFunds:
        payment
          ..state = MockPaymentState.failed
          ..errorCode = '10051'
          ..errorMessage = 'Kart limiti yetersiz, yetersiz bakiye';
      case MockScenario.threeDsFail:
        payment
          ..state = MockPaymentState.failed
          ..errorMessage = '3D Secure authentication failed (trph mock)';
      default:
        payment.state = MockPaymentState.succeeded;
    }
    payment.paymentId = server.randomDigits(8);
    if (server.scenario == MockScenario.timeout) payment.timeoutsLeft = 1;

    final callbackUrl = payment.callbackUrl;
    if (callbackUrl == null) {
      return Response.ok('Completed; no callbackUrl was given.');
    }
    final times =
        server.scenario == MockScenario.duplicateCallback ||
            server.scenario == MockScenario.outOfOrder
        ? 2
        : 1;
    String? location;
    for (var i = 0; i < times; i++) {
      // iyzico posts the token to the merchant callbackUrl through the
      // customer's browser.
      final response = await server.postForm(Uri.parse(callbackUrl), {
        'token': payment.token,
      });
      server.log?.call('iyzico callback -> ${response.statusCode}');
      location ??= response.headers['location'];
    }
    return location != null
        ? Response.seeOther(location)
        : Response.ok('Callback delivered.');
  }

  Map<String, dynamic> _paymentFields(
    MockPayment payment,
    Map<String, dynamic> request,
  ) {
    final paid = payment.state == MockPaymentState.succeeded;
    return {
      'status': 'success',
      'locale': request['locale'] ?? 'tr',
      'conversationId': request['conversationId'],
      'paymentStatus': paid ? 'SUCCESS' : 'FAILURE',
      'paymentId': payment.paymentId,
      'fraudStatus': 1,
      'price': payment.amount.toDouble(),
      'paidPrice': payment.amount.toDouble(),
      'currency': _currencyCode(payment.amount.currency),
      'installment': 1,
      'basketId': payment.basketId,
      if (!paid && payment.errorCode != null) 'errorCode': payment.errorCode,
      if (!paid) 'errorMessage': payment.errorMessage,
    };
  }

  MockPayment? _byPaymentId(String id) {
    for (final p in server.payments.values) {
      if (p.provider == ProviderType.iyzico && p.paymentId == id) return p;
    }
    return null;
  }

  Response _signed(
    Map<String, dynamic> body,
    List<String> Function(Map<String, dynamic>) params,
  ) => _json({
    ...body,
    'signature': _auth.calculateResponseSignature(params(body)),
  });

  Response _failure(String code, String message) =>
      _json({'status': 'failure', 'errorCode': code, 'errorMessage': message});

  Response _json(Map<String, dynamic> body) => Response.ok(
    jsonEncode(body),
    headers: {'content-type': 'application/json'},
  );

  static Currency _currency(String? code) => switch (code) {
    'USD' => Currency.usd,
    'EUR' => Currency.eur,
    'GBP' => Currency.gbp,
    _ => Currency.tryLira,
  };

  static String _currencyCode(Currency currency) => switch (currency) {
    Currency.usd => 'USD',
    Currency.eur => 'EUR',
    Currency.gbp => 'GBP',
    Currency.tryLira => 'TRY',
  };
}
