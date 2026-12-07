import 'dart:io';

import 'package:tr_payment_hub/src/cli/cli.dart';

Future<void> main(List<String> args) async {
  exitCode = await runTrph(args);
}
