import 'dart:convert';

import 'package:test/test.dart';
import 'package:tr_payment_hub/src/providers/paytr/paytr_auth.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

const _config = PayTRConfig(
  merchantId: '123456',
  apiKey: 'test-merchant-key',
  secretKey: 'test-merchant-salt',
  successUrl: 'https://example.com/success',
  failUrl: 'https://example.com/fail',
  callbackUrl: 'https://example.com/callback',
);

final _auth = PayTRAuth(
  merchantId: '123456',
  merchantKey: 'test-merchant-key',
  merchantSalt: 'test-merchant-salt',
);

CheckoutRequest _checkout({int maxInstallment = 0}) => CheckoutRequest(
  orderId: 'ORDER-42',
  total: const Money.minor(8450, Currency.tryLira),
  buyer: const BuyerInfo(
    id: 'B1',
    name: 'Ada',
    surname: 'Yılmaz',
    email: 'ada@example.com',
    phone: '+905551112233',
    ip: '85.34.78.112',
    city: 'Istanbul',
    country: 'Turkey',
    address: 'Caferağa Mah. Moda Cad. No:1 Kadıköy',
  ),
  basketItems: const [
    BasketItem(
      id: 'I1',
      name: 'Kitap',
      category: 'Books',
      unitPrice: Money.minor(1800, Currency.tryLira),
      itemType: ItemType.physical,
    ),
    BasketItem(
      id: 'I2',
      name: 'Kalem',
      category: 'Office',
      unitPrice: Money.minor(3325, Currency.tryLira),
      itemType: ItemType.physical,
      quantity: 2,
    ),
  ],
  maxInstallment: maxInstallment,
);

void main() {
  late _ScriptedClient client;
  late PayTRProvider provider;

  setUp(() async {
    client = _ScriptedClient();
    provider = PayTRProvider(networkClient: client);
    await provider.initialize(_config);
  });

  tearDown(() => provider.dispose());

  group('createHostedCheckout', () {
    test('returns the iFrame URL and signs the posted fields', () async {
      client.responses['/odeme/api/get-token'] =
          '{"status":"success","token":"tok123"}';
      final before = DateTime.now().toUtc();
      final session = await provider.createHostedCheckout(_checkout());

      expect(session.url, 'https://www.paytr.com/odeme/guvenli/tok123');
      expect(session.token, 'tok123');
      expect(session.transactionId, 'ORDER42');
      expect(session.provider, ProviderType.paytr);
      expect(
        session.expiresAt!.difference(before).inMinutes,
        inInclusiveRange(29, 30),
      );

      final f = client.fields['/odeme/api/get-token']!;
      expect(f['payment_amount'], '8450');
      expect(f['merchant_oid'], 'ORDER42');
      expect(
        utf8.decode(base64.decode(f['user_basket']!)),
        '[["Kitap","18.00",1],["Kalem","33.25",2]]',
      );
      expect(f['no_installment'], '0');
      expect(f['max_installment'], '0');
      expect(
        f['paytr_token'],
        _auth.generateIframeToken(
          userIp: f['user_ip']!,
          merchantOid: f['merchant_oid']!,
          email: f['email']!,
          paymentAmount: f['payment_amount']!,
          userBasket: f['user_basket']!,
          noInstallment: f['no_installment']!,
          maxInstallment: f['max_installment']!,
          currency: f['currency']!,
          testMode: f['test_mode']!,
        ),
      );
    });

    test('maxInstallment 1 disables installments', () async {
      client.responses['/odeme/api/get-token'] =
          '{"status":"success","token":"t"}';
      await provider.createHostedCheckout(_checkout(maxInstallment: 1));
      final f = client.fields['/odeme/api/get-token']!;
      expect(f['no_installment'], '1');
      expect(f['max_installment'], '0');
    });

    test('a basket that does not add up is rejected before any call', () {
      final bad = CheckoutRequest(
        orderId: 'O1',
        total: const Money.minor(100, Currency.tryLira),
        buyer: _checkout().buyer,
        basketItems: _checkout().basketItems,
      );
      expect(
        () => provider.createHostedCheckout(bad),
        throwsA(isA<ValidationException>()),
      );
      expect(client.fields, isEmpty);
    });

    test('a token error throws a provider exception', () async {
      client.responses['/odeme/api/get-token'] =
          '{"status":"failed","reason":"merchant_oid hatali"}';
      await expectLater(
        provider.createHostedCheckout(_checkout()),
        throwsA(isA<PaymentException>()),
      );
    });
  });

  test('Direct API token is computed from the posted values', () async {
    client.responses['/odeme'] = '{"status":"success"}';
    final request = FakePaymentRequest.simple();
    // ignore: experimental_member_use
    await provider.createPayment(request);
    final f = client.fields['/odeme']!;
    expect(f['payment_amount'], request.effectivePaidTotal.toDecimalString());
    expect(() => jsonDecode(f['user_basket']!), returnsNormally);
    expect(
      f['paytr_token'],
      _auth.generatePaymentToken(
        userIp: f['user_ip']!,
        merchantOid: f['merchant_oid']!,
        email: f['email']!,
        paymentAmount: f['payment_amount']!,
        paymentType: f['payment_type']!,
        installmentCount: f['installment_count']!,
        currency: f['currency']!,
        testMode: f['test_mode']!,
        non3d: f['non_3d']!,
      ),
    );
  });

  group('queries', () {
    test('BIN lookup', () async {
      client.responses['/odeme/api/bin-detail'] = jsonEncode({
        'status': 'success',
        'cardType': 'credit',
        'businessCard': 'n',
        'bank': 'Yapı Kredi',
        'brand': 'world',
        'schema': 'VISA',
        'bankCode': '0067',
        'allow_non3d': 'N',
      });
      final info = await provider.getBinInfo('45437500');
      expect(info.cardAssociation, CardAssociation.visa);
      expect(info.cardType, CardType.creditCard);
      expect(info.bankName, 'Yapı Kredi');
      expect(info.bankCode, 67);
      expect(info.allowsNonThreeDs, isFalse);
      expect(
        client.fields['/odeme/api/bin-detail']!['paytr_token'],
        _auth.generateBinToken(binNumber: '45437500'),
      );
      expect(
        () => provider.getBinInfo('12ab'),
        throwsA(isA<ValidationException>()),
      );
    });

    test('installment errors are thrown, not replaced by defaults', () async {
      client.responses['/odeme/taksit-oranlari'] =
          '{"status":"error","err_msg":"Zorunlu alan degeri gecersiz"}';
      await expectLater(
        provider.getInstallments(binNumber: '545616', amount: 100),
        throwsA(isA<PaymentException>()),
      );
    });

    test('status: 004 is unknown, other errors throw', () async {
      client.responses['/odeme/durum-sorgu'] =
          '{"status":"error","err_no":"004",'
          '"err_msg":"merchant_oid ile basarili odeme bulunamadi"}';
      expect(await provider.getPaymentStatus('O1'), PaymentStatus.unknown);

      client.responses['/odeme/durum-sorgu'] =
          '{"status":"error","err_no":"001","err_msg":"paytr_token hatali"}';
      await expectLater(
        provider.getPaymentStatus('O1'),
        throwsA(isA<PaymentException>()),
      );
    });

    test('refund sends an alphanumeric reference_no', () async {
      client.responses['/odeme/iade'] =
          '{"status":"success","merchant_oid":"O1","return_amount":"10.25"}';
      final result = await provider.refund(
        const RefundRequest(
          transactionId: 'O1',
          total: Money.minor(1025, Currency.tryLira),
          idempotencyKey: 'ref-1_x',
        ),
      );
      expect(result.isSuccess, isTrue);
      expect(result.refundedAmount, 10.25);
      expect(client.fields['/odeme/iade']!['reference_no'], 'ref1x');
    });
  });

  group('Card Storage API (CAPI)', () {
    test('lists cards', () async {
      client.responses['/odeme/capi/list'] = jsonEncode([
        {
          'ctoken': 'c1',
          'last_4': '0008',
          'month': '12',
          'year': '30',
          'c_bank': 'Akbank',
          'c_brand': 'axess',
          'schema': 'MASTERCARD',
          'require_cvv': '0',
        },
      ]);
      final cards = await provider.getSavedCards('u1');
      expect(cards.single.cardToken, 'c1');
      expect(cards.single.cardUserKey, 'u1');
      expect(cards.single.lastFourDigits, '0008');
      expect(cards.single.cardAssociation, CardAssociation.masterCard);
      expect(
        client.fields['/odeme/capi/list']!['paytr_token'],
        _auth.generateCapiListToken(utoken: 'u1'),
      );
    });

    test('an empty object means no cards; an error throws', () async {
      client.responses['/odeme/capi/list'] = '{}';
      expect(await provider.getSavedCards('u1'), isEmpty);
      client.responses['/odeme/capi/list'] =
          '{"status":"error","err_msg":"CAPI yetkisi yok"}';
      await expectLater(
        provider.getSavedCards('u1'),
        throwsA(isA<PaymentException>()),
      );
    });

    test('deletes a card with ctoken + utoken token', () async {
      client.responses['/odeme/capi/delete'] = '{"status":"success"}';
      expect(
        await provider.deleteSavedCard(cardToken: 'c1', cardUserKey: 'u1'),
        isTrue,
      );
      expect(
        client.fields['/odeme/capi/delete']!['paytr_token'],
        _auth.generateCapiDeleteToken(ctoken: 'c1', utoken: 'u1'),
      );
      expect(
        () => provider.deleteSavedCard(cardToken: 'c1'),
        throwsA(isA<ValidationException>()),
      );
    });
  });
}

class _ScriptedClient implements NetworkClient {
  final responses = <String, String>{};
  final fields = <String, Map<String, String>>{};

  @override
  Future<NetworkResponse> postForm(
    String url, {
    Map<String, String>? headers,
    Map<String, String>? fields,
    Duration? timeout,
  }) async {
    final path = Uri.parse(url).path;
    this.fields[path] = fields ?? {};
    final body = responses[path];
    if (body == null) throw StateError('no scripted response for $path');
    return NetworkResponse.success(body);
  }

  @override
  Future<NetworkResponse> get(
    String url, {
    Map<String, String>? headers,
    Duration? timeout,
  }) => throw UnimplementedError();

  @override
  Future<NetworkResponse> post(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) => throw UnimplementedError();

  @override
  Future<NetworkResponse> put(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) => throw UnimplementedError();

  @override
  Future<NetworkResponse> delete(
    String url, {
    Map<String, String>? headers,
    dynamic body,
    Duration? timeout,
  }) => throw UnimplementedError();

  @override
  void dispose() {}
}
