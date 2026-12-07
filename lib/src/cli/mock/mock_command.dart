import 'dart:async';
import 'dart:io';

import '../../core/enums.dart';
import '../console.dart';
import '../trph_runner.dart';
import 'mock_server.dart';

/// `trph mock`: local iyzico / PayTR emulator; `trph mock cards` lists
/// the test cards.
class MockCommand extends TrphCommand {
  /// Creates the command. [waitForExit] completes when a running emulator
  /// should stop (Ctrl+C by default).
  MockCommand(super.console, {Future<void> Function()? waitForExit})
    : _waitForExit = waitForExit ?? _sigint {
    argParser
      ..addOption('port', defaultsTo: '8787', help: 'Port to listen on.')
      ..addOption('host', defaultsTo: 'localhost', help: 'Address to bind.')
      ..addOption(
        'provider',
        allowed: ['iyzico', 'paytr', 'all'],
        defaultsTo: 'all',
        help: 'Provider APIs to emulate.',
      )
      ..addOption(
        'scenario',
        allowed: [for (final s in MockScenario.values) s.flag],
        defaultsTo: MockScenario.success.flag,
        help: 'Outcome and callback delivery of the emulated payments.',
      )
      ..addOption(
        'paytr-callback-url',
        help:
            'Where PayTR notifications go (the "Bildirim URL" of the PayTR '
            'panel), e.g. http://localhost:8080/v1/providers/paytr/callback.',
      );
  }

  final Future<void> Function() _waitForExit;

  static Future<void> _sigint() => ProcessSignal.sigint.watch().first;

  @override
  String get name => 'mock';

  @override
  String get description =>
      'Run a local iyzico / PayTR emulator with a test 3DS page '
      '("trph mock cards" lists the test cards).';

  @override
  String get invocation => 'trph mock [cards] [arguments]';

  @override
  Future<int> run() async {
    final args = argResults!;
    if (args.rest.isNotEmpty) {
      if (args.rest.single != 'cards') {
        usageException('Unknown argument: ${args.rest.join(' ')}');
      }
      console.line(console.bold('trph mock test cards'));
      for (final card in mockCards) {
        console.line('  ${card.number}  ${card.label}');
      }
      console.line(
        console.dim(
          'These numbers only work with trph mock, not with real '
          'sandboxes.',
        ),
      );
      return ExitCodes.success;
    }

    final port = int.tryParse(args.option('port')!);
    if (port == null || port < 0 || port > 65535) {
      usageException('--port must be a number between 0 and 65535');
    }
    final callback = args.option('paytr-callback-url');
    final provider = args.option('provider')!;
    final server = MockProviderServer(
      providers: {
        if (provider != 'paytr') ProviderType.iyzico,
        if (provider != 'iyzico') ProviderType.paytr,
      },
      scenario: MockScenario.parse(args.option('scenario')!),
      paytrCallbackUrl: callback == null ? null : Uri.parse(callback),
      log: (m) => console.line(console.dim(m)),
    );
    final Uri base;
    try {
      base = await server.start(host: args.option('host')!, port: port);
    } on SocketException catch (e) {
      console.error('cannot listen on port $port: ${e.message}');
      return ExitCodes.failure;
    }
    final c = server.credentials;
    console
      ..pass('trph mock listening on ${console.bold('$base')}')
      ..line('  scenario: ${server.scenario.flag}')
      ..line("  Configure your server with baseUrlOverride: '$base' and:")
      ..line(
        "    IyzicoConfig(apiKey: '${c.iyzicoApiKey}', "
        "secretKey: '${c.iyzicoSecretKey}', ...)",
      )
      ..line(
        "    PayTRConfig(merchantId: '${c.paytrMerchantId}', "
        "apiKey: '${c.paytrMerchantKey}', "
        "secretKey: '${c.paytrMerchantSalt}', ...)",
      )
      ..line('  Press Ctrl+C to stop.');
    if (callback == null && provider != 'iyzico') {
      console.warn(
        'No --paytr-callback-url: PayTR notifications will not be sent.',
      );
    }
    await _waitForExit();
    await server.close();
    return ExitCodes.success;
  }
}
