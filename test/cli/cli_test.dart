import 'dart:io';

import 'package:test/test.dart';
import 'package:tr_payment_hub/src/cli/cli.dart';
import 'package:tr_payment_hub/src/cli/console.dart';
import 'package:tr_payment_hub/src/version.dart';
import 'package:yaml/yaml.dart';

({int code, String out, String err}) _result = (code: -1, out: '', err: '');

Future<({int code, String out, String err})> _run(List<String> args) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await runTrph(
    args,
    console: Console(out: out, err: err, color: false),
  );
  return _result = (code: code, out: out.toString(), err: err.toString());
}

void main() {
  test('--help lists every command', () async {
    final r = await _run(['--help']);
    expect(r.code, ExitCodes.success);
    for (final command in ['init', 'mock', 'verify', 'doctor', 'version']) {
      expect(r.out, contains('  $command'), reason: command);
    }
  });

  for (final command in ['init', 'mock', 'verify', 'doctor', 'version']) {
    test('$command --help', () async {
      final r = await _run([command, '--help']);
      expect(r.code, ExitCodes.success, reason: r.err);
      expect(r.out, contains('Usage: trph $command'));
    });
  }

  test('an unknown command is a usage error (64)', () async {
    final r = await _run(['pay']);
    expect(r.code, ExitCodes.usage);
    expect(r.err, contains('Could not find a command named "pay"'));
  });

  test('an invalid option value is a usage error (64)', () async {
    expect(
      (await _run(['mock', '--provider', 'stripe'])).code,
      ExitCodes.usage,
    );
    expect((await _run(['verify'])).code, ExitCodes.usage);
    expect(_result.err, contains('--target is required'));
  });

  test('version prints the pubspec version', () async {
    final pubspec =
        loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
    expect(packageVersion, pubspec['version']);
    final r = await _run(['version']);
    expect(r.code, ExitCodes.success);
    expect(r.out.trim(), 'trph $packageVersion');
  });

  test('the executable is declared', () {
    final pubspec =
        loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
    expect((pubspec['executables'] as YamlMap)['trph'], 'trph');
    expect(File('bin/trph.dart').existsSync(), isTrue);
  });

  group('Console', () {
    test('NO_COLOR disables colors', () {
      expect(Console.standard(environment: {'NO_COLOR': '1'}).color, isFalse);
    });

    test('colors wrap text in ANSI codes only when enabled', () {
      final out = StringBuffer();
      Console(out: out, err: StringBuffer(), color: true).pass('imza');
      expect(out.toString(), '\x1B[32m✓\x1B[0m imza\n');

      final plain = StringBuffer();
      Console(out: plain, err: StringBuffer(), color: false).fail('tutar');
      expect(plain.toString(), '✗ tutar\n');
    });
  });
}
