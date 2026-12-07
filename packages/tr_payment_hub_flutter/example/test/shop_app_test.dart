import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tr_payment_hub_example/shop_api.dart';
import 'package:tr_payment_hub_example/shop_app.dart';
import 'package:tr_payment_hub_flutter/tr_payment_hub_flutter.dart';

/// The shop backend: one order, one session that succeeds after the
/// hosted page returns.
class _Backend {
  final paths = <String>[];
  var returned = false;

  ShopApi api() => ShopApi(
    Uri.parse('https://shop.test/'),
    client: MockClient((request) async {
      paths.add('${request.method} ${request.url.path}');
      Map<String, dynamic> session(String status) => {
        'id': 'cs1',
        'orderId': 'ORDER-1000',
        'status': status,
        'amount': {'minor': 18000, 'currency': 'TRY'},
        'provider': 'iyzico',
        'nextAction': status == 'requiresAction'
            ? {'type': 'redirect', 'url': 'https://pay.test/page'}
            : {'type': 'none'},
        'createdAt': '2026-12-07T10:00:00Z',
      };
      return switch (request.url.path) {
        '/orders' => http.Response(
          jsonEncode({
            'orderId': 'ORDER-1000',
            'amount': {'minor': 18000, 'currency': 'TRY'},
            'paid': false,
          }),
          201,
        ),
        '/orders/ORDER-1000/checkout' => http.Response(
          jsonEncode(session('requiresAction')),
          200,
        ),
        '/pay/v1/sessions/cs1' => http.Response(
          jsonEncode(session(returned ? 'succeeded' : 'requiresAction')),
          200,
        ),
        _ => http.Response('{}', 404),
      };
    }),
  );
}

void main() {
  testWidgets('cart -> pay -> hosted page -> success', (tester) async {
    final backend = _Backend();
    Uri? opened;
    await tester.pumpWidget(
      ShopApp(
        api: backend.api(),
        resumeStore: InMemoryResumeStore(),
        opener: (context, request) async {
          opened = request.pageUrl;
          expect(
            request.isReturnUrl(Uri.parse('https://shop.test/return?x=1')),
            isTrue,
          );
          expect(
            request.isReturnUrl(Uri.parse('https://shop.test.evil/return')),
            isFalse,
          );
          backend.returned = true;
          return HostedPageResult.returned;
        },
      ),
    );
    await tester.pump();
    expect(find.text('Sepet'), findsOneWidget);
    expect(find.textContaining('Öde ·'), findsOneWidget);

    await tester.tap(find.byType(FilledButton));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(opened, Uri.parse('https://pay.test/page'));
    expect(find.text('Ödeme alındı'), findsOneWidget);
    expect(
      backend.paths,
      containsAllInOrder([
        'POST /orders',
        'POST /orders/ORDER-1000/checkout',
        'GET /pay/v1/sessions/cs1',
      ]),
    );
  });

  testWidgets('closing the page shows "canceled", not "failed"', (
    tester,
  ) async {
    final backend = _Backend();
    await tester.pumpWidget(
      ShopApp(
        api: backend.api(),
        resumeStore: InMemoryResumeStore(),
        opener: (context, request) async => HostedPageResult.closedByUser,
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Ödeme iptal edildi'), findsOneWidget);
  });
}
