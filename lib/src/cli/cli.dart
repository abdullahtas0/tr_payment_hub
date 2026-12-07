import 'console.dart';
import 'doctor/doctor_command.dart';
import 'init/init_command.dart';
import 'mock/mock_command.dart';
import 'trph_runner.dart';
import 'verify/verify_command.dart';

/// Runs `trph` with [args] and returns the exit code. [environment]
/// replaces the process environment (tests).
Future<int> runTrph(
  List<String> args, {
  Console? console,
  Map<String, String>? environment,
}) {
  final io = console ?? Console.standard();
  return TrphRunner(
    io,
    commands: [
      InitCommand(io),
      MockCommand(io),
      VerifyCommand(io),
      DoctorCommand(io, environment: environment),
    ],
  ).runArgs(args);
}
