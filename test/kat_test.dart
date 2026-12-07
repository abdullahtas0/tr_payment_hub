// Known-answer tests for every provider hash/signature formula.
//
// Fixture schema (test/fixtures/kat/*.json, `vectors`):
//   {provider, operation, input, expected, source, kind: "doc"|"derived"}
// "doc" vectors are copied from the provider documentation; "derived"
// vectors were computed with an independent implementation of the
// documented formula. Sources are listed in docs/provider-sources.md.
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tr_payment_hub/src/providers/iyzico/iyzico_auth.dart';
import 'package:tr_payment_hub/src/providers/paytr/paytr_auth.dart';
import 'package:tr_payment_hub/src/providers/sipay/sipay_auth.dart';

List<Map<String, dynamic>> _vectors(String provider) {
  final json =
      jsonDecode(File('test/fixtures/kat/$provider.json').readAsStringSync())
          as Map<String, dynamic>;
  return (json['vectors'] as List).cast<Map<String, dynamic>>();
}

PayTRAuth _paytr(Map<String, dynamic> i) => PayTRAuth(
  merchantId: i['merchant_id'] as String,
  merchantKey: i['merchant_key'] as String,
  merchantSalt: i['merchant_salt'] as String,
);

String _paytrCompute(String op, Map<String, dynamic> i) {
  final auth = _paytr(i);
  String s(String k) => i[k] as String;
  return switch (op) {
    'callback_hash' => auth.calculateCallbackHash(
      merchantOid: s('merchant_oid'),
      status: s('status'),
      totalAmount: s('total_amount'),
    ),
    'iframe_token' => auth.generateIframeToken(
      userIp: s('user_ip'),
      merchantOid: s('merchant_oid'),
      email: s('email'),
      paymentAmount: s('payment_amount'),
      userBasket: s('user_basket'),
      noInstallment: s('no_installment'),
      maxInstallment: s('max_installment'),
      currency: s('currency'),
      testMode: s('test_mode'),
    ),
    'direct_token' => auth.generatePaymentToken(
      userIp: s('user_ip'),
      merchantOid: s('merchant_oid'),
      email: s('email'),
      paymentAmount: s('payment_amount'),
      paymentType: s('payment_type'),
      installmentCount: s('installment_count'),
      currency: s('currency'),
      testMode: s('test_mode'),
      non3d: s('non_3d'),
    ),
    'status_token' => auth.generateStatusToken(merchantOid: s('merchant_oid')),
    'refund_token' => auth.generateRefundToken(
      merchantOid: s('merchant_oid'),
      returnAmount: s('return_amount'),
    ),
    'bin_token' => auth.generateBinToken(binNumber: s('bin_number')),
    'capi_list_token' => auth.generateCapiListToken(utoken: s('utoken')),
    'capi_delete_token' => auth.generateCapiDeleteToken(
      ctoken: s('ctoken'),
      utoken: s('utoken'),
    ),
    'installment_token' => auth.generateInstallmentToken(
      requestId: s('request_id'),
    ),
    _ => throw UnsupportedError('unknown PayTR operation $op'),
  };
}

String _iyzicoCompute(String op, Map<String, dynamic> i) {
  final auth = IyzicoAuth(
    apiKey: (i['api_key'] as String?) ?? 'unused',
    secretKey: i['secret_key'] as String,
  );
  String s(String k) => i[k] as String;
  return switch (op) {
    'response_signature' => auth.calculateResponseSignature(
      (i['params'] as List).cast<String>(),
    ),
    'callback_signature' => auth.calculateResponseSignature([
      s('conversationData'),
      s('conversationId'),
      s('mdStatus'),
      s('paymentId'),
      s('status'),
    ]),
    'auth_header_v2' => auth.generateAuthorizationHeader(
      s('uri_path'),
      s('body'),
      randomKey: s('random_key'),
    ),
    'webhook_signature_v3' => auth.calculateWebhookSignatureV3(
      iyziEventType: s('iyziEventType'),
      paymentId: (i['paymentId'] ?? i['iyziPaymentId']) as String,
      paymentConversationId: s('paymentConversationId'),
      status: s('status'),
      token: i['token'] as String?,
    ),
    _ => throw UnsupportedError('unknown iyzico operation $op'),
  };
}

String _sipayCompute(String op, Map<String, dynamic> i) => switch (op) {
  'callback_hash_v2' =>
    SipayAuth(
      appKey: 'unused',
      appSecret: i['app_secret'] as String,
      merchantKey: 'unused',
    ).calculateCallbackHash(
      paymentStatus: i['payment_status'] as String,
      total: i['total'] as String,
      invoiceId: i['invoice_id'] as String,
      orderId: i['order_id'] as String,
      currencyCode: i['currency_code'] as String,
    ),
  _ => throw UnsupportedError('unknown Sipay operation $op'),
};

void main() {
  final computers = {
    'paytr': _paytrCompute,
    'iyzico': _iyzicoCompute,
    'sipay': _sipayCompute,
  };

  for (final MapEntry(key: provider, value: compute) in computers.entries) {
    group('$provider KAT', () {
      final vectors = _vectors(provider);
      for (final (index, v) in vectors.indexed) {
        test('${v['operation']} #$index (${v['kind']})', () {
          expect(v['provider'], provider);
          expect(v['source'], startsWith('https://'));
          expect(['doc', 'derived'], contains(v['kind']));
          expect(
            compute(
              v['operation'] as String,
              v['input'] as Map<String, dynamic>,
            ),
            v['expected'],
          );
        });
      }
    });
  }

  test('iyzico and PayTR have at least 4 vectors each', () {
    expect(_vectors('iyzico').length, greaterThanOrEqualTo(4));
    expect(_vectors('paytr').length, greaterThanOrEqualTo(4));
  });

  test('a changed input changes the PayTR token', () {
    final v = _vectors(
      'paytr',
    ).firstWhere((v) => v['operation'] == 'bin_token');
    final input = Map<String, dynamic>.of(v['input'] as Map<String, dynamic>)
      ..['bin_number'] = '45437501';
    expect(_paytrCompute('bin_token', input), isNot(v['expected']));
  });
}
