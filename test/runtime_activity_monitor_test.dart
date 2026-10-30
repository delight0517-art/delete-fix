import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:app_delete_assistant/desktop/runtime_activity_monitor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('deletefix-runtime-');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test(
    'writes low-rate aggregate metrics and bounded coarse activity',
    () async {
      DateTime at = DateTime(2026, 10, 30);
      final RuntimeActivityMonitor monitor = RuntimeActivityMonitor(
        logDirectory: root,
        processId: () => 55018,
        readMetrics: () async =>
            (cpuMicros: 2000000, rssBytes: 4096, pid: 55018, parentPid: 1),
        readActivity: () => <String, int>{
          'expectedHeavy': 1,
          'private-operation-name': 5,
        },
        readLifecycle: () => 'resumed',
        now: () => at = at.add(const Duration(seconds: 1)),
      );

      expect(await monitor.sampleNow(), isTrue);
      expect(await monitor.sampleNow(), isTrue);
      final File file = File('${root.path}/runtime-activity-2026-10-30.jsonl');
      final List<Map<String, dynamic>> rows = (await file.readAsLines())
          .map((String line) => jsonDecode(line) as Map<String, dynamic>)
          .toList();
      expect(rows, hasLength(2));
      expect(rows.last['cpuPercent'], 0);
      expect(rows.last['rssBytes'], 4096);
      expect(rows.last['processOwner'], <String, dynamic>{
        'app': 'Delete Fix',
        'bundleId': 'dev.rogan.deletefix',
        'pid': 55018,
        'parentPid': 1,
      });
      expect(rows.last['lifecycle'], 'resumed');
      expect(rows.last['activeOperationCount'], 6);
      expect(rows.last['activityByWorkload'], <String, int>{
        'expectedHeavy': 1,
      });
      expect(file.lengthSync(), lessThanOrEqualTo(512 * 1024));
      expect(
        await file.readAsString(),
        isNot(contains('private-operation-name')),
      );
    },
  );

  test('parses process CPU time and resident memory safely', () {
    expect(
      RuntimeActivityMonitor.parseMacPsOutput('55018 1 01:02:03.50 2048'),
      (cpuMicros: 3723500000, rssBytes: 2048 * 1024, pid: 55018, parentPid: 1),
    );
    expect(RuntimeActivityMonitor.parseMacPsOutput('invalid 2'), isNull);
  });

  test('does not attribute a different process to Delete Fix', () async {
    final RuntimeActivityMonitor monitor = RuntimeActivityMonitor(
      logDirectory: root,
      processId: () => 42,
      readMetrics: () async =>
          (cpuMicros: 1, rssBytes: 1024, pid: 43, parentPid: 42),
      now: () => DateTime.now(),
    );

    expect(await monitor.sampleNow(), isFalse);
    expect(await Directory(root.path).list().isEmpty, isTrue);
  });
}
