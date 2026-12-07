import 'dart:io';

import 'package:test/test.dart';
import 'package:tr_payment_hub/src/cli/cli.dart';
import 'package:tr_payment_hub/src/cli/console.dart';
import 'package:tr_payment_hub/src/cli/init/init_command.dart';
import 'package:tr_payment_hub/src/version.dart';

Future<({int code, String out, String err})> _run(List<String> args) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await runTrph(
    args,
    console: Console(out: out, err: err, color: false),
  );
  return (code: code, out: out.toString(), err: err.toString());
}

Map<String, String> _snapshot(Directory dir) => {
  for (final f in dir.listSync(recursive: true).whereType<File>())
    f.path.substring(dir.path.length + 1): f.readAsStringSync(),
};

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('trph_init_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('creates server, app, .env.example and README', () async {
    final dir = '${tmp.path}/my_shop';
    final r = await _run(['init', '--provider', 'iyzico', '--dir', dir]);
    expect(r.code, ExitCodes.success, reason: r.err);
    expect(r.out, contains('Created'));

    final files = _snapshot(Directory(dir));
    expect(
      files.keys,
      containsAll([
        'README.md',
        '.env.example',
        '.gitignore',
        'server/pubspec.yaml',
        'server/bin/server.dart',
        'server/lib/shop.dart',
        'app/pubspec.yaml',
        'app/lib/main.dart',
        'app/lib/shop_api.dart',
        'app/lib/shop_app.dart',
        'app/test/widget_test.dart',
      ]),
    );
    expect(files.keys.where((p) => p.contains('pubspec_overrides')), isEmpty);
    expect(files['server/pubspec.yaml'], contains('name: my_shop_server'));
    expect(
      files['server/pubspec.yaml'],
      contains('tr_payment_hub: ^$packageVersion'),
    );
    expect(
      files['server/bin/server.dart'],
      contains("import 'package:my_shop_server/shop.dart';"),
    );
    expect(
      files['app/test/widget_test.dart'],
      contains("import 'package:my_shop_app/shop_app.dart';"),
    );
    expect(
      files['app/lib/shop_app.dart'],
      contains('var _provider = ProviderType.iyzico;'),
    );
    for (final content in files.values) {
      expect(content, isNot(contains('{{')));
    }

    // Secrets only on the server side.
    final env = files['.env.example']!;
    expect(env, contains('TRPH_IYZICO_API_KEY='));
    expect(env, isNot(contains('PAYTR')));
    final appSources = files.entries.where((e) => e.key.startsWith('app/lib'));
    for (final MapEntry(:key, :value) in appSources) {
      expect(
        RegExp('secret|salt|apiKey').hasMatch(value),
        isFalse,
        reason: key,
      );
    }

    // The README has the commands to run.
    final readme = files['README.md']!;
    expect(readme, contains('trph mock'));
    expect(readme, contains('dart run bin/server.dart'));
    expect(readme, contains('flutter run'));
  });

  test('--provider paytr selects PayTR', () async {
    final dir = '${tmp.path}/odeme';
    expect(
      (await _run(['init', '--provider', 'paytr', '--dir', dir])).code,
      ExitCodes.success,
    );
    final files = _snapshot(Directory(dir));
    expect(files['.env.example'], contains('TRPH_PAYTR_MERCHANT_SALT='));
    expect(files['.env.example'], isNot(contains('IYZICO')));
    expect(
      files['app/lib/shop_app.dart'],
      contains('var _provider = ProviderType.paytr;'),
    );
  });

  test('does not overwrite a non-empty directory without --force', () async {
    final dir = '${tmp.path}/my_shop';
    await _run(['init', '--dir', dir]);
    final readme = File('$dir/README.md')..writeAsStringSync('mine');
    File('$dir/notes.txt').writeAsStringSync('keep');

    final again = await _run(['init', '--dir', dir]);
    expect(again.code, ExitCodes.failure);
    expect(again.err, contains('--force'));
    expect(readme.readAsStringSync(), 'mine');

    final forced = await _run(['init', '--dir', dir, '--force']);
    expect(forced.code, ExitCodes.success, reason: forced.err);
    expect(readme.readAsStringSync(), contains('trph mock'));
    expect(File('$dir/notes.txt').readAsStringSync(), 'keep');
  });

  test('is idempotent with --force', () async {
    final dir = '${tmp.path}/my_shop';
    await _run(['init', '--dir', dir]);
    final first = _snapshot(Directory(dir));
    await _run(['init', '--dir', dir, '--force']);
    expect(_snapshot(Directory(dir)), first);
  });

  test('an existing empty directory is fine', () async {
    final dir = Directory('${tmp.path}/empty')..createSync();
    expect((await _run(['init', '--dir', dir.path])).code, ExitCodes.success);
  });

  test('the README quickstart runs the commands tested here', () async {
    final readme = File('README.md').readAsStringSync();
    final block = RegExp(
      r'<!-- quickstart:start -->\s*```sh\n(.*?)```\s*<!-- quickstart:end -->',
      dotAll: true,
    ).firstMatch(readme);
    expect(block, isNotNull);
    final lines = block!.group(1)!.trim().split('\n');
    expect(lines, hasLength(3));
    expect(lines[0], 'dart pub global activate tr_payment_hub');
    expect(lines[1], 'trph init --provider iyzico --dir my_shop');
    expect(File('README_TR.md').readAsStringSync(), contains(lines.join('\n')));

    final args = lines[1].split(' ').skip(1).toList();
    final dirIndex = args.indexOf('--dir') + 1;
    args[dirIndex] = '${tmp.path}/${args[dirIndex]}';
    final r = await _run(args);
    expect(r.code, ExitCodes.success, reason: r.err);
    // The generated README starts the emulator the same way.
    expect(
      File('${args[dirIndex]}/README.md').readAsStringSync(),
      contains(lines[2]),
    );
  });

  test('package names are derived from the directory', () {
    expect(packageNameFor('my_shop'), 'my_shop');
    expect(packageNameFor('/tmp/My-Shop/'), 'my_shop');
    expect(packageNameFor('2shop'), 'shop_2shop');
    expect(packageNameFor('.'), 'shop');
  });

  test('the generated server analyzes clean', () async {
    final dir = '${tmp.path}/my_shop';
    final r = await _run([
      'init',
      '--dir',
      dir,
      '--local-path',
      Directory.current.path,
    ]);
    expect(r.code, ExitCodes.success, reason: r.err);

    final dart = Platform.resolvedExecutable;
    final get = await Process.run(dart, [
      'pub',
      'get',
    ], workingDirectory: '$dir/server');
    expect(get.exitCode, 0, reason: '${get.stdout}${get.stderr}');
    final analyze = await Process.run(dart, [
      'analyze',
      '--fatal-infos',
      'server',
    ], workingDirectory: dir);
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
