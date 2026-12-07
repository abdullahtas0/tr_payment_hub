import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tr_payment_hub/tr_payment_hub.dart';
import 'package:tr_payment_hub_flutter/tr_payment_hub_flutter.dart';

/// A product shown in the app. The price is for display; the shop backend
/// computes the amount it charges.
class Product {
  const Product(this.id, this.name, this.displayPrice);

  final String id;
  final String name;
  final Money displayPrice;
}

const products = [
  Product('book', 'Kitap', Money.minor(18000, Currency.tryLira)),
  Product('pen', 'Kalem', Money.minor(3325, Currency.tryLira)),
];

/// An order as the backend returns it.
class ShopOrder {
  const ShopOrder(this.id, this.amount);

  final String id;
  final Money amount;
}

/// Calls the shop backend (example/server). Authentication of your users
/// (e.g. a bearer token) goes into [headers].
class ShopApi {
  ShopApi(this.baseUrl, {this.headers = const {}, http.Client? client})
    : _http = client ?? http.Client();

  final Uri baseUrl;
  final Map<String, String> headers;
  final http.Client _http;

  /// The protocol endpoints of the backend, for TrCheckout.
  Uri get paymentsUrl => baseUrl.resolve('pay/');

  /// Reads checkout sessions for TrCheckout, with the same headers.
  TrCheckoutClient get checkoutClient => TrCheckoutClient(
    baseUrl: paymentsUrl,
    authHeaders: headers,
    httpClient: _http,
  );

  /// Where the hosted page returns to.
  Uri get returnUrl => baseUrl.resolve('return');

  Future<ShopOrder> createOrder(Map<String, int> quantities) async {
    final json = await _post('orders', {
      'items': [
        for (final MapEntry(key: id, value: quantity) in quantities.entries)
          if (quantity > 0) {'productId': id, 'quantity': quantity},
      ],
    });
    return ShopOrder(
      json['orderId'] as String,
      Money.fromJson(json['amount'] as Map<String, dynamic>),
    );
  }

  /// Creates the checkout session of [orderId] and returns its id.
  Future<String> checkout(String orderId, {ProviderType? provider}) async {
    final json = await _post('orders/$orderId/checkout', {
      'provider': ?provider?.name,
      'returnUrl': returnUrl.toString(),
      'idempotencyKey': 'checkout-$orderId',
    });
    return json['id'] as String;
  }

  Future<Map<String, dynamic>> _post(String path, Object body) async {
    final response = await _http.post(
      baseUrl.resolve(path),
      headers: {...headers, 'content-type': 'application/json'},
      body: jsonEncode(body),
    );
    if (response.statusCode >= 300) {
      throw ShopApiException(response.statusCode, response.body);
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }
}

class ShopApiException implements Exception {
  const ShopApiException(this.statusCode, this.body);

  final int statusCode;
  final String body;

  @override
  String toString() => 'ShopApiException($statusCode): $body';
}
