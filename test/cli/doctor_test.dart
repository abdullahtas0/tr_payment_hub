import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tr_payment_hub/src/cli/cli.dart';
import 'package:tr_payment_hub/src/cli/console.dart';
import 'package:tr_payment_hub/src/cli/doctor/doctor.dart';
import 'package:tr_payment_hub/src/version.dart';

const _fixtures = 'test/fixtures/doctor';

Future<(int, String)> _doctor(List<String> args) async {
  final out = StringBuffer();
  final code = await runTrph(
    ['doctor', ...args],
    console: Console(out: out, err: out, color: false),
    environment: const {},
  );
  return (code, out.toString());
}

List<String> _errors(List<DoctorFinding> findings) => [
  for (final f in findings)
    if (f.severity == DoctorSeverity.error) f.message,
];

void main() {
  group('trph doctor --ci', () {
    test('a good config exits 0', () async {
      final (code, out) = await _doctor([
        '--ci',
        '--env-file',
        '$_fixtures/good.env',
        '--lockfile',
        '$_fixtures/missing.lock',
      ]);
      expect(code, 0, reason: out);
      expect(out, contains('0 error(s)'));
    });

    test('a bad config exits 1 and names every problem', () async {
      final (code, out) = await _doctor([
        '--ci',
        '--env-file',
        '$_fixtures/bad.env',
        '--lockfile',
        '$_fixtures/pubspec_320.lock',
      ]);
      expect(code, 1, reason: out);
      expect(out, contains('✗ Live iyzico keys with sandbox mode'));
      expect(out, contains('✗ Callback URL is plain http://'));
      expect(out, contains('✗ Log masking is off'));
      expect(out, contains('✗ TRPH_WEBHOOK_SECRET is 5 bytes'));
      expect(
        out,
        contains('✗ tr_payment_hub 3.2.0 is affected by GHSA-3mjv-wmmq-j534'),
      );
      expect(out, contains('! Mock mode'));
    });

    test('without --ci errors are reported but exit 0', () async {
      final (code, out) = await _doctor(['--env-file', '$_fixtures/bad.env']);
      expect(code, 0);
      expect(out, contains('✗'));
    });

    test('a missing explicit env file is a usage error', () async {
      final (code, _) = await _doctor(['--env-file', '$_fixtures/nope.env']);
      expect(code, 64);
    });
  });

  group('Doctor', () {
    final good = parseEnvFile(File('$_fixtures/good.env').readAsStringSync());

    test('parses .env files', () {
      expect(
        good['TRPH_IYZICO_SECRET_KEY'],
        'sandbox-doctor-fixture-secret-key',
      );
      expect(good['TRPH_WEBHOOK_SECRET'], hasLength(32));
      expect(good.containsKey('# A sound sandbox setup'), isFalse);
    });

    test('sandbox keys in live mode are an error', () async {
      final findings = await Doctor(
        env: {...good, 'TRPH_SANDBOX': 'false'},
      ).run();
      expect(_errors(findings), [
        contains('Sandbox iyzico keys with live mode'),
      ]);
    });

    test('a local http callback is only a warning', () async {
      final findings = await Doctor(
        env: {...good, 'TRPH_PUBLIC_BASE_URL': 'http://localhost:8080/'},
      ).run();
      expect(_errors(findings), isEmpty);
    });

    test('PayTR needs all three credentials', () async {
      final findings = await Doctor(
        env: {...good, 'TRPH_PROVIDER': 'paytr', 'TRPH_PAYTR_MERCHANT_ID': '1'},
      ).run();
      expect(_errors(findings), [
        contains('TRPH_PAYTR_MERCHANT_KEY, TRPH_PAYTR_MERCHANT_SALT'),
      ]);
    });

    test('--online requests the callback URL', () async {
      Uri? requested;
      final reachable = await Doctor(
        env: good,
        client: MockClient((r) async {
          requested = r.url;
          return http.Response('', 404);
        }),
      ).run(online: true);
      expect(_errors(reachable), isEmpty);
      expect(
        requested.toString(),
        'https://api.shop.test/pay/v1/providers/iyzico/callback',
      );

      final unreachable = await Doctor(
        env: good,
        client: MockClient((_) => throw http.ClientException('refused')),
      ).run(online: true);
      expect(_errors(unreachable), [contains('not reachable')]);
    });

    test('versions', () {
      expect(Doctor.compareVersions('3.2.0', '3.2.0'), 0);
      expect(Doctor.compareVersions('3.1.9', '3.2.0'), lessThan(0));
      expect(Doctor.compareVersions('3.2.1', '3.2.0'), greaterThan(0));
      expect(Doctor.compareVersions('4.0.0-dev.1', '3.2.0'), greaterThan(0));
      expect(Doctor.compareVersions('4.0.0-dev.1', '4.0.0'), lessThan(0));
      expect(
        Doctor.lockedVersion(
          File('$_fixtures/pubspec_320.lock').readAsStringSync(),
        ),
        '3.2.0',
      );
    });

    test('the running version has no advisory', () async {
      final findings = await Doctor(env: good).run();
      expect(
        findings.map((f) => f.message),
        contains('tr_payment_hub $packageVersion has no known advisory.'),
      );
    });
  });
}
