import '../console.dart';
import '../trph_runner.dart';

/// `trph mock`: local iyzico / PayTR emulator.
class MockCommand extends TrphCommand {
  /// Creates the command.
  MockCommand(super.console) {
    argParser
      ..addOption('port', defaultsTo: '8787', help: 'Port to listen on.')
      ..addOption(
        'provider',
        allowed: ['iyzico', 'paytr', 'all'],
        defaultsTo: 'all',
        help: 'Provider APIs to emulate.',
      )
      ..addOption(
        'scenario',
        allowed: [
          'success',
          '3ds_fail',
          'insufficient_funds',
          'timeout',
          'duplicate_callback',
          'out_of_order',
        ],
        defaultsTo: 'success',
        help: 'Outcome of the emulated payments.',
      );
  }

  @override
  String get name => 'mock';

  @override
  String get description =>
      'Run a local iyzico / PayTR emulator with a test 3DS page.';

  @override
  Future<int> run() async {
    console.error('mock is not available yet');
    return ExitCodes.failure;
  }
}
