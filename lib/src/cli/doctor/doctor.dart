import 'dart:async';

import 'package:http/http.dart' as http;

import '../../version.dart';

/// Severity of a doctor finding.
enum DoctorSeverity {
  /// Fine.
  ok,

  /// Worth a look; not an error.
  warning,

  /// Must be fixed.
  error,
}

/// One doctor result line.
final class DoctorFinding {
  /// Creates a finding.
  const DoctorFinding(this.severity, this.message);

  /// Severity.
  final DoctorSeverity severity;

  /// Description.
  final String message;
}

/// Environment variables `trph doctor` reads (from `.env` or the process
/// environment).
abstract final class DoctorEnv {
  /// `iyzico` or `paytr`.
  static const provider = 'TRPH_PROVIDER';

  /// `true` for sandbox / test mode.
  static const sandbox = 'TRPH_SANDBOX';

  /// iyzico API key.
  static const iyzicoApiKey = 'TRPH_IYZICO_API_KEY';

  /// iyzico secret key.
  static const iyzicoSecretKey = 'TRPH_IYZICO_SECRET_KEY';

  /// PayTR merchant id.
  static const paytrMerchantId = 'TRPH_PAYTR_MERCHANT_ID';

  /// PayTR merchant key.
  static const paytrMerchantKey = 'TRPH_PAYTR_MERCHANT_KEY';

  /// PayTR merchant salt.
  static const paytrMerchantSalt = 'TRPH_PAYTR_MERCHANT_SALT';

  /// Public base URL of the payment server (provider callbacks go to
  /// `<url>/v1/providers/<provider>/callback`).
  static const publicBaseUrl = 'TRPH_PUBLIC_BASE_URL';

  /// Merchant webhook signing secret.
  static const webhookSecret = 'TRPH_WEBHOOK_SECRET';

  /// `false` turns log masking off.
  static const logMasking = 'TRPH_LOG_MASKING';

  /// Provider base URL override (`trph mock`).
  static const baseUrlOverride = 'TRPH_BASE_URL_OVERRIDE';
}

/// Versions with a published security advisory.
const knownVulnerable = [
  (
    advisory: 'GHSA-3mjv-wmmq-j534',
    upTo: '3.2.0',
    summary: 'unverified PayTR/Sipay/Param/iyzico callbacks',
  ),
];

/// Configuration checks of `trph doctor`.
class Doctor {
  /// Creates a doctor for [env]. [lockfile] is the project's
  /// `pubspec.lock` (its `tr_payment_hub` version is checked; without it
  /// the running version is).
  Doctor({required this.env, this.lockfile, http.Client? client})
    : _client = client;

  /// Variables.
  final Map<String, String> env;

  /// Contents of `pubspec.lock`, if any.
  final String? lockfile;

  final http.Client? _client;

  String? _get(String key) {
    final value = env[key]?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  bool? _bool(String key) => switch (_get(key)?.toLowerCase()) {
    'true' || '1' || 'yes' => true,
    'false' || '0' || 'no' => false,
    _ => null,
  };

  /// Runs every check; [online] also requests the callback URL.
  Future<List<DoctorFinding>> run({bool online = false}) async => [
    ..._credentials(),
    ..._callbackUrl(),
    if (online) await _reachable(),
    _logMasking(),
    _webhookSecret(),
    _version(),
    if (_get(DoctorEnv.baseUrlOverride) case final url?)
      DoctorFinding(
        DoctorSeverity.warning,
        'Mock mode: provider requests go to $url '
        '(${DoctorEnv.baseUrlOverride}); never deploy this.',
      ),
  ];

  List<DoctorFinding> _credentials() {
    final provider = _get(DoctorEnv.provider)?.toLowerCase();
    final sandbox = _bool(DoctorEnv.sandbox);
    final findings = <DoctorFinding>[];
    if (provider == null) {
      return [
        const DoctorFinding(
          DoctorSeverity.error,
          '${DoctorEnv.provider} is not set (iyzico or paytr).',
        ),
      ];
    }
    if (sandbox == null) {
      findings.add(
        const DoctorFinding(
          DoctorSeverity.warning,
          '${DoctorEnv.sandbox} is not set; the providers default to sandbox.',
        ),
      );
    }
    switch (provider) {
      case 'iyzico':
        final key = _get(DoctorEnv.iyzicoApiKey);
        final secret = _get(DoctorEnv.iyzicoSecretKey);
        if (key == null || secret == null) {
          findings.add(
            const DoctorFinding(
              DoctorSeverity.error,
              'iyzico credentials missing (${DoctorEnv.iyzicoApiKey}, '
              '${DoctorEnv.iyzicoSecretKey}).',
            ),
          );
          break;
        }
        // Heuristic: iyzico sandbox keys carry a "sandbox-" prefix, as in
        // the sandbox example of
        // https://docs.iyzico.com/en/advanced/response-signature-validation.
        final sandboxKey =
            key.startsWith('sandbox-') && secret.startsWith('sandbox-');
        if ((sandbox ?? true) && !sandboxKey) {
          findings.add(
            const DoctorFinding(
              DoctorSeverity.error,
              'Live iyzico keys with sandbox mode: requests go to the '
              'sandbox and fail, or keys leak into a test setup.',
            ),
          );
        } else if (sandbox == false && sandboxKey) {
          findings.add(
            const DoctorFinding(
              DoctorSeverity.error,
              'Sandbox iyzico keys with live mode '
              '(${DoctorEnv.sandbox}=false).',
            ),
          );
        } else {
          findings.add(
            DoctorFinding(
              DoctorSeverity.ok,
              'iyzico ${sandboxKey ? 'sandbox' : 'live'} keys match the mode.',
            ),
          );
        }
      case 'paytr':
        final missing = [
          DoctorEnv.paytrMerchantId,
          DoctorEnv.paytrMerchantKey,
          DoctorEnv.paytrMerchantSalt,
        ].where((k) => _get(k) == null);
        findings.add(
          missing.isEmpty
              ? const DoctorFinding(
                  DoctorSeverity.ok,
                  'PayTR credentials are set (PayTR keys do not show '
                  'test or live; test mode follows ${DoctorEnv.sandbox}).',
                )
              : DoctorFinding(
                  DoctorSeverity.error,
                  'PayTR credentials missing (${missing.join(', ')}).',
                ),
        );
      default:
        findings.add(
          DoctorFinding(
            DoctorSeverity.error,
            '${DoctorEnv.provider}=$provider is not iyzico or paytr.',
          ),
        );
    }
    return findings;
  }

  List<DoctorFinding> _callbackUrl() {
    final raw = _get(DoctorEnv.publicBaseUrl);
    if (raw == null) {
      return [
        const DoctorFinding(
          DoctorSeverity.error,
          '${DoctorEnv.publicBaseUrl} is not set; providers cannot reach '
          'the callback.',
        ),
      ];
    }
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return [
        DoctorFinding(
          DoctorSeverity.error,
          '${DoctorEnv.publicBaseUrl} is not an absolute URL: $raw',
        ),
      ];
    }
    const local = {'localhost', '127.0.0.1', '::1', '10.0.2.2'};
    if (uri.scheme == 'http') {
      return [
        if (local.contains(uri.host))
          const DoctorFinding(
            DoctorSeverity.warning,
            'Callback URL is plain http:// on a local host (fine for '
            'trph mock, unreachable for real providers).',
          )
        else
          DoctorFinding(
            DoctorSeverity.error,
            'Callback URL is plain http://: $raw. Use https://.',
          ),
      ];
    }
    return [DoctorFinding(DoctorSeverity.ok, 'Callback URL uses https: $raw')];
  }

  Future<DoctorFinding> _reachable() async {
    final raw = _get(DoctorEnv.publicBaseUrl);
    final provider = _get(DoctorEnv.provider) ?? 'iyzico';
    final base = raw == null ? null : Uri.tryParse(raw);
    if (base == null || !base.hasScheme) {
      return const DoctorFinding(
        DoctorSeverity.error,
        'Callback URL not checked online: no valid base URL.',
      );
    }
    final url = base.resolve(
      '${base.path.endsWith('/') ? '' : '${base.path}/'}'
      'v1/providers/$provider/callback',
    );
    final client = _client ?? http.Client();
    try {
      final response = await client
          .get(url)
          .timeout(const Duration(seconds: 10));
      return DoctorFinding(
        DoctorSeverity.ok,
        'Callback URL answers (HTTP ${response.statusCode}): $url',
      );
    } on Object catch (e) {
      return DoctorFinding(
        DoctorSeverity.error,
        'Callback URL is not reachable: $url ($e)',
      );
    } finally {
      if (_client == null) client.close();
    }
  }

  DoctorFinding _logMasking() => _bool(DoctorEnv.logMasking) == false
      ? const DoctorFinding(
          DoctorSeverity.error,
          'Log masking is off (${DoctorEnv.logMasking}=false): card data and '
          'keys can end up in logs.',
        )
      : const DoctorFinding(DoctorSeverity.ok, 'Log masking is on.');

  DoctorFinding _webhookSecret() {
    final secret = _get(DoctorEnv.webhookSecret);
    if (secret == null) {
      return const DoctorFinding(
        DoctorSeverity.warning,
        '${DoctorEnv.webhookSecret} is not set; merchant webhooks are not '
        'signed.',
      );
    }
    final bytes = secret.codeUnits.length;
    return bytes < 32
        ? DoctorFinding(
            DoctorSeverity.error,
            '${DoctorEnv.webhookSecret} is $bytes bytes; use at least 32 '
            'random bytes.',
          )
        : const DoctorFinding(
            DoctorSeverity.ok,
            'Webhook secret is long enough.',
          );
  }

  DoctorFinding _version() {
    final version = lockedVersion(lockfile) ?? packageVersion;
    for (final v in knownVulnerable) {
      if (compareVersions(version, v.upTo) <= 0) {
        return DoctorFinding(
          DoctorSeverity.error,
          'tr_payment_hub $version is affected by ${v.advisory} '
          '(${v.summary}); upgrade to a newer version.',
        );
      }
    }
    return DoctorFinding(
      DoctorSeverity.ok,
      'tr_payment_hub $version has no known advisory.',
    );
  }

  /// The `tr_payment_hub` version in a `pubspec.lock`, if any.
  static String? lockedVersion(String? lockfile) {
    if (lockfile == null) return null;
    final match = RegExp(
      r'^  tr_payment_hub:\n(?:    .*\n)*?    version: "([^"]+)"',
      multiLine: true,
    ).firstMatch(lockfile);
    return match?.group(1);
  }

  /// Compares two semantic versions (a pre-release sorts before its
  /// release).
  static int compareVersions(String a, String b) {
    (List<int>, String) parse(String v) {
      final dash = v.indexOf('-');
      final core = dash < 0 ? v : v.substring(0, dash);
      final pre = dash < 0 ? '' : v.substring(dash + 1);
      final parts = core.split('+').first.split('.');
      return (
        [
          for (var i = 0; i < 3; i++)
            int.tryParse(parts.elementAtOrNull(i) ?? '') ?? 0,
        ],
        pre,
      );
    }

    final (ca, pa) = parse(a);
    final (cb, pb) = parse(b);
    for (var i = 0; i < 3; i++) {
      if (ca[i] != cb[i]) return ca[i].compareTo(cb[i]);
    }
    if (pa == pb) return 0;
    if (pa.isEmpty) return 1;
    if (pb.isEmpty) return -1;
    return pa.compareTo(pb);
  }
}

/// Parses a `.env` file (`KEY=value`, `export KEY=value`, `#` comments,
/// optional single or double quotes).
Map<String, String> parseEnvFile(String contents) {
  final result = <String, String>{};
  for (var line in contents.split('\n')) {
    line = line.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('export ')) line = line.substring(7).trim();
    final i = line.indexOf('=');
    if (i <= 0) continue;
    var value = line.substring(i + 1).trim();
    if (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'")))) {
      value = value.substring(1, value.length - 1);
    }
    result[line.substring(0, i).trim()] = value;
  }
  return result;
}
