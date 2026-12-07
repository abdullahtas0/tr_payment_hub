import 'package:test/test.dart';
import 'package:tr_payment_hub/tr_payment_hub.dart';

void main() {
  const tl = Currency.tryLira;

  group('Money', () {
    test('parse and minor are equivalent', () {
      expect(Money.parse('1.50', tl), const Money.minor(150, tl));
      expect(Money.parse('1,50', tl), const Money.minor(150, tl));
      expect(Money.parse('1000', tl), const Money.minor(100000, tl));
      expect(Money.parse('0.01', tl), const Money.minor(1, tl));
      expect(Money.parse('0.1', tl), const Money.minor(10, tl));
    });

    test('0.10 + 0.20 is exactly 0.30', () {
      final sum = Money.parse('0.10', tl) + Money.parse('0.20', tl);
      expect(sum, Money.parse('0.30', tl));
      expect(sum.minor, 30);
    });

    test('subtraction and comparison', () {
      const a = Money.minor(500, tl);
      const b = Money.minor(150, tl);
      expect(a - b, const Money.minor(350, tl));
      expect(a.compareTo(b), greaterThan(0));
      expect(b < a, isTrue);
    });

    test('rejects more than two fraction digits and garbage', () {
      expect(
        () => Money.parse('1.505', tl),
        throwsA(isA<ValidationException>()),
      );
      expect(() => Money.parse('abc', tl), throwsA(isA<ValidationException>()));
      expect(
        () => Money.parse('1.000,50', tl),
        throwsA(isA<ValidationException>()),
      );
    });

    test('mixing currencies throws', () {
      expect(
        () => const Money.minor(1, tl) + const Money.minor(1, Currency.usd),
        throwsArgumentError,
      );
    });

    test('JSON round trip', () {
      const m = Money.minor(12345, Currency.eur);
      expect(m.toJson(), {'minor': 12345, 'currency': 'EUR'});
      expect(Money.fromJson(m.toJson()), m);
    });
  });

  group('provider formats', () {
    final table = <String, Money>{
      '1,50': Money.parse('1,50', tl),
      '0,10+0,20': Money.parse('0,10', tl) + Money.parse('0,20', tl),
      '1000': Money.parse('1000', tl),
      '0,01': Money.parse('0,01', tl),
    };
    final expected = <String, (String, String, String)>{
      // (formatPaytrKurus, formatPaytrDecimal, formatIyzico)
      '1,50': ('150', '1.50', '1.5'),
      '0,10+0,20': ('30', '0.30', '0.3'),
      '1000': ('100000', '1000.00', '1000'),
      '0,01': ('1', '0.01', '0.01'),
    };

    for (final entry in table.entries) {
      test('${entry.key} TL', () {
        final (kurus, decimal, iyzico) = expected[entry.key]!;
        expect(PaymentUtils.formatPaytrKurus(entry.value), kurus);
        expect(PaymentUtils.formatPaytrDecimal(entry.value), decimal);
        expect(PaymentUtils.formatIyzico(entry.value), iyzico);
      });
    }
  });
}
