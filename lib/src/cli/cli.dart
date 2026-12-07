import 'console.dart';
import 'doctor/doctor_command.dart';
import 'init/init_command.dart';
import 'mock/mock_command.dart';
import 'trph_runner.dart';
import 'verify/verify_command.dart';

/// Runs `trph` with [args] and returns the exit code.
Future<int> runTrph(List<String> args, {Console? console}) {
  final io = console ?? Console.standard();
  return TrphRunner(
    io,
    commands: [
      InitCommand(io),
      MockCommand(io),
      VerifyCommand(io),
      DoctorCommand(io),
    ],
  ).runArgs(args);
}
