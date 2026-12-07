// Regenerates the capability matrix in README.md.
//
// Usage: dart run tool/gen_capability_matrix.dart [--check]
import 'dart:io';

import 'package:tr_payment_hub/tr_payment_hub.dart';

const start = '<!-- capability-matrix:start -->';
const end = '<!-- capability-matrix:end -->';

void main(List<String> args) {
  final file = File('README.md');
  final readme = file.readAsStringSync();
  final from = readme.indexOf(start);
  final to = readme.indexOf(end);
  if (from < 0 || to < from) {
    stderr.writeln('README.md has no capability-matrix markers.');
    exitCode = 2;
    return;
  }
  final updated =
      '${readme.substring(0, from + start.length)}\n'
      '${renderCapabilityMatrix()}'
      '${readme.substring(to)}';
  if (args.contains('--check')) {
    if (updated != readme) {
      stderr.writeln(
        'README capability matrix is stale. Run '
        'dart run tool/gen_capability_matrix.dart',
      );
      exitCode = 1;
    } else {
      stdout.writeln('README capability matrix is up to date.');
    }
    return;
  }
  file.writeAsStringSync(updated);
  stdout.writeln('README capability matrix updated.');
}
