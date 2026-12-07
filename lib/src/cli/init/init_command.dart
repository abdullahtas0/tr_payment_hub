import '../console.dart';
import '../trph_runner.dart';

/// `trph init`: generates a server + Flutter app project.
class InitCommand extends TrphCommand {
  /// Creates the command.
  InitCommand(super.console) {
    argParser
      ..addOption(
        'provider',
        allowed: ['iyzico', 'paytr'],
        defaultsTo: 'iyzico',
        help: 'Payment provider of the generated server.',
      )
      ..addOption('dir', defaultsTo: 'my_shop', help: 'Target directory.')
      ..addFlag(
        'force',
        negatable: false,
        help: 'Overwrite files in a non-empty target directory.',
      );
  }

  @override
  String get name => 'init';

  @override
  String get description =>
      'Create a server (shelf + TrPaymentServer) and a Flutter app '
      '(TrCheckout) project.';

  @override
  Future<int> run() async {
    console.error('init is not available yet');
    return ExitCodes.failure;
  }
}
