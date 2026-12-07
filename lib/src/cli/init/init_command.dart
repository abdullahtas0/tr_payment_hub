import 'dart:io';

import '../../version.dart';
import '../console.dart';
import '../trph_runner.dart';
import 'templates.g.dart';

/// `trph init`: generates a server + Flutter app project.
///
/// The code comes from the reference examples (`example/server` and the
/// `tr_payment_hub_flutter` example app), which CI tests end to end
/// against `trph mock`.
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
      )
      // Development of tr_payment_hub itself: depend on a local checkout.
      ..addOption('local-path', hide: true);
  }

  @override
  String get name => 'init';

  @override
  String get description =>
      'Create a server (shelf + TrPaymentServer) and a Flutter app '
      '(TrCheckout) project.';

  @override
  Future<int> run() async {
    final args = argResults!;
    final dirPath = args.option('dir')!;
    final provider = args.option('provider')!;
    final force = args.flag('force');
    final localPath = args.option('local-path');

    final dir = Directory(dirPath);
    if (dir.existsSync() && dir.listSync().isNotEmpty && !force) {
      console.error(
        '$dirPath is not empty. Use --force to overwrite the generated '
        'files (other files are kept).',
      );
      return ExitCodes.failure;
    }

    final name = packageNameFor(dirPath);
    final files = initProjectFiles(
      name: name,
      provider: provider,
      localPath: localPath == null ? null : Directory(localPath).absolute.path,
    );
    for (final MapEntry(key: path, value: content) in files.entries) {
      File('${dir.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
    }

    console
      ..pass('Created $dirPath ($provider): ${files.length} files')
      ..line()
      ..line(_nextSteps(dirPath));
    return ExitCodes.success;
  }
}

/// A valid Dart package name derived from the last segment of [dirPath].
String packageNameFor(String dirPath) {
  final segments = dirPath
      .replaceAll(r'\', '/')
      .split('/')
      .where((s) => s.isNotEmpty && s != '.');
  final base = segments.isEmpty ? 'shop' : segments.last;
  var name = base
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9_]'), '_')
      .replaceAll(RegExp('_+'), '_');
  if (name.isEmpty || name == '_' || RegExp('^[0-9]').hasMatch(name)) {
    name = 'shop_$name';
  }
  return name;
}

/// The files of a new project: relative path -> content.
///
/// [localPath] points the dependencies at a tr_payment_hub checkout
/// (`pubspec_overrides.yaml`) instead of pub.dev.
Map<String, String> initProjectFiles({
  required String name,
  required String provider,
  String? localPath,
}) {
  String fill(String s) =>
      s.replaceAll('{{name}}', name).replaceAll('{{provider}}', provider);
  return {
    for (final MapEntry(key: path, value: content) in initTemplates.entries)
      path: fill(content),
    'README.md': fill(_readme),
    '.env.example': provider == 'paytr' ? _envPaytr : _envIyzico,
    '.gitignore': _gitignore,
    'server/pubspec.yaml': fill(_serverPubspec),
    'server/analysis_options.yaml': 'include: package:lints/recommended.yaml\n',
    'app/pubspec.yaml': fill(_appPubspec),
    'app/analysis_options.yaml':
        'include: package:flutter_lints/flutter.yaml\n',
    if (localPath != null) ...{
      'server/pubspec_overrides.yaml':
          'dependency_overrides:\n'
          '  tr_payment_hub:\n'
          '    path: $localPath\n',
      'app/pubspec_overrides.yaml':
          'dependency_overrides:\n'
          '  tr_payment_hub:\n'
          '    path: $localPath\n'
          '  tr_payment_hub_flutter:\n'
          '    path: $localPath/packages/tr_payment_hub_flutter\n',
    },
  };
}

String _nextSteps(String dir) =>
    '''
Next:
  trph mock --paytr-callback-url http://localhost:8080/pay/v1/providers/paytr/callback
  cd $dir/server && dart pub get && env \$(grep -v '^#' ../.env.example | xargs) dart run bin/server.dart
  cd $dir/app && flutter create --platforms=android,ios . && flutter run''';

const _version = packageVersion;

const _serverPubspec =
    '''
name: {{name}}_server
description: Shop backend (shelf + TrPaymentServer).
publish_to: none

environment:
  sdk: ^3.10.0

dependencies:
  http: ^1.6.0
  shelf: ^1.4.3
  tr_payment_hub: ^$_version

dev_dependencies:
  lints: ^6.1.0
''';

const _appPubspec =
    '''
name: {{name}}_app
description: Shop app paying with TrCheckout.
publish_to: none
version: 1.0.0+1

environment:
  sdk: ^3.13.0
  flutter: ">=3.47.0"

dependencies:
  flutter:
    sdk: flutter
  http: ^1.6.0
  material_ui: ^1.12.0
  tr_payment_hub: ^$_version
  tr_payment_hub_flutter: ^$_version

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^6.0.0

flutter:
  uses-material-design: true
''';

const _envCommon = '''
# Server only. Never put these values in the app.
# The values below talk to `trph mock`; replace them with your sandbox
# keys and remove TRPH_BASE_URL_OVERRIDE to use the provider.
TRPH_SANDBOX=true
TRPH_PUBLIC_BASE_URL=http://localhost:8080/
# At least 32 random bytes: openssl rand -hex 32
TRPH_WEBHOOK_SECRET=replace-with-openssl-rand-hex-32-output
TRPH_BASE_URL_OVERRIDE=http://localhost:8787
''';

const _envIyzico =
    '''
TRPH_PROVIDER=iyzico
$_envCommon
TRPH_IYZICO_API_KEY=mock-iyzico-api-key
TRPH_IYZICO_SECRET_KEY=mock-iyzico-secret-key
''';

const _envPaytr =
    '''
TRPH_PROVIDER=paytr
$_envCommon
TRPH_PAYTR_MERCHANT_ID=100001
TRPH_PAYTR_MERCHANT_KEY=mock-paytr-merchant-key
TRPH_PAYTR_MERCHANT_SALT=mock-paytr-merchant-salt
''';

const _gitignore = '''
.env
.dart_tool/
build/
pubspec_overrides.yaml
''';

const _readme = r'''
# {{name}}

A shop backend (`server/`, shelf + `TrPaymentServer`) and a Flutter app
(`app/`, `TrCheckout`). Provider keys live only in the server's
environment; the app holds none. Prices are computed on the server and an
order becomes paid only through the signed webhook.

Pay with the provider emulator, no account needed:

```sh
trph mock --paytr-callback-url http://localhost:8080/pay/v1/providers/paytr/callback
cd server && dart pub get && env $(grep -v '^#' ../.env.example | xargs) dart run bin/server.dart
cd app && flutter create --platforms=android,ios . && flutter run
```

On the Android emulator run the app with
`--dart-define=SHOP_URL=http://10.0.2.2:8080/`.

For the sandbox: copy `.env.example` to `.env`, put in your {{provider}}
sandbox keys, remove `TRPH_BASE_URL_OVERRIDE` and check the configuration
with `trph doctor --env-file .env`.
''';
