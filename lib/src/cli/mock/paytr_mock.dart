import 'dart:convert';

import 'package:shelf/shelf.dart';

import '../../core/enums.dart';
import '../../core/models/money.dart';
import '../../providers/paytr/paytr_auth.dart';
import '../../providers/paytr/paytr_endpoints.dart';
import '../../providers/paytr/paytr_mapper.dart';
import 'mock_server.dart';

/// PayTR part of `trph mock`.
///
/// Tokens are checked with the documented formulas (iFrame:
/// https://dev.paytr.com/iframe-api/iframe-api-1-adim, status:
/// https://dev.paytr.com/durum-sorgu, refund: https://dev.paytr.com/iade-api)
/// and notifications carry the documented hash
/// (https://dev.paytr.com/iframe-api/iframe-api-2-adim).
class PayTRMock {
  /// Creates the emulation for [server].
  PayTRMock(this.server);

  /// Owning emulator.
  final MockProviderServer server;

  PayTRAuth get _auth => PayTRAuth(
    merchantId: server.credentials.paytrMerchantId,
    merchantKey: server.credentials.paytrMerchantKey,
    merchantSalt: server.credentials.paytrMerchantSalt,
  );

  /// Handles [request] when it is a PayTR endpoint, otherwise `null`.
  Future<Response?> handle(Request request, String path) async {
    if (request.method == 'GET' && path.startsWith('/odeme/guvenli/')) {
      final token = path.substring('/odeme/guvenli/'.length);
      final payment = _byToken(token);
      if (payment == null) return Response.notFound('Unknown token');
      return Response.seeOther(
        server.baseUrl.replace(
          path: '/mock/checkout',
          queryParameters: {'token': token},
        ),
      );
    }
    if (request.method != 'POST') return null;
    if (path != PayTREndpoints.iframeToken &&
        path != PayTREndpoints.statusQuery &&
        path != PayTREndpoints.refund) {
      return null;
    }
    final fields = Uri.splitQueryString(await request.readAsString());
    if (fields['merchant_id'] != server.credentials.paytrMerchantId) {
      return _error('Invalid merchant_id (trph mock)');
    }
    return switch (path) {
      PayTREndpoints.iframeToken => _token(fields),
      PayTREndpoints.statusQuery => _status(fields),
      _ => _refund(fields),
    };
  }

  Response _token(Map<String, String> f) {
    String v(String key) => f[key] ?? '';
    final expected = _auth.generateIframeToken(
      userIp: v('user_ip'),
      merchantOid: v('merchant_oid'),
      email: v('email'),
      paymentAmount: v('payment_amount'),
      userBasket: v('user_basket'),
      noInstallment: v('no_installment'),
      maxInstallment: v('max_installment'),
      currency: v('currency'),
      testMode: v('test_mode'),
    );
    if (v('paytr_token') != expected) {
      return _json({'status': 'failed', 'reason': 'paytr_token is invalid'});
    }
    final kurus = int.tryParse(v('payment_amount'));
    if (kurus == null || kurus <= 0) {
      return _json({'status': 'failed', 'reason': 'payment_amount is invalid'});
    }
    final payment = MockPayment(
      provider: ProviderType.paytr,
      token: server.randomId(40),
      amount: Money.minor(kurus, PayTRMapper.currencyFromCode(v('currency'))),
      merchantOid: v('merchant_oid'),
      okUrl: f['merchant_ok_url'],
      failUrl: f['merchant_fail_url'],
    );
    server.payments[payment.token] = payment;
    return _json({'status': 'success', 'token': payment.token});
  }

  Response _status(Map<String, String> f) {
    final oid = f['merchant_oid'] ?? '';
    if (f['paytr_token'] != _auth.generateStatusToken(merchantOid: oid)) {
      return _error('paytr_token is invalid (trph mock)');
    }
    final payment = _byOid(oid);
    if (payment != null && payment.timeoutsLeft > 0) {
      payment.timeoutsLeft--;
      return Response(504, body: 'Gateway timeout (trph mock)');
    }
    if (payment == null || payment.state != MockPaymentState.succeeded) {
      // No successful payment for this order.
      return _json({
        'status': 'error',
        'err_no': '004',
        'err_msg': 'No successful payment for merchant_oid (trph mock)',
      });
    }
    return _json({
      'status': 'success',
      'payment_amount': payment.amount.toDecimalString(),
      'payment_total': payment.amount.toDecimalString(),
      'currency': 'TL',
      if (payment.refunded.minor > 0)
        'returns': [
          {'return_amount': payment.refunded.toDecimalString()},
        ],
    });
  }

  Response _refund(Map<String, String> f) {
    final oid = f['merchant_oid'] ?? '';
    final amountText = f['return_amount'] ?? '';
    final expected = _auth.generateRefundToken(
      merchantOid: oid,
      returnAmount: amountText,
    );
    if (f['paytr_token'] != expected) {
      return _error('paytr_token is invalid (trph mock)');
    }
    final payment = _byOid(oid);
    if (payment == null || payment.state != MockPaymentState.succeeded) {
      return _error('No successful payment for merchant_oid (trph mock)');
    }
    final amount = Money.parse(amountText, payment.amount.currency);
    if (amount > payment.amount - payment.refunded) {
      return _error('return_amount exceeds the payment (trph mock)');
    }
    payment.refunded = payment.refunded + amount;
    return _json({
      'status': 'success',
      'is_test': 1,
      'merchant_oid': oid,
      'return_amount': amountText,
    });
  }

  /// Completes [payment] with [outcome], posts the notification(s) to
  /// [MockProviderServer.paytrCallbackUrl] and redirects the browser to the
  /// merchant's ok/fail URL.
  Future<Response> complete(MockPayment payment, MockScenario outcome) async {
    var reasonCode = '';
    var reasonMessage = '';
    switch (outcome) {
      case MockScenario.insufficientFunds:
        payment.state = MockPaymentState.failed;
        reasonCode = '0';
        reasonMessage = 'Yetersiz bakiye (trph mock)';
      case MockScenario.threeDsFail:
        payment.state = MockPaymentState.failed;
        reasonCode = '2';
        reasonMessage = '3D Secure doğrulaması başarısız (trph mock)';
      default:
        payment.state = MockPaymentState.succeeded;
    }
    final paid = payment.state == MockPaymentState.succeeded;
    final url = server.paytrCallbackUrl;

    if (server.scenario == MockScenario.timeout) {
      payment.timeoutsLeft = 1;
      server.log?.call('paytr ${payment.merchantOid}: notification withheld');
    } else if (url == null) {
      server.log?.call('paytr: no --paytr-callback-url, notification skipped');
    } else {
      await _notify(url, payment, paid, reasonCode, reasonMessage);
      if (server.scenario == MockScenario.duplicateCallback) {
        await _notify(url, payment, paid, reasonCode, reasonMessage);
      }
      if (server.scenario == MockScenario.outOfOrder && paid) {
        // A stale notification of an earlier failed attempt arrives last.
        await _notify(url, payment, false, '2', 'Stale attempt (trph mock)');
      }
    }

    final target = paid ? payment.okUrl : payment.failUrl;
    return target != null && target.isNotEmpty
        ? Response.seeOther(target)
        : Response.ok(paid ? 'Payment succeeded.' : 'Payment failed.');
  }

  Future<void> _notify(
    Uri url,
    MockPayment payment,
    bool paid,
    String reasonCode,
    String reasonMessage,
  ) async {
    final status = paid ? 'success' : 'failed';
    final total = '${payment.amount.minor}';
    final response = await server.postForm(url, {
      'merchant_oid': payment.merchantOid,
      'status': status,
      'total_amount': total,
      'payment_amount': total,
      'hash': _auth.calculateCallbackHash(
        merchantOid: payment.merchantOid,
        status: status,
        totalAmount: total,
      ),
      if (!paid) 'failed_reason_code': reasonCode,
      if (!paid) 'failed_reason_msg': reasonMessage,
      'test_mode': '1',
      'payment_type': 'card',
      'currency': 'TL',
      'installment_count': '1',
    });
    if (response.body != 'OK') {
      server.log?.call(
        'paytr notification answered ${response.statusCode} '
        '"${response.body}" instead of "OK" (PayTR would retry)',
      );
    }
  }

  MockPayment? _byToken(String token) {
    final p = server.payments[token];
    return p?.provider == ProviderType.paytr ? p : null;
  }

  MockPayment? _byOid(String oid) {
    for (final p in server.payments.values) {
      if (p.provider == ProviderType.paytr && p.merchantOid == oid) return p;
    }
    return null;
  }

  Response _error(String message) =>
      _json({'status': 'error', 'err_no': '001', 'err_msg': message});

  Response _json(Map<String, dynamic> body) => Response.ok(
    jsonEncode(body),
    headers: {'content-type': 'application/json'},
  );
}
