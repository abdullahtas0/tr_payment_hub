import 'package:args/command_runner.dart';

import '../version.dart';
import 'console.dart';

/// A `trph` sub-command with access to the [Console].
abstract class TrphCommand extends Command<int> {
  /// Creates a command writing to [console].
  TrphCommand(this.console);

  /// Output.
  final Console console;

  @override
  void printUsage() => console.out.writeln(usage);
}

/// `trph version`.
class VersionCommand extends TrphCommand {
  /// Creates the command.
  VersionCommand(super.console);

  @override
  String get name => 'version';

  @override
  String get description => 'Print the tr_payment_hub version.';

  @override
  Future<int> run() async {
    console.line('trph $packageVersion');
    return ExitCodes.success;
  }
}

/// The `trph` command runner.
class TrphRunner extends CommandRunner<int> {
  /// Creates the runner with [commands] (besides `version`).
  TrphRunner(this.console, {Iterable<TrphCommand> commands = const []})
    : super(
        'trph',
        'TR Payment Hub tools: local provider mock, backend contract '
            'tests, configuration checks and project scaffolding.',
      ) {
    commands.forEach(addCommand);
    addCommand(VersionCommand(console));
  }

  /// Output.
  final Console console;

  @override
  void printUsage() => console.out.writeln(usage);

  /// Runs [args] and returns the exit code: 0 success, 1 a check failed,
  /// 64 usage error.
  Future<int> runArgs(Iterable<String> args) async {
    try {
      return await run(args) ?? ExitCodes.success;
    } on UsageException catch (e) {
      console
        ..error(e.message)
        ..err.writeln()
        ..err.writeln(e.usage);
      return ExitCodes.usage;
    }
  }
}
