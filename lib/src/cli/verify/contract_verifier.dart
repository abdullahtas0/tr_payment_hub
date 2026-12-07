import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/enums.dart';
import '../../core/models/basket_item.dart';
import '../../core/models/money.dart';
import '../../core/network/idempotency.dart';
import '../../protocol/checkout_session.dart';
import '../../providers/paytr/paytr_auth.dart';
import '../../testing/fake_data.dart';
import '../mock/mock_server.dart';

/// A contract scenario of `trph verify`.
enum VerifyScenario {
  /// A valid callback must make the session `succeeded`.
  valid('valid callback'),

  /// A callback without signature must not.
  missingSignature('missing signature'),

  /// A callback with a wrong signature must not.
  brokenSignature('broken signature'),

  /// A correctly signed callback for another amount must not.
  tamperedAmount('tampered amount'),

  /// A callback signed by another merchant must not.
  foreignMerchant('foreign merchant'),

  /// A repeated valid callback must leave the session `succeeded`.
  duplicate('duplicate callback'),

  /// A late, stale callback must not undo a final state.
  outOfOrder('out-of-order callbacks');

  const VerifyScenario(this.label);

  /// Output label.
  final String label;
}

/// Result of one scenario.
final class VerifyResult {
  /// Creates a result.
  const VerifyResult(this.scenario, {required this.passed, this.detail = ''});

  /// Scenario.
  final VerifyScenario scenario;

  /// Whether the backend behaved correctly.
  final bool passed;

  /// What was observed.
  final String detail;
}

/// Sends provider callbacks to a protocol v1 backend and checks its
/// sessions (`trph verify`).
///
/// The backend must use [mock] as its provider (`baseUrlOverride` and the
/// emulator's credentials) and accept [orderId] for [amount].
class ContractVerifier {
  /// Creates a verifier.
  ContractVerifier({
    required this.target,
    required this.provider,
    required this.mock,
    required this.orderId,
    required this.amount,
    this.headers = const {},
    http.Client? client,
  }) : _http = client ?? http.Client();

  /// Backend base URL (where `/v1/...` is served).
  final Uri target;

  /// Provider whose callbacks are sent.
  final ProviderType provider;

  /// Provider emulator used by the backend.
  final MockProviderServer mock;

  /// Order the backend knows.
  final String orderId;

  /// Amount of [orderId].
  final Money amount;

  /// Extra request headers (authentication) for `/v1/sessions`.
  final Map<String, String> headers;

  final http.Client _http;

  Uri _url(String path) {
    final base = target.path.endsWith('/')
        ? target
        : target.replace(path: '${target.path}/');
    return base.resolve(path);
  }

  /// Runs [scenarios] in order.
  Future<List<VerifyResult>> run([
    List<VerifyScenario> scenarios = VerifyScenario.values,
  ]) async => [for (final s in scenarios) await _run(s)];

  /// Closes the HTTP client.
  void close() => _http.close();

  Future<VerifyResult> _run(VerifyScenario scenario) async {
    final CheckoutSession session;
    final MockPayment payment;
    try {
      (session, payment) = await _newSession();
    } on Object catch (e) {
      return VerifyResult(
        scenario,
        passed: false,
        detail: 'could not create a session: $e',
      );
    }

    final expectSuccess =
        scenario == VerifyScenario.valid ||
        scenario == VerifyScenario.duplicate ||
        scenario == VerifyScenario.outOfOrder;
    try {
      if (provider == ProviderType.paytr) {
        await _paytr(scenario, payment);
      } else {
        await _iyzico(scenario, payment);
      }
    } on Object catch (e) {
      return VerifyResult(scenario, passed: false, detail: 'callback: $e');
    }

    final status = await _status(session.id);
    final passed = expectSuccess
        ? status == PaymentStatus.succeeded
        : status != PaymentStatus.succeeded;
    return VerifyResult(
      scenario,
      passed: passed,
      detail:
          'session ${status?.name ?? '?'}, expected '
          '${expectSuccess ? 'succeeded' : 'not succeeded'}',
    );
  }

  Future<(CheckoutSession, MockPayment)> _newSession() async {
    final request = CreateSessionRequest(
      orderId: orderId,
      amount: amount,
      buyer: FakeBuyerInfo.standard(),
      basket: [
        BasketItem(
          id: 'trph-verify',
          name: 'trph verify',
          category: 'Test',
          unitPrice: amount,
          itemType: ItemType.virtual,
        ),
      ],
      returnUrl: 'https://trph.invalid/return',
      idempotencyKey: generateUuidV4(),
      providerHint: provider,
    );
    final response = await _http.post(
      _url('v1/sessions'),
      headers: {...headers, 'content-type': 'application/json'},
      body: jsonEncode(request.toJson()),
    );
    if (response.statusCode != 200) {
      throw StateError(
        'POST /v1/sessions answered ${response.statusCode}: ${response.body}',
      );
    }
    final session = CheckoutSession.fromJson(
      jsonDecode(response.body) as Map<String, dynamic>,
    );
    final page = Uri.parse(session.nextAction.url ?? '');
    final token = page.queryParameters['token'] ?? page.pathSegments.last;
    final payment = mock.payments[token];
    if (payment == null) {
      throw StateError(
        'the hosted page ${session.nextAction.url} is not from trph mock; '
        'point the backend at the emulator with baseUrlOverride',
      );
    }
    return (session, payment);
  }

  Future<PaymentStatus?> _status(String id) async {
    final response = await _http.get(
      _url('v1/sessions/${Uri.encodeComponent(id)}'),
      headers: headers,
    );
    if (response.statusCode != 200) return null;
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return PaymentStatus.fromName(json['status'] as String?);
  }

  Future<http.Response> _callback(Map<String, String> fields) =>
      mock.postForm(_url('v1/providers/${provider.name}/callback'), fields);

  // ---------------------------------------------------------------- PayTR

  Future<void> _paytr(VerifyScenario scenario, MockPayment payment) async {
    final c = mock.credentials;
    final own = PayTRAuth(
      merchantId: c.paytrMerchantId,
      merchantKey: c.paytrMerchantKey,
      merchantSalt: c.paytrMerchantSalt,
    );
    Map<String, String> notification({
      String status = 'success',
      int? kurus,
      String? hash,
      PayTRAuth? signer,
    }) {
      final total = '${kurus ?? payment.amount.minor}';
      return {
        'merchant_oid': payment.merchantOid,
        'status': status,
        'total_amount': total,
        'payment_amount': total,
        'hash':
            hash ??
            (signer ?? own).calculateCallbackHash(
              merchantOid: payment.merchantOid,
              status: status,
              totalAmount: total,
            ),
        if (status != 'success') 'failed_reason_code': '2',
        if (status != 'success') 'failed_reason_msg': 'trph verify',
        'test_mode': '1',
        'payment_type': 'card',
        'currency': 'TL',
      };
    }

    payment.state = MockPaymentState.succeeded;
    switch (scenario) {
      case VerifyScenario.valid:
        await _callback(notification());
      case VerifyScenario.missingSignature:
        await _callback(notification()..remove('hash'));
      case VerifyScenario.brokenSignature:
        await _callback(notification(hash: base64.encode(List.filled(32, 7))));
      case VerifyScenario.tamperedAmount:
        await _callback(notification(kurus: 1));
      case VerifyScenario.foreignMerchant:
        await _callback(
          notification(
            signer: PayTRAuth(
              merchantId: c.paytrMerchantId,
              merchantKey: 'another-merchant-key',
              merchantSalt: 'another-merchant-salt',
            ),
          ),
        );
      case VerifyScenario.duplicate:
        await _callback(notification());
        await _callback(notification());
      case VerifyScenario.outOfOrder:
        await _callback(notification());
        await _callback(notification(status: 'failed'));
    }
  }

  // --------------------------------------------------------------- iyzico

  Future<void> _iyzico(VerifyScenario scenario, MockPayment payment) async {
    // iyzico posts only the token; the backend must read the result with a
    // signed retrieve, which the emulator alters per scenario.
    Future<void> post() => _callback({'token': payment.token});

    payment
      ..state = MockPaymentState.succeeded
      ..paymentId = mock.randomDigits(8)
      ..tamper = switch (scenario) {
        VerifyScenario.missingSignature => MockTamper.missingSignature,
        VerifyScenario.brokenSignature => MockTamper.badSignature,
        VerifyScenario.tamperedAmount => MockTamper.wrongAmount,
        VerifyScenario.foreignMerchant => MockTamper.foreignSignature,
        _ => MockTamper.none,
      };
    switch (scenario) {
      case VerifyScenario.duplicate:
        await post();
        await post();
      case VerifyScenario.outOfOrder:
        // A callback arriving before the payment completed must not fail
        // the session; the real one after it must succeed it.
        payment.state = MockPaymentState.pending;
        await post();
        payment.state = MockPaymentState.succeeded;
        await post();
      default:
        await post();
    }
  }
}
