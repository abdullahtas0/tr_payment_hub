import 'dart:io';

import '../console.dart';
import '../trph_runner.dart';
import 'doctor.dart';

/// `trph doctor`: configuration checks.
class DoctorCommand extends TrphCommand {
  /// Creates the command. [environment] defaults to the process
  /// environment; values in the env file win.
  DoctorCommand(super.console, {Map<String, String>? environment})
    : _environment = environment {
    argParser
      ..addOption(
        'env-file',
        defaultsTo: '.env',
        help: 'Environment file (KEY=value lines).',
      )
      ..addOption(
        'lockfile',
        defaultsTo: 'pubspec.lock',
        help: 'pubspec.lock whose tr_payment_hub version is checked.',
      )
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

  final Map<String, String>? _environment;

  @override
  String get name => 'doctor';

  @override
  String get description =>
      'Check the payment configuration for common mistakes.';

  @override
  String get usageFooter =>
      '\nVariables: ${[DoctorEnv.provider, DoctorEnv.sandbox, DoctorEnv.iyzicoApiKey, DoctorEnv.iyzicoSecretKey, DoctorEnv.paytrMerchantId, DoctorEnv.paytrMerchantKey, DoctorEnv.paytrMerchantSalt, DoctorEnv.publicBaseUrl, DoctorEnv.webhookSecret, DoctorEnv.logMasking, DoctorEnv.baseUrlOverride].join(', ')}';

  @override
  Future<int> run() async {
    final args = argResults!;
    final env = <String, String>{..._environment ?? Platform.environment};
    final envFile = File(args.option('env-file')!);
    if (envFile.existsSync()) {
      env.addAll(parseEnvFile(envFile.readAsStringSync()));
      console.line(console.dim('Reading ${envFile.path}'));
    } else if (args.wasParsed('env-file')) {
      usageException('No such file: ${envFile.path}');
    }
    final lock = File(args.option('lockfile')!);
    final findings = await Doctor(
      env: env,
      lockfile: lock.existsSync() ? lock.readAsStringSync() : null,
    ).run(online: args.flag('online'));

    for (final f in findings) {
      switch (f.severity) {
        case DoctorSeverity.ok:
          console.pass(f.message);
        case DoctorSeverity.warning:
          console.warn(f.message);
        case DoctorSeverity.error:
          console.fail(f.message);
      }
    }
    final errors = findings
        .where((f) => f.severity == DoctorSeverity.error)
        .length;
    final warnings = findings
        .where((f) => f.severity == DoctorSeverity.warning)
        .length;
    console
      ..line()
      ..line('$errors error(s), $warnings warning(s).');
    return errors > 0 && args.flag('ci')
        ? ExitCodes.failure
        : ExitCodes.success;
  }
}
