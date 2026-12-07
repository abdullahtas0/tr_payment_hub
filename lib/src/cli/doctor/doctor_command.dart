import '../console.dart';
import '../trph_runner.dart';

/// `trph doctor`: configuration checks.
class DoctorCommand extends TrphCommand {
  /// Creates the command.
  DoctorCommand(super.console) {
    argParser
      ..addOption('env-file', defaultsTo: '.env', help: 'Environment file.')
      ..addFlag(
        'online',
        negatable: false,
        help: 'Also check that the callback URL is reachable.',
      )
      ..addFlag(
        'ci',
        negatable: false,
        help: 'Exit with 1 when any check fails.',
      );
  }

  @override
  String get name => 'doctor';

  @override
  String get description =>
      'Check the payment configuration for common mistakes.';

  @override
  Future<int> run() async {
    console.error('doctor is not available yet');
    return ExitCodes.failure;
  }
}
