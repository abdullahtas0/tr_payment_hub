import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';
import 'package:yaml/yaml.dart';

/// Minimal validator for the subset of OpenAPI 3.1 used in
/// protocol/openapi.yaml: type, required, properties,
/// additionalProperties, items, enum, $ref, format: date-time.
class _Schema {
  _Schema(this.root);

  final Map<String, dynamic> root;

  Map<String, dynamic> resolve(Map<String, dynamic> schema) {
    final ref = schema[r'$ref'] as String?;
    if (ref == null) return schema;
    var node = root as Object?;
    for (final part in ref.substring(2).split('/')) {
      node = (node! as Map<String, dynamic>)[part];
    }
    return resolve(node! as Map<String, dynamic>);
  }

  List<String> validate(Object? value, Map<String, dynamic> schema, String at) {
    final s = resolve(schema);
    final errors = <String>[];
    final enumValues = s['enum'] as List?;
    if (enumValues != null && !enumValues.contains(value)) {
      errors.add('$at: $value not in $enumValues');
    }
    switch (s['type']) {
      case 'object':
        if (value is! Map) return ['$at: expected object'];
        for (final r in (s['required'] as List?) ?? const []) {
          if (!value.containsKey(r)) errors.add('$at: missing $r');
        }
        final props = (s['properties'] as Map?) ?? const {};
        final additional = s['additionalProperties'];
        for (final MapEntry(:key, value: v) in value.entries) {
          final p = props[key];
          if (p != null) {
            errors.addAll(
              validate(v, (p as Map).cast<String, dynamic>(), '$at.$key'),
            );
          } else if (additional == false) {
            errors.add('$at: unexpected property $key');
          } else if (additional is Map) {
            errors.addAll(
              validate(v, additional.cast<String, dynamic>(), '$at.$key'),
            );
          }
        }
      case 'array':
        if (value is! List) return ['$at: expected array'];
        final items = (s['items'] as Map).cast<String, dynamic>();
        for (final (i, v) in value.indexed) {
          errors.addAll(validate(v, items, '$at[$i]'));
        }
      case 'string':
        if (value is! String) return ['$at: expected string'];
        if (s['format'] == 'date-time' && DateTime.tryParse(value) == null) {
          errors.add('$at: not a date-time');
        }
      case 'integer':
        if (value is! int) errors.add('$at: expected integer');
    }
    return errors;
  }

  List<String> check(Object? json, String component) => validate(
    jsonDecode(jsonEncode(json)),
    {r'$ref': '#/components/schemas/$component'},
    component,
  );
}

Object? _plain(Object? yaml) => switch (yaml) {
  YamlMap() => {
    for (final e in yaml.entries) e.key.toString(): _plain(e.value),
  },
  YamlList() => [for (final e in yaml) _plain(e)],
  _ => yaml,
};

void main() {
  final schema = _Schema(
    _plain(loadYaml(File('protocol/openapi.yaml').readAsStringSync()))!
        as Map<String, dynamic>,
  );

  final session = CheckoutSession(
    id: 'cs_1',
    orderId: 'ORDER-42',
    status: PaymentStatus.requiresAction,
    amount: const Money.minor(15050, Currency.tryLira),
    provider: ProviderType.paytr,
    nextAction: const NextAction.redirect(
      'https://www.paytr.com/odeme/guvenli/tok',
    ),
    createdAt: DateTime.utc(2026, 12, 7, 10),
    expiresAt: DateTime.utc(2026, 12, 7, 10, 30),
  );

  final create = CreateSessionRequest(
    orderId: 'ORDER-42',
    amount: const Money.minor(15050, Currency.tryLira),
    buyer: FakeBuyerInfo.standard(),
    basket: [FakeBasketItem.physical(price: 150.5)],
    returnUrl: 'https://shop.test/return',
    idempotencyKey: 'idem-1',
    providerHint: ProviderType.iyzico,
  );

  test('openapi.yaml declares every protocol path', () {
    final paths = (schema.root['paths'] as Map).keys;
    expect(
      paths,
      containsAll([
        '/v1/sessions',
        '/v1/sessions/{id}',
        '/v1/sessions/{id}/refunds',
        '/v1/providers/{provider}/callback',
        '/v1/capabilities',
      ]),
    );
  });

  test('no protocol schema can carry card data', () {
    // The hosted flow never moves a card number or CVV through the app or
    // the merchant backend, so no protocol message has a field for one.
    final cardField = RegExp(
      r'card|^pan$|cvv|cvc|expir[ey](Month|Year)|holderName',
      caseSensitive: false,
    );
    void walk(Object? node, String path) {
      if (node is Map) {
        final properties = node['properties'];
        if (properties is Map) {
          for (final name in properties.keys.cast<String>()) {
            expect(cardField.hasMatch(name), isFalse, reason: '$path.$name');
          }
        }
        node.forEach((k, v) => walk(v, '$path/$k'));
      } else if (node is List) {
        for (final v in node) {
          walk(v, path);
        }
      }
    }

    walk(schema.root['components'], 'components');
    for (final json in [session.toJson(), create.toJson()]) {
      expect(jsonEncode(json), isNot(contains(RegExp('"(card|cvv|pan)'))));
    }
  });

  group('JSON round trip', () {
    test('CheckoutSession', () {
      final back = CheckoutSession.fromJson(
        jsonDecode(jsonEncode(session)) as Map<String, dynamic>,
      );
      expect(back.toJson(), session.toJson());
      expect(back.status, PaymentStatus.requiresAction);
      expect(back.nextAction, session.nextAction);
    });

    test('CreateSessionRequest', () {
      final back = CreateSessionRequest.fromJson(
        jsonDecode(jsonEncode(create)) as Map<String, dynamic>,
      );
      expect(back.toJson(), create.toJson());
    });

    test('CreateRefundRequest', () {
      const refund = CreateRefundRequest(
        idempotencyKey: 'r1',
        amount: Money.minor(500, Currency.tryLira),
        reason: 'damaged',
      );
      expect(
        CreateRefundRequest.fromJson(
          jsonDecode(jsonEncode(refund)) as Map<String, dynamic>,
        ).toJson(),
        refund.toJson(),
      );
    });

    test('WebhookEvent', () {
      final event = WebhookEvent(
        id: 'evt_1',
        type: WebhookEventType.sessionSucceeded,
        data: session.copyWith(
          status: PaymentStatus.succeeded,
          nextAction: const NextAction.none(),
        ),
        createdAt: DateTime.utc(2026, 12, 7, 10, 5),
      );
      final json = jsonDecode(jsonEncode(event)) as Map<String, dynamic>;
      expect(json['type'], 'session.succeeded');
      expect(WebhookEvent.fromJson(json).toJson(), event.toJson());
    });
  });

  group('JSON matches the OpenAPI schema', () {
    test('CheckoutSession', () {
      expect(schema.check(session.toJson(), 'CheckoutSession'), isEmpty);
      expect(
        schema.check(
          session
              .copyWith(
                status: PaymentStatus.partiallyRefunded,
                refundedAmount: const Money.minor(100, Currency.tryLira),
                failureCode: 'x',
              )
              .toJson(),
          'CheckoutSession',
        ),
        isEmpty,
      );
    });

    test('CreateSessionRequest', () {
      expect(schema.check(create.toJson(), 'CreateSessionRequest'), isEmpty);
    });

    test('WebhookEvent', () {
      final event = WebhookEvent(
        id: 'evt_1',
        type: WebhookEventType.sessionFailed,
        data: session,
        createdAt: DateTime.utc(2026),
      );
      expect(schema.check(event.toJson(), 'WebhookEvent'), isEmpty);
    });

    test('the validator catches mistakes', () {
      final bad = session.toJson()
        ..remove('id')
        ..['status'] = 'paid'
        ..['extra'] = 1;
      expect(schema.check(bad, 'CheckoutSession'), hasLength(3));
    });

    test('every PaymentStatus value is in the schema enum', () {
      final status = schema.resolve({
        r'$ref': '#/components/schemas/PaymentStatus',
      });
      final values = status['enum'] as List;
      expect(values, PaymentStatus.values.map((s) => s.name).toList());
    });
  });

  group('Trph-Signature', () {
    const secret = 'whsec_test';
    const body = '{"id":"evt_1"}';
    final at = DateTime.utc(2026, 12, 7, 10);

    test('signs t=<unix>,v1=<hmac of "t.body">', () {
      final header = WebhookSignature.sign(
        secret: secret,
        body: body,
        timestamp: at,
      );
      // Computed independently: HMAC_SHA256("whsec_test", "1796637600." + body)
      expect(header, 't=1796637600,v1=${WebhookSignatureTestVector.expected}');
      expect(
        WebhookSignature.verify(
          secret: secret,
          body: body,
          headerValue: header,
          now: at.add(const Duration(minutes: 4)),
        ),
        isTrue,
      );
    });

    test('rejects tampering, wrong secret, old timestamps, bad headers', () {
      final header = WebhookSignature.sign(
        secret: secret,
        body: body,
        timestamp: at,
      );
      bool ok(String h, {String b = body, String s = secret, DateTime? now}) =>
          WebhookSignature.verify(
            secret: s,
            body: b,
            headerValue: h,
            now: now ?? at,
          );
      expect(ok(header, b: '{"id":"evt_2"}'), isFalse);
      expect(ok(header, s: 'other'), isFalse);
      expect(ok(header, now: at.add(const Duration(minutes: 6))), isFalse);
      expect(ok(header, now: at.subtract(const Duration(minutes: 6))), isFalse);
      expect(ok('v1=abc'), isFalse);
      expect(ok(''), isFalse);
    });
  });
}

abstract final class WebhookSignatureTestVector {
  static const expected =
      '3ec60a3ec7e6cf86d01a79dcd8ad6849191479154938ef6c23223c1cb66f52cf';
}
