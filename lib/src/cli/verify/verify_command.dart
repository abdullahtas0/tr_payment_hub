import '../console.dart';
import '../trph_runner.dart';

/// `trph verify`: contract tests against a merchant backend.
class VerifyCommand extends TrphCommand {
  /// Creates the command.
  VerifyCommand(super.console) {
    argParser
      ..addOption(
        'target',
        help: 'Base URL of the backend under test (required).',
      )
      ..addOption(
        'provider',
        allowed: ['iyzico', 'paytr'],
        defaultsTo: 'iyzico',
        help: 'Provider whose callbacks are sent.',
      )
      ..addOption('scenario', defaultsTo: 'all', help: 'Scenario to run.');
  }

  @override
  String get name => 'verify';

  @override
  String get description =>
      'Send valid, forged, tampered, duplicate and out-of-order callbacks '
      'to a backend and check its sessions.';

  @override
  Future<int> run() async {
    if (argResults!.option('target') == null) {
      usageException('--target is required');
    }
    console.error('verify is not available yet');
    return ExitCodes.failure;
  }
}
