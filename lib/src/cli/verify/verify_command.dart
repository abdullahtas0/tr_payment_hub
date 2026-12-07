import 'dart:io';

import '../../core/enums.dart';
import '../../core/models/money.dart';
import '../console.dart';
import '../mock/mock_server.dart';
import '../trph_runner.dart';
import 'contract_verifier.dart';

/// Command line names of [VerifyScenario]s.
const verifyScenarioFlags = {
  'valid': VerifyScenario.valid,
  'missing-signature': VerifyScenario.missingSignature,
  'broken-signature': VerifyScenario.brokenSignature,
  'tampered-amount': VerifyScenario.tamperedAmount,
  'foreign-merchant': VerifyScenario.foreignMerchant,
  'duplicate': VerifyScenario.duplicate,
  'out-of-order': VerifyScenario.outOfOrder,
};

/// `trph verify`: contract tests against a merchant backend.
class VerifyCommand extends TrphCommand {
  /// Creates the command.
  VerifyCommand(super.console) {
    argParser
      ..addOption(
        'target',
        help:
            'Base URL of the backend under test (required), e.g. '
            'http://localhost:8080',
      )
      ..addOption(
        'provider',
        allowed: ['iyzico', 'paytr'],
        defaultsTo: 'iyzico',
        help: 'Provider whose callbacks are sent.',
      )
      ..addOption(
        'scenario',
        allowed: ['all', ...verifyScenarioFlags.keys],
        defaultsTo: 'all',
        help: 'Scenario to run.',
      )
      ..addOption(
        'order-id',
        help: 'An order id the backend accepts (required).',
      )
      ..addOption(
        'amount',
        help: 'Amount of that order, e.g. 150.50 (required).',
      )
      ..addOption(
        'currency',
        allowed: ['TRY', 'USD', 'EUR', 'GBP'],
        defaultsTo: 'TRY',
        help: 'Currency of the order.',
      )
      ..addMultiOption(
        'header',
        help: 'Extra header for /v1 requests, e.g. "Authorization: Bearer x".',
      )
      ..addOption(
        'mock-port',
        defaultsTo: '8787',
        help:
            'Port of the provider emulator; the backend must use '
            'baseUrlOverride http://localhost:<port> and the trph mock '
            'credentials.',
      );
  }

  @override
  String get name => 'verify';

  @override
  String get description =>
      'Send valid, forged, tampered, duplicate and out-of-order callbacks '
      'to a backend and check its sessions.';

  @override
  Future<int> run() async {
    final args = argResults!;
    String required(String name) =>
        args.option(name) ?? usageException('--$name is required');
    final target = Uri.tryParse(required('target'));
    if (target == null || !target.hasScheme) {
      usageException('--target must be an absolute URL');
    }
    final orderId = required('order-id');
    final currency = switch (args.option('currency')) {
      'USD' => Currency.usd,
      'EUR' => Currency.eur,
      'GBP' => Currency.gbp,
      _ => Currency.tryLira,
    };
    final Money amount;
    try {
      amount = Money.parse(required('amount'), currency);
    } on FormatException {
      usageException('--amount must be a decimal amount, e.g. 150.50');
    }
    final headers = <String, String>{};
    for (final h in args.multiOption('header')) {
      final i = h.indexOf(':');
      if (i <= 0) usageException('--header must look like "Name: value"');
      headers[h.substring(0, i).trim()] = h.substring(i + 1).trim();
    }
    final port = int.tryParse(args.option('mock-port')!);
    if (port == null) usageException('--mock-port must be a number');
    final flag = args.option('scenario')!;
    final scenarios = flag == 'all'
        ? VerifyScenario.values
        : [verifyScenarioFlags[flag]!];

    final mock = MockProviderServer();
    try {
      await mock.start(port: port);
    } on SocketException catch (e) {
      console.error(
        'cannot start the provider emulator on $port: ${e.message}',
      );
      return ExitCodes.failure;
    }
    final verifier = ContractVerifier(
      target: target,
      provider: ProviderType.values.byName(args.option('provider')!),
      mock: mock,
      orderId: orderId,
      amount: amount,
      headers: headers,
    );
    try {
      final results = await verifier.run(scenarios);
      for (final r in results) {
        final line = '${r.scenario.label}  ${console.dim(r.detail)}';
        r.passed ? console.pass(line) : console.fail(line);
      }
      final failed = results.where((r) => !r.passed).length;
      console.line();
      if (failed == 0) {
        console.line(console.green('All ${results.length} scenarios passed.'));
        return ExitCodes.success;
      }
      console.line(
        console.red('$failed of ${results.length} scenarios failed.'),
      );
      return ExitCodes.failure;
    } finally {
      verifier.close();
      await mock.close();
    }
  }
}
