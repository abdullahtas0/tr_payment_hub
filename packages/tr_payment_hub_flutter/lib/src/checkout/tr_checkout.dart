import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'checkout_client.dart';
import 'checkout_resume_store.dart';
import 'checkout_strings.dart';
import 'checkout_theme.dart';
import 'checkout_views.dart';

/// Where the provider's hosted payment page is shown.
enum TrCheckoutPresentation {
  /// In an in-app WebView (default).
  webView,

  /// In the device browser. The app reads the result when it returns to
  /// the foreground.
  externalBrowser,
}

/// How the hosted payment page was left.
enum HostedPageResult {
  /// The browser reached the return URL.
  returned,

  /// The customer closed the page.
  closedByUser,

  /// The page could not be opened.
  failedToOpen,
}

/// Shows [HostedPageRequest.pageUrl] and completes when
/// [HostedPageRequest.isReturnUrl] accepts a navigation or the customer
/// closes the page. Replace it to customize the presentation.
typedef HostedPageOpener = Future<HostedPageResult> Function(
  BuildContext context,
  HostedPageRequest request,
);

/// What a [HostedPageOpener] shows.
@immutable
class HostedPageRequest {
  /// Creates a request.
  const HostedPageRequest({
    required this.pageUrl,
    required this.isReturnUrl,
    this.theme = const TrCheckoutTheme(),
    this.strings,
  });

  /// Hosted payment page.
  final Uri pageUrl;

  /// Accepts the return URL.
  final bool Function(Uri url) isReturnUrl;

  /// Look.
  final TrCheckoutTheme theme;

  /// Texts; defaults to the context locale.
  final TrCheckoutStrings? strings;
}

/// Whether [candidate] is [expected]: scheme, host, port and path must be
/// equal; query and fragment are ignored. A prefix match is not enough
/// (`https://shop.com.evil/cb` is not `https://shop.com/cb`).
bool matchesReturnUrl(Uri candidate, Uri expected) {
  String path(Uri u) => u.path.isEmpty ? '/' : u.path;
  return candidate.scheme.toLowerCase() == expected.scheme.toLowerCase() &&
      candidate.host.toLowerCase() == expected.host.toLowerCase() &&
      candidate.port == expected.port &&
      path(candidate) == path(expected);
}

/// Hosted-first checkout: the provider's payment page collects the card,
/// your backend verifies the result, the app only shows it.
///
/// ```dart
/// final client = TrCheckoutClient(
///   baseUrl: Uri.parse('https://api.shop.com/pay/'),
///   authHeaders: {'Authorization': 'Bearer $userToken'},
/// );
/// final session = await client.createSession(request);
/// final outcome = await TrCheckout.present(
///   context,
///   client: client,
///   sessionId: session.id,
///   returnUrl: Uri.parse('https://shop.com/checkout/return'),
/// );
/// switch (outcome) {
///   case CheckoutSucceeded(): showReceipt();
///   case CheckoutFailed(:final reason): showError(reason);
///   case CheckoutCanceledByUser(): backToCart();
///   case CheckoutPending(): showWeWillNotify();
/// }
/// ```
abstract final class TrCheckout {
  /// Opens the hosted page of session [sessionId] and returns the outcome
  /// read from the backend (`GET /v1/sessions/{id}`).
  ///
  /// [returnUrl] is the URL the hosted page returns to (the
  /// `returnUrl` of the session, and for PayTR also the merchant
  /// success/fail URLs in [extraReturnUrls]). Navigation to it is not
  /// blocked, so a POST return still reaches your server.
  ///
  /// After the return the session is polled with backoff for at most
  /// [pollTimeout]; if it is still not final the outcome is
  /// [CheckoutPending]. The session id is kept in [resumeStore] until the
  /// outcome is final, see [resumePending].
  ///
  /// [theme] and [strings] style the page, loading, error and verifying
  /// screens; [strings] defaults to Turkish for a Turkish locale and
  /// English otherwise.
  static Future<CheckoutOutcome> present(
    BuildContext context, {
    required TrCheckoutClient client,
    required String sessionId,
    required Uri returnUrl,
    List<Uri> extraReturnUrls = const [],
    TrCheckoutPresentation presentation = TrCheckoutPresentation.webView,
    CheckoutResumeStore resumeStore = const SharedPreferencesResumeStore(),
    Duration pollTimeout = const Duration(seconds: 30),
    HostedPageOpener? opener,
    TrCheckoutTheme theme = const TrCheckoutTheme(),
    TrCheckoutStrings? strings,
  }) async {
    await resumeStore.write(sessionId);

    CheckoutSession session;
    try {
      session = await client.getSession(sessionId);
    } on Object {
      return CheckoutPending(sessionId);
    }
    final early = _finalOutcome(session);
    if (early != null) {
      await resumeStore.clear();
      return early;
    }

    final pageUrl = session.nextAction.url;
    var page = HostedPageResult.returned;
    if (pageUrl != null) {
      if (!context.mounted) return CheckoutPending(sessionId, session: session);
      final open =
          opener ??
          switch (presentation) {
            TrCheckoutPresentation.webView => webViewOpener,
            TrCheckoutPresentation.externalBrowser => externalBrowserOpener,
          };
      final returnUrls = [returnUrl, ...extraReturnUrls];
      page = await open(
        context,
        HostedPageRequest(
          pageUrl: Uri.parse(pageUrl),
          isReturnUrl: (url) => returnUrls.any((r) => matchesReturnUrl(url, r)),
          theme: theme,
          strings: strings,
        ),
      );
    }

    final CheckoutOutcome outcome;
    switch (page) {
      case HostedPageResult.failedToOpen:
        outcome = CheckoutFailed(sessionId, reason: 'page_not_opened');
      case HostedPageResult.closedByUser:
        outcome = await _afterClose(client, sessionId);
      case HostedPageResult.returned:
        outcome = context.mounted
            ? await _withVerifyingRoute(
                context,
                TrCheckoutVerifyingView(theme: theme, strings: strings),
                () => _poll(client, sessionId, pollTimeout),
              )
            : await _poll(client, sessionId, pollTimeout);
    }
    if (outcome is! CheckoutPending) await resumeStore.clear();
    return outcome;
  }

  /// The outcome of a checkout that was interrupted (app killed or
  /// restarted during payment), or `null` when there is none. Call it on
  /// app start; a final outcome clears [resumeStore].
  static Future<CheckoutOutcome?> resumePending({
    required TrCheckoutClient client,
    CheckoutResumeStore resumeStore = const SharedPreferencesResumeStore(),
  }) async {
    final id = await resumeStore.read();
    if (id == null) return null;
    final CheckoutSession session;
    try {
      session = await client.getSession(id);
    } on TrCheckoutException catch (e) {
      if (e.statusCode == 404) {
        await resumeStore.clear();
        return null;
      }
      return CheckoutPending(id);
    } on Object {
      return CheckoutPending(id);
    }
    final outcome = _finalOutcome(session);
    if (outcome != null) {
      await resumeStore.clear();
      return outcome;
    }
    return CheckoutPending(id, session: session);
  }

  /// Delays between status reads after the return.
  static const pollDelays = [
    Duration(milliseconds: 500),
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 3),
    Duration(seconds: 5),
  ];

  static Future<CheckoutOutcome> _poll(
    TrCheckoutClient client,
    String id,
    Duration timeout,
  ) async {
    var waited = Duration.zero;
    CheckoutSession? last;
    for (var attempt = 0; ; attempt++) {
      try {
        last = await client.getSession(id);
        final outcome = _finalOutcome(last);
        if (outcome != null) return outcome;
      } on Object {
        // Backend unreachable: keep trying until the timeout.
      }
      final delay = pollDelays[attempt.clamp(0, pollDelays.length - 1)];
      if (waited + delay > timeout) break;
      await Future<void>.delayed(delay);
      waited += delay;
    }
    return CheckoutPending(id, session: last);
  }

  static Future<CheckoutOutcome> _afterClose(
    TrCheckoutClient client,
    String id,
  ) async {
    try {
      final session = await client.getSession(id);
      return switch (session.status) {
        PaymentStatus.succeeded ||
        PaymentStatus.refunded ||
        PaymentStatus.partiallyRefunded => CheckoutSucceeded(id, session),
        PaymentStatus.processing ||
        PaymentStatus.unknown => CheckoutPending(id, session: session),
        _ => CheckoutCanceledByUser(id),
      };
    } on Object {
      return CheckoutCanceledByUser(id);
    }
  }

  static CheckoutOutcome? _finalOutcome(CheckoutSession session) =>
      switch (session.status) {
        PaymentStatus.succeeded ||
        PaymentStatus.refunded ||
        PaymentStatus.partiallyRefunded => CheckoutSucceeded(
          session.id,
          session,
        ),
        PaymentStatus.failed || PaymentStatus.canceled => CheckoutFailed(
          session.id,
          reason: session.failureCode,
          session: session,
        ),
        _ => null,
      };

  static Future<T> _withVerifyingRoute<T>(
    BuildContext context,
    Widget view,
    Future<T> Function() body,
  ) async {
    final navigator = Navigator.of(context);
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(canPop: false, child: view),
    );
    unawaited(navigator.push(route));
    try {
      return await body();
    } finally {
      if (route.isActive) navigator.removeRoute(route);
    }
  }

  /// Default [HostedPageOpener]: a full-screen in-app WebView.
  static Future<HostedPageResult> webViewOpener(
    BuildContext context,
    HostedPageRequest request,
  ) async {
    final result = await Navigator.of(context).push<HostedPageResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => HostedCheckoutPage(request: request),
      ),
    );
    return result ?? HostedPageResult.closedByUser;
  }

  /// [HostedPageOpener] that opens the device browser and completes when
  /// the app comes back to the foreground.
  static Future<HostedPageResult> externalBrowserOpener(
    BuildContext context,
    HostedPageRequest request,
  ) async {
    final back = Completer<HostedPageResult>();
    var left = false;
    final listener = AppLifecycleListener(
      onHide: () => left = true,
      onResume: () {
        if (left && !back.isCompleted) back.complete(HostedPageResult.returned);
      },
    );
    try {
      final opened = await launchUrl(
        request.pageUrl,
        mode: LaunchMode.externalApplication,
      );
      if (!opened) return HostedPageResult.failedToOpen;
      return await back.future;
    } on Object {
      return HostedPageResult.failedToOpen;
    } finally {
      listener.dispose();
    }
  }
}

/// Full-screen WebView showing a hosted payment page. It pops with
/// [HostedPageResult.returned] when the page navigates to a return URL and
/// with [HostedPageResult.closedByUser] when the customer closes it.
class HostedCheckoutPage extends StatefulWidget {
  /// Creates the page.
  const HostedCheckoutPage({required this.request, super.key});

  /// Page URL, return URL check, theme and texts.
  final HostedPageRequest request;

  @override
  State<HostedCheckoutPage> createState() => _HostedCheckoutPageState();
}

class _HostedCheckoutPageState extends State<HostedCheckoutPage> {
  late final WebViewController _controller;
  bool _loading = true;
  bool _failed = false;
  bool _done = false;

  HostedPageRequest get _request => widget.request;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            _check(request.url);
            // Never block: a POST return must still reach the server.
            return NavigationDecision.navigate;
          },
          onUrlChange: (change) => _check(change.url),
          onPageStarted: _check,
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
          },
          onWebResourceError: (error) {
            if ((error.isForMainFrame ?? true) && mounted) {
              setState(() => _failed = true);
            }
          },
        ),
      )
      ..loadRequest(_request.pageUrl);
  }

  void _check(String? url) {
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri != null && _request.isReturnUrl(uri)) {
      _finish(HostedPageResult.returned);
    }
  }

  void _finish(HostedPageResult result) {
    if (_done || !mounted) return;
    _done = true;
    Navigator.of(context).pop(result);
  }

  void _retry() {
    setState(() {
      _failed = false;
      _loading = true;
    });
    _controller.loadRequest(_request.pageUrl);
  }

  @override
  Widget build(BuildContext context) {
    final theme = _request.theme;
    final strings = _request.strings ?? TrCheckoutStrings.of(context);
    final resolved = theme.resolve(Theme.of(context));
    return PopScope<HostedPageResult>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _finish(HostedPageResult.closedByUser);
      },
      child: Scaffold(
        backgroundColor: resolved.background,
        appBar: AppBar(
          backgroundColor: resolved.background,
          foregroundColor: resolved.foreground,
          title: Text(
            theme.title ?? strings.pageTitle,
            style: theme.titleTextStyle,
          ),
          automaticallyImplyLeading: false,
          leading: IconButton(
            key: const Key('trph-close'),
            icon: const Icon(Icons.close),
            tooltip: strings.close,
            onPressed: () => _finish(HostedPageResult.closedByUser),
          ),
        ),
        body: _failed
            ? TrCheckoutErrorView(
                theme: theme,
                strings: strings,
                onRetry: _retry,
                onClose: () => _finish(HostedPageResult.closedByUser),
              )
            : Stack(
                children: [
                  WebViewWidget(controller: _controller),
                  if (_loading)
                    Positioned.fill(
                      child: TrCheckoutLoadingView(
                        theme: theme,
                        strings: strings,
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
