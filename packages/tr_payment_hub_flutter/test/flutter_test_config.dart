import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Goldens are baselined on Linux (CI) and compared exactly there. Other
/// hosts rasterize text and arcs slightly differently, so they compare
/// with a small tolerance that still catches layout changes.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  if (!Platform.isLinux) {
    final previous = goldenFileComparator;
    if (previous is LocalFileComparator) {
      goldenFileComparator = _TolerantComparator(previous.basedir);
    }
  }
  await testMain();
}

class _TolerantComparator extends LocalFileComparator {
  _TolerantComparator(Uri basedir) : super(basedir.resolve('_'));

  static const _maxDiff = 0.015;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    if (result.passed || result.diffPercent <= _maxDiff) {
      result.dispose();
      return true;
    }
    final error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw FlutterError(error);
  }
}
