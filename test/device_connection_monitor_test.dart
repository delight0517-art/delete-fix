import 'dart:async';
import 'dart:io';

import 'package:app_delete_assistant/desktop/device_connection_monitor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'dispose kills Bonjour process when start completes afterward',
    () async {
      final Completer<Process> pendingStart = Completer<Process>();
      final DeviceConnectionMonitor monitor = DeviceConnectionMonitor.forTest(
        processStarter: () => pendingStart.future,
      );
      monitor.startDiscovery();
      monitor.disposeMonitor();

      final Process child = await Process.start('/bin/sleep', <String>['30']);
      try {
        pendingStart.complete(child);
        await expectLater(
          child.exitCode.timeout(const Duration(seconds: 5)),
          completes,
        );
      } finally {
        child.kill();
        await child.exitCode.timeout(const Duration(seconds: 5));
      }
    },
  );
}
