// Regenerates the table in doc/verification.md.
//
// * KAT: vectors per operation, counted from test/fixtures/kat/*.json.
// * mock: whether `trph mock` emulates the operation.
// * sandbox: date of the last passing run against the provider's real
//   sandbox, kept in doc/verification.json and updated from a report.
//
// Usage:
//   dart run tool/update_verification.dart [--report sandbox_report.json]
//   dart run tool/update_verification.dart --check
//
// Report format (written by the sandbox tests in test/integration):
//   {"results": [{"provider": "iyzico", "operation": "cf_initialize",
//                 "passed": true, "date": "2026-12-07"}]}
import 'dart:convert';
import 'dart:io';

const _doc = 'doc/verification.md';
const _state = 'doc/verification.json';
const _start = '<!-- verification:start -->';
const _end = '<!-- verification:end -->';

class Row {
  const Row(
    this.provider,
    this.operation,
    this.label,
    this.source, {
    this.kat = const [],
    this.mock = false,
  });

  final String provider;
  final String operation;
  final String label;
  final String source;

  /// KAT fixture `operation` names covering this row.
  final List<String> kat;
  final bool mock;
}

const rows = [
  Row(
    'iyzico',
    'auth_header',
    '`IYZWSv2` request signing',
    'https://docs.iyzico.com/en/getting-started/preliminaries/authentication/hmacsha256-auth',
    kat: ['auth_header_v2'],
    mock: true,
  ),
  Row(
    'iyzico',
    'cf_initialize',
    'Checkout Form initialize',
    'https://docs.iyzico.com/en/payment-methods/checkoutform/cf-implementation/cf-initialize',
    mock: true,
  ),
  Row(
    'iyzico',
    'cf_retrieve',
    'Checkout Form retrieve (callback)',
    'https://docs.iyzico.com/en/payment-methods/checkoutform/cf-implementation/cf-retrieve',
    mock: true,
  ),
  Row(
    'iyzico',
    'response_signature',
    'Response `signature` validation',
    'https://docs.iyzico.com/en/advanced/response-signature-validation',
    kat: ['response_signature'],
    mock: true,
  ),
  Row(
    'iyzico',
    'threeds_callback_signature',
    '3DS callback signature',
    'https://docs.iyzico.com/en/advanced/response-signature-validation',
    kat: ['callback_signature'],
  ),
  Row(
    'iyzico',
    'refund',
    'Refund',
    'https://docs.iyzico.com/en/advanced/refund-and-cancel',
    mock: true,
  ),
  Row(
    'iyzico',
    'cancel',
    'Cancel',
    'https://docs.iyzico.com/en/advanced/refund-and-cancel',
    mock: true,
  ),
  Row(
    'iyzico',
    'webhook_signature',
    'Webhook `X-IYZ-SIGNATURE-V3`',
    'https://docs.iyzico.com/en/advanced/webhook',
    kat: ['webhook_signature_v3'],
  ),
  Row(
    'paytr',
    'iframe_token',
    'iFrame token',
    'https://dev.paytr.com/iframe-api/iframe-api-1-adim',
    kat: ['iframe_token'],
    mock: true,
  ),
  Row(
    'paytr',
    'notification',
    'Notification (callback) hash',
    'https://dev.paytr.com/iframe-api/iframe-api-2-adim',
    kat: ['callback_hash'],
    mock: true,
  ),
  Row(
    'paytr',
    'status_query',
    'Status query',
    'https://dev.paytr.com/durum-sorgu',
    kat: ['status_token'],
    mock: true,
  ),
  Row(
    'paytr',
    'refund',
    'Refund',
    'https://dev.paytr.com/iade-api',
    kat: ['refund_token'],
    mock: true,
  ),
  Row(
    'paytr',
    'installments',
    'Installment rates',
    'https://dev.paytr.com/direkt-api/taksit-sorgulama',
    kat: ['installment_token'],
  ),
  Row(
    'paytr',
    'bin_query',
    'BIN query',
    'https://dev.paytr.com/direkt-api/bin-sorgulama-servisi',
    kat: ['bin_token'],
  ),
  Row(
    'paytr',
    'card_storage',
    'Card storage (list, delete)',
    'https://dev.paytr.com/direkt-api/kart-saklama-api/kayitli-kart-listesi',
    kat: ['capi_list_token', 'capi_delete_token'],
  ),
  Row(
    'paytr',
    'direct_api',
    'Direct API payment (experimental)',
    'https://dev.paytr.com/direkt-api/direkt-api-1-adim',
    kat: ['direct_token'],
  ),
];

Map<String, int> _katCounts() {
  final counts = <String, int>{};
  for (final provider in {for (final r in rows) r.provider}) {
    final file = File('test/fixtures/kat/$provider.json');
    final decoded = jsonDecode(file.readAsStringSync());
    final vectors = decoded is List
        ? decoded
        : (decoded as Map<String, dynamic>)['vectors'] as List;
    for (final v in vectors.cast<Map<String, dynamic>>()) {
      final key = '$provider/${v['operation']}';
      counts[key] = (counts[key] ?? 0) + 1;
    }
  }
  return counts;
}

Map<String, String> _readState() {
  final file = File(_state);
  if (!file.existsSync()) return {};
  final decoded = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  return {
    for (final e in (decoded['sandbox'] as Map<String, dynamic>).entries)
      e.key: e.value as String,
  };
}

String _writeState(Map<String, String> sandbox) {
  final sorted = Map.fromEntries(
    sandbox.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );
  return '${const JsonEncoder.withIndent('  ').convert({'sandbox': sorted})}\n';
}

void _applyReport(Map<String, String> sandbox, String path) {
  final report =
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  final known = {for (final r in rows) '${r.provider}/${r.operation}'};
  for (final result
      in (report['results'] as List).cast<Map<String, dynamic>>()) {
    final key = '${result['provider']}/${result['operation']}';
    if (!known.contains(key)) {
      throw FormatException('Unknown operation in report: $key');
    }
    if (result['passed'] == true) {
      final date = result['date'] as String;
      DateTime.parse(date);
      sandbox[key] = date;
    }
  }
}

String renderTable(Map<String, String> sandbox) {
  final kat = _katCounts();
  final b = StringBuffer()
    ..writeln('| Provider | Operation | KAT | Mock | Real sandbox | Docs |')
    ..writeln('|---|---|---|---|---|---|');
  for (final r in rows) {
    final vectors = r.kat.fold<int>(
      0,
      (sum, op) => sum + (kat['${r.provider}/$op'] ?? 0),
    );
    final provider = r.provider == 'iyzico' ? 'iyzico' : 'PayTR';
    b.writeln(
      '| $provider | ${r.label} '
      '| ${vectors == 0 ? '–' : '✓ $vectors'} '
      '| ${r.mock ? '✓' : '–'} '
      '| ${sandbox['${r.provider}/${r.operation}'] ?? 'pending'} '
      '| [docs](${r.source}) |',
    );
  }
  return b.toString();
}

void main(List<String> args) {
  final check = args.contains('--check');
  final reportIndex = args.indexOf('--report');
  final sandbox = _readState();
  if (reportIndex >= 0) _applyReport(sandbox, args[reportIndex + 1]);

  final docFile = File(_doc);
  final doc = docFile.readAsStringSync();
  final from = doc.indexOf(_start);
  final to = doc.indexOf(_end);
  if (from < 0 || to < from) {
    stderr.writeln('$_doc has no verification markers.');
    exitCode = 2;
    return;
  }
  final updated =
      '${doc.substring(0, from + _start.length)}\n'
      '${renderTable(sandbox)}'
      '${doc.substring(to)}';
  final state = _writeState(sandbox);

  if (check) {
    final stateFile = File(_state);
    final current = stateFile.existsSync() ? stateFile.readAsStringSync() : '';
    if (updated != doc || state != current) {
      stderr.writeln(
        '$_doc is stale. Run dart run tool/update_verification.dart',
      );
      exitCode = 1;
    } else {
      stdout.writeln('$_doc is up to date.');
    }
    return;
  }
  docFile.writeAsStringSync(updated);
  File(_state).writeAsStringSync(state);
  stdout.writeln('$_doc updated.');
}
