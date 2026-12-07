/// A small shop backend: orders priced on the server, hosted checkout
/// through [TrPaymentServer], and a signed webhook that marks orders paid.
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:tr_payment_hub/server.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

/// What the shop sells. Prices exist only on the server; the app sends
/// product ids and quantities.
const catalog = {
  'book': (name: 'Kitap', category: 'Books', price: 18000),
  'pen': (name: 'Kalem', category: 'Office', price: 3325),
};

/// An order.
class Order {
  /// Creates an order.
  Order(this.id, this.lines)
    : total = lines.fold(
        const Money.zero(Currency.tryLira),
        (sum, line) => sum + line.unitPrice * line.quantity,
      );

  /// Order id.
  final String id;

  /// Basket lines.
  final List<BasketItem> lines;

  /// Total, computed on the server.
  final Money total;

  /// Set by the payment webhook, never by the app.
  bool paid = false;

  /// JSON for the app.
  Map<String, dynamic> toJson() => {
    'orderId': id,
    'amount': total.toJson(),
    'paid': paid,
  };
}

/// The shop backend.
class Shop {
  /// Creates the shop. [providers] must be initialized; [publicBaseUrl] is
  /// where [handler] is reachable from the internet (provider callbacks go
  /// to `<publicBaseUrl>pay/v1/providers/<provider>/callback`).
  Shop({
    required Map<ProviderType, PaymentProvider> providers,
    required Uri publicBaseUrl,
    required this.webhookSecret,
    WebhookSender? webhooks,
  }) {
    payments = TrPaymentServer(
      providers: providers,
      orderLookup: (id) {
        final order = orders[id];
        return order == null
            ? null
            : ServerOrder(
                orderId: order.id,
                amount: order.total,
                basket: order.lines,
              );
      },
      publicBaseUrl: publicBaseUrl.resolve('pay/'),
      webhooks:
          webhooks ??
          HttpWebhookSender(
            url: publicBaseUrl.resolve('webhooks/trph'),
            secret: webhookSecret,
          ),
    );
    _pay = trphHandler(payments);
  }

  /// Signing secret of the payment webhooks.
  final String webhookSecret;

  /// Orders by id.
  final orders = <String, Order>{};

  /// The payment server.
  late final TrPaymentServer payments;

  late final Handler _pay;
  var _next = 1000;

  /// In a real shop this is the signed-in customer, loaded from your user
  /// database; the app never sends identity data.
  BuyerInfo customer(Request request) => const BuyerInfo(
    id: 'CUSTOMER-1',
    name: 'Ada',
    surname: 'Yılmaz',
    email: 'ada@example.com',
    phone: '+905551112233',
    ip: '85.34.78.112',
    city: 'Istanbul',
    country: 'Turkey',
    address: 'Caferağa Mah. Moda Cad. No:1 Kadıköy',
    identity: BuyerIdentity.tckn('10000000146'),
  );

  /// The shelf handler.
  Handler get handler => (request) async {
    final segments = request.url.pathSegments;
    if (segments.isNotEmpty && segments.first == 'pay') {
      return _pay(request.change(path: 'pay'));
    }
    try {
      switch ((request.method, segments)) {
        case ('POST', ['orders']):
          return _createOrder(await _json(request));
        case ('GET', ['orders', final id]):
          final order = orders[id];
          return order == null
              ? _error(404, 'order_not_found')
              : _ok(order.toJson());
        case ('POST', ['orders', final id, 'checkout']):
          return await _checkout(request, id, await _json(request));
        case ('POST', ['webhooks', 'trph']):
          return await _webhook(request);
        case ('GET', ['return']):
          return Response.ok(
            '<!DOCTYPE html><meta charset="utf-8"><p>Ödeme tamamlandı. '
            'Uygulamaya dönebilirsiniz.</p>',
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
      }
      return _error(404, 'not_found');
    } on FormatException catch (e) {
      return _error(400, 'invalid_request', e.message);
    } on TrServerException catch (e) {
      return Response(
        e.statusCode,
        body: jsonEncode(e.toJson()),
        headers: {'content-type': 'application/json'},
      );
    }
  };

  Response _createOrder(Map<String, dynamic> body) {
    final items = body['items'];
    if (items is! List || items.isEmpty) {
      throw const FormatException('items must be a non-empty list');
    }
    final lines = <BasketItem>[];
    for (final item in items) {
      if (item is! Map) throw const FormatException('invalid item');
      final product = catalog[item['productId']];
      final quantity = item['quantity'];
      if (product == null || quantity is! int || quantity < 1) {
        throw const FormatException('unknown product or bad quantity');
      }
      lines.add(
        BasketItem(
          id: '${item['productId']}',
          name: product.name,
          category: product.category,
          unitPrice: Money.minor(product.price, Currency.tryLira),
          itemType: ItemType.physical,
          quantity: quantity,
        ),
      );
    }
    final order = Order('ORDER-${_next++}', lines);
    orders[order.id] = order;
    return Response(
      201,
      body: jsonEncode(order.toJson()),
      headers: {'content-type': 'application/json'},
    );
  }

  Future<Response> _checkout(
    Request request,
    String id,
    Map<String, dynamic> body,
  ) async {
    final order = orders[id];
    if (order == null) return _error(404, 'order_not_found');
    if (order.paid) return _error(409, 'order_paid');
    final key = body['idempotencyKey'];
    final returnUrl = body['returnUrl'];
    if (key is! String || returnUrl is! String) {
      throw const FormatException('idempotencyKey and returnUrl are required');
    }
    final provider = switch (body['provider']) {
      final String name => ProviderType.values.asNameMap()[name],
      _ => null,
    };
    final session = await payments.createSession(
      CreateSessionRequest(
        orderId: order.id,
        amount: order.total,
        buyer: customer(request),
        basket: order.lines,
        returnUrl: returnUrl,
        idempotencyKey: key,
        providerHint: provider,
      ),
    );
    return _ok(session.toJson());
  }

  Future<Response> _webhook(Request request) async {
    final body = await request.readAsString();
    final signature = request.headers[WebhookSignature.header] ?? '';
    if (!WebhookSignature.verify(
      secret: webhookSecret,
      body: body,
      headerValue: signature,
    )) {
      return _error(400, 'invalid_signature');
    }
    final event = WebhookEvent.fromJson(
      jsonDecode(body) as Map<String, dynamic>,
    );
    if (event.type == WebhookEventType.sessionSucceeded) {
      // The only place an order becomes paid. Ship from here.
      orders[event.data.orderId]?.paid = true;
    }
    return Response.ok('');
  }

  static Future<Map<String, dynamic>> _json(Request request) async {
    final decoded = jsonDecode(await request.readAsString());
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('expected a JSON object');
    }
    return decoded;
  }

  static Response _ok(Map<String, dynamic> body) => Response.ok(
    jsonEncode(body),
    headers: {'content-type': 'application/json'},
  );

  static Response _error(int status, String code, [String? message]) =>
      Response(
        status,
        body: jsonEncode({
          'error': {'code': code, 'message': message ?? code},
        }),
        headers: {'content-type': 'application/json'},
      );
}
