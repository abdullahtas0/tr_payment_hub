import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

import '../../core/enums.dart';
import '../../core/models/money.dart';
import 'iyzico_mock.dart';
import 'mock_page.dart';
import 'paytr_mock.dart';

/// Outcome and delivery behaviour of emulated payments.
enum MockScenario {
  /// The payment succeeds; one callback.
  success('success'),

  /// 3D Secure fails.
  threeDsFail('3ds_fail'),

  /// The bank declines for insufficient funds.
  insufficientFunds('insufficient_funds'),

  /// The payment succeeds but the provider does not answer in time: no
  /// PayTR notification, and the first iyzico retrieve / PayTR status query
  /// for the payment answers HTTP 504.
  timeout('timeout'),

  /// The payment succeeds and the callback is delivered twice.
  duplicateCallback('duplicate_callback'),

  /// The payment succeeds; PayTR then delivers a stale `failed`
  /// notification for the same order (iyzico: the callback is repeated).
  outOfOrder('out_of_order');

  const MockScenario(this.flag);

  /// Command line value.
  final String flag;

  /// Parses a command line value.
  static MockScenario parse(String flag) =>
      values.firstWhere((s) => s.flag == flag);
}

/// Credentials the emulator accepts. Configure your providers with them
/// and `baseUrlOverride` pointing at the emulator.
final class MockCredentials {
  /// Creates credentials.
  const MockCredentials({
    this.iyzicoApiKey = 'mock-iyzico-api-key',
    this.iyzicoSecretKey = 'mock-iyzico-secret-key',
    this.paytrMerchantId = '100001',
    this.paytrMerchantKey = 'mock-paytr-merchant-key',
    this.paytrMerchantSalt = 'mock-paytr-merchant-salt',
  });

  /// iyzico API key.
  final String iyzicoApiKey;

  /// iyzico secret key.
  final String iyzicoSecretKey;

  /// PayTR merchant id.
  final String paytrMerchantId;

  /// PayTR merchant key.
  final String paytrMerchantKey;

  /// PayTR merchant salt.
  final String paytrMerchantSalt;
}

/// A test card of the emulator. These numbers only mean something to
/// `trph mock`; real sandboxes have their own test cards.
final class MockCard {
  /// Creates a card.
  const MockCard(this.number, this.label, [this.outcome]);

  /// Card number.
  final String number;

  /// Description.
  final String label;

  /// Forced outcome; `null` follows the `--scenario` flag.
  final MockScenario? outcome;
}

/// Test cards shown on the emulated 3DS page.
const mockCards = [
  MockCard('4242424242424242', 'Follows --scenario (default: success)'),
  MockCard(
    '4000000000009995',
    'Declined: insufficient funds',
    MockScenario.insufficientFunds,
  ),
  MockCard('4000000000003220', '3D Secure fails', MockScenario.threeDsFail),
];

/// How the emulator alters an iyzico result response (for `trph verify`).
enum MockTamper {
  /// Unaltered.
  none,

  /// No `signature` field.
  missingSignature,

  /// A wrong `signature`.
  badSignature,

  /// Correctly signed, but for another amount.
  wrongAmount,

  /// Signed with another merchant's secret key.
  foreignSignature,
}

/// State of one emulated payment.
enum MockPaymentState {
  /// Waiting on the 3DS page.
  pending,

  /// Paid.
  succeeded,

  /// Declined.
  failed,
}

/// One emulated payment.
final class MockPayment {
  /// Creates a payment.
  MockPayment({
    required this.provider,
    required this.token,
    required this.amount,
    this.conversationId = '',
    this.basketId = '',
    this.callbackUrl,
    this.merchantOid = '',
    this.okUrl,
    this.failUrl,
  }) : refunded = Money.zero(amount.currency);

  /// Provider.
  final ProviderType provider;

  /// Hosted page token.
  final String token;

  /// Charged amount.
  final Money amount;

  /// iyzico conversation id of the initialize call.
  final String conversationId;

  /// iyzico basket id.
  final String basketId;

  /// iyzico callback URL.
  final String? callbackUrl;

  /// PayTR merchant order id.
  final String merchantOid;

  /// PayTR success redirect.
  final String? okUrl;

  /// PayTR failure redirect.
  final String? failUrl;

  /// Current state.
  MockPaymentState state = MockPaymentState.pending;

  /// Provider payment id once completed.
  String paymentId = '';

  /// Decline code.
  String? errorCode;

  /// Decline message.
  String? errorMessage;

  /// Refunded so far.
  Money refunded;

  /// API answers that still time out (HTTP 504).
  int timeoutsLeft = 0;

  /// Alteration of iyzico result responses.
  MockTamper tamper = MockTamper.none;
}

/// Local iyzico / PayTR emulator (`trph mock`).
///
/// iyzico: Checkout Form initialize / retrieve, payment detail, refund
/// (v2) and cancel, signed like iyzico signs them. PayTR: iFrame token,
/// status query and refund, with the token and notification hash
/// formulas of the real API. The hosted page is a small HTML form with test
/// cards and "approve" / "reject" buttons; submitting it delivers the
/// provider callback to the merchant.
class MockProviderServer {
  /// Creates an emulator.
  MockProviderServer({
    this.providers = const {ProviderType.iyzico, ProviderType.paytr},
    this.scenario = MockScenario.success,
    this.credentials = const MockCredentials(),
    this.paytrCallbackUrl,
    this.log,
    http.Client? httpClient,
  }) : httpClient = httpClient ?? http.Client() {
    iyzico = IyzicoMock(this);
    paytr = PayTRMock(this);
  }

  /// Emulated providers.
  final Set<ProviderType> providers;

  /// Default scenario.
  MockScenario scenario;

  /// Accepted credentials.
  final MockCredentials credentials;

  /// Where PayTR notifications go (PayTR takes this URL from the merchant
  /// panel, not from the request).
  Uri? paytrCallbackUrl;

  /// Event log.
  final void Function(String message)? log;

  /// Client for callbacks to the merchant.
  final http.Client httpClient;

  /// iyzico emulation.
  late final IyzicoMock iyzico;

  /// PayTR emulation.
  late final PayTRMock paytr;

  /// Payments by hosted page token.
  final payments = <String, MockPayment>{};

  HttpServer? _server;
  Uri? _baseUrl;
  final _random = Random.secure();

  /// Base URL once started.
  Uri get baseUrl => _baseUrl ?? (throw StateError('Not started'));

  /// Starts listening; [port] 0 picks a free port. Returns the base URL.
  Future<Uri> start({String host = 'localhost', int port = 8787}) async {
    final server = await shelf_io.serve(handler, host, port);
    _server = server;
    return _baseUrl = Uri(scheme: 'http', host: host, port: server.port);
  }

  /// Stops listening.
  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
    httpClient.close();
  }

  /// A random alphanumeric id.
  String randomId(int length) {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(
      length,
      (_) => chars[_random.nextInt(chars.length)],
    ).join();
  }

  /// A random numeric id.
  String randomDigits(int length) =>
      '${_random.nextInt(9) + 1}'
      '${List.generate(length - 1, (_) => _random.nextInt(10)).join()}';

  /// The shelf handler.
  Handler get handler => (request) async {
    final path = '/${request.url.path}';
    if (path == '/mock/complete' && request.method == 'POST') {
      return _complete(request);
    }
    if (path == '/mock/checkout' && request.method == 'GET') {
      return _page(request.url.queryParameters['token'] ?? '');
    }
    if (providers.contains(ProviderType.iyzico)) {
      final response = await iyzico.handle(request, path);
      if (response != null) return response;
    }
    if (providers.contains(ProviderType.paytr)) {
      final response = await paytr.handle(request, path);
      if (response != null) return response;
    }
    return Response.notFound('Not emulated: ${request.method} $path');
  };

  Response _page(String token) {
    final payment = payments[token];
    if (payment == null) return Response.notFound('Unknown token');
    return Response.ok(
      renderMockPage(payment: payment, cards: mockCards, scenario: scenario),
      headers: {'content-type': 'text/html; charset=utf-8'},
    );
  }

  Future<Response> _complete(Request request) async {
    final fields = Uri.splitQueryString(await request.readAsString());
    final payment = payments[fields['token'] ?? ''];
    if (payment == null) return Response.notFound('Unknown token');
    if (payment.state != MockPaymentState.pending) {
      return Response(409, body: 'Payment already completed');
    }
    final card = mockCards.where((c) => c.number == fields['card']);
    final outcome = fields['action'] == 'reject'
        ? MockScenario.threeDsFail
        : (card.isEmpty ? null : card.single.outcome) ?? scenario;
    log?.call(
      '${payment.provider.name} ${payment.token}: ${outcome.flag} '
      '(scenario ${scenario.flag})',
    );
    return switch (payment.provider) {
      ProviderType.iyzico => iyzico.complete(payment, outcome),
      _ => paytr.complete(payment, outcome),
    };
  }

  /// Posts [fields] as a form to [url] without following redirects.
  Future<http.Response> postForm(Uri url, Map<String, String> fields) async {
    final request = http.Request('POST', url)
      ..followRedirects = false
      ..bodyFields = fields;
    final streamed = await httpClient.send(request);
    return http.Response.fromStream(streamed);
  }
}
