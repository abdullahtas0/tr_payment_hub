import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';
import 'package:tr_payment_hub_flutter/tr_payment_hub_flutter.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

final _returnUrl = Uri.parse('https://shop.com/cb');
const _pageUrl = 'https://sandbox-cpp.iyzipay.com?token=cf-token';

CheckoutSession _session(PaymentStatus status, {String? failureCode}) =>
    CheckoutSession(
      id: 'cs1',
      orderId: 'ORDER-1',
      status: status,
      amount: const Money.minor(15050, Currency.tryLira),
      provider: ProviderType.iyzico,
      nextAction: status == PaymentStatus.requiresAction
          ? const NextAction.redirect(_pageUrl)
          : const NextAction.none(),
      createdAt: DateTime.utc(2026, 12, 7, 10),
      failureCode: failureCode,
    );

/// Backend that answers `GET /v1/sessions/cs1` with [statuses] in order
/// (the last one repeats).
class _Backend {
  _Backend(this.statuses, {this.failureCode});

  final List<PaymentStatus> statuses;
  final String? failureCode;
  final requests = <http.Request>[];
  var _next = 0;

  TrCheckoutClient client() => TrCheckoutClient(
    baseUrl: Uri.parse('https://api.shop.com/pay/'),
    authHeaders: const {'Authorization': 'Bearer user-token'},
    httpClient: MockClient((request) async {
      requests.add(request);
      if (request.url.path != '/pay/v1/sessions/cs1') {
        return http.Response(
          jsonEncode({
            'error': {'code': 'session_not_found', 'message': 'Unknown id'},
          }),
          404,
        );
      }
      final status = statuses[_next.clamp(0, statuses.length - 1)];
      _next++;
      return http.Response(
        jsonEncode(_session(status, failureCode: failureCode).toJson()),
        200,
      );
    }),
  );
}

class _FakeWebViewPlatform extends WebViewPlatform {
  _FakeNavigationDelegate? delegate;
  _FakeController? controller;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => controller = _FakeController(params);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => delegate = _FakeNavigationDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _FakeWebViewWidget(params);
}

class _FakeController extends PlatformWebViewController {
  _FakeController(super.params) : super.implementation();

  Uri? loaded;
  var loads = 0;

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    loaded = params.uri;
    loads++;
  }

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {}
}

class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  _FakeNavigationDelegate(super.params) : super.implementation();

  NavigationRequestCallback? onNavigationRequest;
  PageEventCallback? onPageStarted;
  PageEventCallback? onPageFinished;
  WebResourceErrorCallback? onWebResourceError;

  /// Simulates the page navigating to [url]; returns the decision.
  Future<NavigationDecision> navigate(String url) async {
    final decision = await onNavigationRequest!(
      NavigationRequest(url: url, isMainFrame: true),
    );
    if (decision == NavigationDecision.navigate) onPageStarted?.call(url);
    return decision;
  }

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback onNavigationRequest,
  ) async => this.onNavigationRequest = onNavigationRequest;

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async =>
      this.onPageStarted = onPageStarted;

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async =>
      this.onPageFinished = onPageFinished;

  @override
  Future<void> setOnWebResourceError(
    WebResourceErrorCallback onWebResourceError,
  ) async => this.onWebResourceError = onWebResourceError;

  @override
  Future<void> setOnUrlChange(UrlChangeCallback onUrlChange) async {}
}

class _FakeWebViewWidget extends PlatformWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

/// Pumps an app whose button starts a checkout; the outcome lands in the
/// returned completer.
Future<Completer<CheckoutOutcome>> _start(
  WidgetTester tester,
  TrCheckoutClient client,
  CheckoutResumeStore store, {
  Duration pollTimeout = const Duration(seconds: 30),
}) async {
  final done = Completer<CheckoutOutcome>();
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => TrCheckout.present(
              context,
              client: client,
              sessionId: 'cs1',
              returnUrl: _returnUrl,
              resumeStore: store,
              pollTimeout: pollTimeout,
            ).then(done.complete),
            child: const Text('pay'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('pay'));
  await _pumpFor(tester);
  return done;
}

/// Pumps frames for [time]; progress indicators never settle.
Future<void> _pumpFor(
  WidgetTester tester, [
  Duration time = const Duration(seconds: 1),
]) async {
  for (
    var t = Duration.zero;
    t < time;
    t += const Duration(milliseconds: 100)
  ) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late _FakeWebViewPlatform platform;

  setUp(() => WebViewPlatform.instance = platform = _FakeWebViewPlatform());

  group('matchesReturnUrl', () {
    test('needs the same scheme, host, port and path', () {
      expect(
        matchesReturnUrl(Uri.parse('https://shop.com/cb'), _returnUrl),
        isTrue,
      );
      expect(
        matchesReturnUrl(
          Uri.parse('https://SHOP.com/cb?session=cs1#x'),
          _returnUrl,
        ),
        isTrue,
      );
      for (final other in [
        'https://shop.com.evil/cb',
        'https://evil.com/cb?https://shop.com/cb',
        'http://shop.com/cb',
        'https://shop.com:8443/cb',
        'https://shop.com/cb/extra',
        'https://shop.com/c',
      ]) {
        expect(
          matchesReturnUrl(Uri.parse(other), _returnUrl),
          isFalse,
          reason: other,
        );
      }
    });
  });

  group('TrCheckout.present', () {
    testWidgets('a look-alike host is not the return URL; the real one is, '
        'and processing -> succeeded is a success', (tester) async {
      final backend = _Backend([
        PaymentStatus.requiresAction,
        PaymentStatus.processing,
        PaymentStatus.succeeded,
      ]);
      final store = InMemoryResumeStore();
      final done = await _start(tester, backend.client(), store);

      expect(find.byType(HostedCheckoutPage), findsOneWidget);
      expect(platform.controller!.loaded, Uri.parse(_pageUrl));
      expect(await store.read(), 'cs1');

      // Navigation is never blocked.
      expect(
        await platform.delegate!.navigate('https://shop.com.evil/cb'),
        NavigationDecision.navigate,
      );
      await _pumpFor(tester);
      expect(find.byType(HostedCheckoutPage), findsOneWidget);

      expect(
        await platform.delegate!.navigate('https://shop.com/cb?session=cs1'),
        NavigationDecision.navigate,
      );
      // While the session is still processing, the app shows that it is
      // verifying the payment.
      await _pumpFor(tester, const Duration(milliseconds: 300));
      expect(find.byType(TrCheckoutVerifyingView), findsOneWidget);
      expect(done.isCompleted, isFalse);

      await _pumpFor(tester, const Duration(seconds: 2));
      final outcome = await done.future;
      expect(outcome, isA<CheckoutSucceeded>());
      expect(find.byType(HostedCheckoutPage), findsNothing);
      expect(find.byType(TrCheckoutVerifyingView), findsNothing);
      // initial read, processing, succeeded
      expect(backend.requests, hasLength(3));
      expect(await store.read(), isNull);
      expect(
        backend.requests.first.headers['Authorization'],
        'Bearer user-token',
      );
    });

    testWidgets('closing the page is canceledByUser, not failed', (
      tester,
    ) async {
      final backend = _Backend([PaymentStatus.requiresAction]);
      final store = InMemoryResumeStore();
      final done = await _start(tester, backend.client(), store);

      await tester.tap(find.byKey(const Key('trph-close')));
      await _pumpFor(tester);
      expect(await done.future, isA<CheckoutCanceledByUser>());
      expect(find.byType(HostedCheckoutPage), findsNothing);
      expect(await store.read(), isNull);
    });

    testWidgets('the back button is canceledByUser too', (tester) async {
      final backend = _Backend([PaymentStatus.requiresAction]);
      final done = await _start(
        tester,
        backend.client(),
        InMemoryResumeStore(),
      );
      await tester.binding.handlePopRoute();
      await _pumpFor(tester);
      expect(await done.future, isA<CheckoutCanceledByUser>());
    });

    testWidgets('a declined payment is failed with the reason', (tester) async {
      final backend = _Backend([
        PaymentStatus.requiresAction,
        PaymentStatus.failed,
      ], failureCode: 'insufficient_funds');
      final done = await _start(
        tester,
        backend.client(),
        InMemoryResumeStore(),
      );
      await platform.delegate!.navigate('https://shop.com/cb');
      await _pumpFor(tester);
      final outcome = await done.future;
      expect(
        outcome,
        isA<CheckoutFailed>().having(
          (o) => o.reason,
          'reason',
          'insufficient_funds',
        ),
      );
    });

    testWidgets('no final state within the timeout is pending and can be '
        'resumed later', (tester) async {
      final backend = _Backend([
        PaymentStatus.requiresAction,
        PaymentStatus.processing,
      ]);
      final store = InMemoryResumeStore();
      final done = await _start(
        tester,
        backend.client(),
        store,
        pollTimeout: const Duration(seconds: 5),
      );
      await platform.delegate!.navigate('https://shop.com/cb');
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await _pumpFor(tester);
      expect(await done.future, isA<CheckoutPending>());
      expect(await store.read(), 'cs1');

      final later = _Backend([PaymentStatus.succeeded]);
      final resumed = await TrCheckout.resumePending(
        client: later.client(),
        resumeStore: store,
      );
      expect(resumed, isA<CheckoutSucceeded>());
      expect(await store.read(), isNull);
      expect(
        await TrCheckout.resumePending(
          client: later.client(),
          resumeStore: store,
        ),
        isNull,
      );
    });

    testWidgets('an already paid session returns without opening a page', (
      tester,
    ) async {
      final backend = _Backend([PaymentStatus.succeeded]);
      final done = await _start(
        tester,
        backend.client(),
        InMemoryResumeStore(),
      );
      expect(find.byType(HostedCheckoutPage), findsNothing);
      expect(await done.future, isA<CheckoutSucceeded>());
    });
  });

  group('HostedCheckoutPage', () {
    testWidgets('shows loading until the page finished, an error view with '
        'retry on a load error', (tester) async {
      final backend = _Backend([PaymentStatus.requiresAction]);
      final done = await _start(
        tester,
        backend.client(),
        InMemoryResumeStore(),
      );
      expect(find.byType(TrCheckoutLoadingView), findsOneWidget);
      expect(find.bySemanticsLabel('Loading the payment page'), findsOneWidget);

      platform.delegate!.onPageFinished!(_pageUrl);
      await _pumpFor(tester);
      expect(find.byType(TrCheckoutLoadingView), findsNothing);

      platform.delegate!.onWebResourceError!(
        const WebResourceError(
          errorCode: -2,
          description: 'net::ERR_INTERNET_DISCONNECTED',
          isForMainFrame: true,
        ),
      );
      await _pumpFor(tester);
      expect(find.byType(TrCheckoutErrorView), findsOneWidget);
      expect(platform.controller!.loads, 1);

      await tester.tap(find.text('Try again'));
      await _pumpFor(tester);
      expect(find.byType(TrCheckoutErrorView), findsNothing);
      expect(find.byType(TrCheckoutLoadingView), findsOneWidget);
      expect(platform.controller!.loads, 2);

      await tester.tap(find.byTooltip('Close'));
      await _pumpFor(tester);
      expect(await done.future, isA<CheckoutCanceledByUser>());
    });

    testWidgets('a sub-resource error does not replace the page', (
      tester,
    ) async {
      await _start(
        tester,
        _Backend([PaymentStatus.requiresAction]).client(),
        InMemoryResumeStore(),
      );
      platform.delegate!.onWebResourceError!(
        const WebResourceError(
          errorCode: -2,
          description: 'image failed',
          isForMainFrame: false,
        ),
      );
      await _pumpFor(tester);
      expect(find.byType(TrCheckoutErrorView), findsNothing);
    });
  });

  group('TrCheckoutClient', () {
    test('createSession posts the protocol JSON', () async {
      late http.Request sent;
      final client = TrCheckoutClient(
        baseUrl: Uri.parse('https://api.shop.com/pay'),
        httpClient: MockClient((request) async {
          sent = request;
          return http.Response(
            jsonEncode(_session(PaymentStatus.requiresAction).toJson()),
            200,
          );
        }),
      );
      final session = await client.createSession(
        CreateSessionRequest(
          orderId: 'ORDER-1',
          amount: const Money.minor(15050, Currency.tryLira),
          buyer: FakeBuyerInfo.standard(),
          basket: const [
            BasketItem(
              id: 'I1',
              name: 'Kitap',
              category: 'Books',
              unitPrice: Money.minor(15050, Currency.tryLira),
              itemType: ItemType.physical,
            ),
          ],
          returnUrl: 'https://shop.com/cb',
          idempotencyKey: 'k1',
        ),
      );
      expect(sent.method, 'POST');
      expect(sent.url.toString(), 'https://api.shop.com/pay/v1/sessions');
      expect((jsonDecode(sent.body) as Map)['idempotencyKey'], 'k1');
      expect(session.nextAction.url, _pageUrl);
    });

    test('protocol errors become TrCheckoutException', () async {
      final client = _Backend([]).client();
      await expectLater(
        client.getSession('nope'),
        throwsA(
          isA<TrCheckoutException>()
              .having((e) => e.statusCode, 'status', 404)
              .having((e) => e.code, 'code', 'session_not_found'),
        ),
      );
    });

    test('plain http:// is only allowed for local hosts', () {
      expect(
        () => TrCheckoutClient(baseUrl: Uri.parse('http://api.shop.com')),
        throwsArgumentError,
      );
      expect(
        TrCheckoutClient(baseUrl: Uri.parse('http://10.0.2.2:8080'))
            .baseUrl
            .host,
        '10.0.2.2',
      );
    });
  });
}
