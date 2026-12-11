import 'dart:io';

import 'package:deletefix_ios_device_feature/deletefix_ios_device_feature.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'runBoundedProcess kills long-running subprocess',
    () async {
      if (Platform.isWindows) return;
      final sw = Stopwatch()..start();
      final ProcessResult r = await runBoundedProcess('bash', const <String>[
        '-c',
        'sleep 30',
      ], timeout: const Duration(seconds: 2));
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(8000));
      expect(r.exitCode, -15);
      expect(r.stderr, contains('시간 초과'));
    },
    timeout: const Timeout(Duration(seconds: 15)),
  );
}
