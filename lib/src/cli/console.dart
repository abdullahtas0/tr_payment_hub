import 'dart:io';

/// Exit codes of `trph`.
abstract final class ExitCodes {
  /// Everything passed.
  static const success = 0;

  /// A check failed.
  static const failure = 1;

  /// Wrong command line (sysexits `EX_USAGE`).
  static const usage = 64;
}

/// Output of `trph`, with optional ANSI colors.
class Console {
  /// Creates a console writing to [out] and [err].
  Console({required this.out, required this.err, required this.color});

  /// Console on stdout/stderr; colors only on a terminal that supports
  /// them and when `NO_COLOR` is not set (https://no-color.org).
  factory Console.standard({Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    final noColor = (env['NO_COLOR'] ?? '').isNotEmpty;
    return Console(
      out: stdout,
      err: stderr,
      color: !noColor && stdout.hasTerminal && stdout.supportsAnsiEscapes,
    );
  }

  /// Normal output.
  final StringSink out;

  /// Errors and diagnostics.
  final StringSink err;

  /// Whether ANSI colors are written.
  final bool color;

  String _wrap(String code, String text) =>
      color ? '\x1B[${code}m$text\x1B[0m' : text;

  /// Green text.
  String green(String text) => _wrap('32', text);

  /// Red text.
  String red(String text) => _wrap('31', text);

  /// Yellow text.
  String yellow(String text) => _wrap('33', text);

  /// Bold text.
  String bold(String text) => _wrap('1', text);

  /// Dim text.
  String dim(String text) => _wrap('2', text);

  /// A passed check line.
  void pass(String text) => out.writeln('${green('✓')} $text');

  /// A failed check line.
  void fail(String text) => out.writeln('${red('✗')} $text');

  /// A warning line.
  void warn(String text) => out.writeln('${yellow('!')} $text');

  /// A plain line.
  void line([String text = '']) => out.writeln(text);

  /// An error line on [err].
  void error(String text) => err.writeln('${red('error:')} $text');
}
