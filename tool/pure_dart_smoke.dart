// Smoke test: the core package must load and run on a plain Dart VM
// (no Flutter). Run with `dart run tool/pure_dart_smoke.dart`.
import 'dart:io';

import 'package:tr_payment_hub/tr_payment_hub.dart';

Future<void> main() async {
  final provider = IyzicoProvider();
  await provider.initialize(
    const IyzicoConfig(
      merchantId: 'smoke',
      apiKey: 'sandbox-smoke-api-key',
      secretKey: 'sandbox-smoke-secret-key',
    ),
  );
  stdout.writeln('ok: ${provider.providerType.name} initialized on Dart VM');
  provider.dispose();
}
