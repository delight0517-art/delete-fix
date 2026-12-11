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
        readMetrics: () async => (
          cpuMicros: 2000000,
          rssBytes: 4096,
          pid: 55018,
          parentPid: 1,
          cpuMicrosByPid: <int, int>{55018: 2000000},
          processStartByPid: <int, String?>{55018: 'Thu Oct 30 14:00:00 2026'},
          processCount: 1,
          processIds: <int>[55018],
        ),
        readActivity: () => <String, int>{
          'expected_heavy': 1,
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
      expect(rows.last['ownedProcessCount'], 1);
      expect(rows.last['ownedProcessPids'], <int>[55018]);
      expect(rows.last['processOwner'], <String, dynamic>{
        'app': 'Delete Fix',
        'bundleId': 'dev.rogan.deletefix',
        'pid': 55018,
        'parentPid': 1,
      });
      expect(rows.last['lifecycle'], 'resumed');
      expect(rows.last['activeOperationCount'], 6);
      expect(rows.last['activityByWorkload'], <String, int>{
        'expected_heavy': 1,
      });
      expect(file.lengthSync(), lessThanOrEqualTo(512 * 1024));
      expect(
        await file.readAsString(),
        isNot(contains('private-operation-name')),
      );
    },
  );

  test('parses process CPU time and resident memory safely', () {
    final RuntimeProcessMetrics? metrics =
        RuntimeActivityMonitor.parseMacPsOutput('55018 1 01:02:03.50 2048');
    expect(metrics?.cpuMicros, 3723500000);
    expect(metrics?.rssBytes, 2048 * 1024);
    expect(metrics?.pid, 55018);
    expect(metrics?.parentPid, 1);
    expect(metrics?.cpuMicrosByPid[55018], 3723500000);
    expect(metrics?.processCount, 1);
    expect(metrics?.processIds, <int>[55018]);
    expect(RuntimeActivityMonitor.parseMacPsOutput('invalid 2'), isNull);
  });

  test(
    'attributes descendant CPU and memory without including unrelated apps',
    () {
      const String snapshot = '''
100 1 00:00.10 1024 Thu Oct 30 14:00:00 2026
200 100 00:00.20 2048 Thu Oct 30 14:00:01 2026
201 200 00:00.30 4096 Thu Oct 30 14:00:02 2026
300 1 10:00.00 8192 Thu Oct 30 13:00:00 2026
''';
      final RuntimeProcessMetrics? metrics =
          RuntimeActivityMonitor.parseMacPsSnapshot(snapshot, rootPid: 100);

      expect(metrics, isNotNull);
      expect(metrics!.pid, 100);
      expect(metrics.parentPid, 1);
      expect(metrics.processCount, 3);
      expect(metrics.processIds, <int>[100, 200, 201]);
      expect(metrics.cpuMicrosByPid, <int, int>{
        100: 100000,
        200: 200000,
        201: 300000,
      });
      expect(metrics.processStartByPid, <int, String?>{
        100: 'Thu Oct 30 14:00:00 2026',
        200: 'Thu Oct 30 14:00:01 2026',
        201: 'Thu Oct 30 14:00:02 2026',
      });
      expect(metrics.rssBytes, (1024 + 2048 + 4096) * 1024);
    },
  );

  test('uses per-process CPU deltas for the owned process tree', () async {
    DateTime at = DateTime(2026, 10, 30);
    final Map<int, int> cpu = <int, int>{42: 10000000, 43: 20000000};
    final Map<int, String?> starts = <int, String?>{
      42: 'Thu Oct 30 14:00:00 2026',
      43: 'Thu Oct 30 14:00:01 2026',
    };
    final RuntimeActivityMonitor monitor = RuntimeActivityMonitor(
      logDirectory: root,
      processId: () => 42,
      readMetrics: () async => (
        cpuMicros: cpu.values.fold<int>(0, (int sum, int value) => sum + value),
        rssBytes: 8192,
        pid: 42,
        parentPid: 1,
        cpuMicrosByPid: Map<int, int>.of(cpu),
        processStartByPid: Map<int, String?>.of(starts),
        processCount: 2,
        processIds: <int>[42, 43],
      ),
      now: () => at,
    );

    expect(await monitor.sampleNow(), isTrue);
    cpu[42] = 11000000;
    cpu[43] = 22000000;
    at = at.add(const Duration(seconds: 1));
    expect(await monitor.sampleNow(), isTrue);
    final File file = File('${root.path}/runtime-activity-2026-10-30.jsonl');
    final List<Map<String, dynamic>> rows = (await file.readAsLines())
        .map((String line) => jsonDecode(line) as Map<String, dynamic>)
        .toList();
    expect(rows.last['cpuPercent'], 300);
    expect(rows.last['ownedProcessCount'], 2);
    expect(rows.last['ownedProcessPids'], <int>[42, 43]);
  });

  test('does not carry CPU deltas across reused process IDs', () async {
    DateTime at = DateTime(2026, 10, 30);
    int childCpu = 10000000;
    String childStart = 'Thu Oct 30 14:00:00 2026';
    final RuntimeActivityMonitor monitor = RuntimeActivityMonitor(
      logDirectory: root,
      processId: () => 42,
      readMetrics: () async => (
        cpuMicros: 0,
        rssBytes: 8192,
        pid: 42,
        parentPid: 1,
        cpuMicrosByPid: <int, int>{42: 10000000, 43: childCpu},
        processStartByPid: <int, String?>{
          42: 'Thu Oct 30 13:00:00 2026',
          43: childStart,
        },
        processCount: 2,
        processIds: <int>[42, 43],
      ),
      now: () => at,
    );

    expect(await monitor.sampleNow(), isTrue);
    childCpu = 60000000;
    childStart = 'Thu Oct 30 14:01:00 2026';
    at = at.add(const Duration(seconds: 1));
    expect(await monitor.sampleNow(), isTrue);
    final File file = File('${root.path}/runtime-activity-2026-10-30.jsonl');
    final List<Map<String, dynamic>> rows = (await file.readAsLines())
        .map((String line) => jsonDecode(line) as Map<String, dynamic>)
        .toList();
    expect(rows.last['cpuPercent'], 0);
  });

  test('does not attribute a different process to Delete Fix', () async {
    final RuntimeActivityMonitor monitor = RuntimeActivityMonitor(
      logDirectory: root,
      processId: () => 42,
      readMetrics: () async => (
        cpuMicros: 1,
        rssBytes: 1024,
        pid: 43,
        parentPid: 42,
        cpuMicrosByPid: <int, int>{43: 1},
        processStartByPid: <int, String?>{43: 'Thu Oct 30 14:00:00 2026'},
        processCount: 1,
        processIds: <int>[43],
      ),
      now: () => DateTime.now(),
    );

    expect(await monitor.sampleNow(), isFalse);
    expect(await Directory(root.path).list().isEmpty, isTrue);
  });

  test('aggregates approved scan timings per runtime sample', () async {
    DateTime at = DateTime(2026, 10, 30);
    final RuntimeActivityMonitor monitor = RuntimeActivityMonitor(
      logDirectory: root,
      processId: () => 42,
      readMetrics: () async => (
        cpuMicros: 1000000,
        rssBytes: 1024,
        pid: 42,
        parentPid: 1,
        cpuMicrosByPid: <int, int>{42: 1000000},
        processStartByPid: <int, String?>{42: 'Thu Oct 30 14:00:00 2026'},
        processCount: 1,
        processIds: <int>[42],
      ),
      now: () => at = at.add(const Duration(seconds: 1)),
    );
    monitor.recordWorkloadTiming(
      'project-scan',
      const Duration(milliseconds: 4),
    );
    monitor.recordWorkloadTiming(
      'project-scan',
      const Duration(milliseconds: 9),
    );
    monitor.recordWorkloadTiming(
      'scan-fingerprint',
      const Duration(milliseconds: 3),
    );
    monitor.recordWorkloadTiming(
      'scan-fingerprint',
      const Duration(milliseconds: 5),
    );
    monitor.recordWorkloadTiming(
      'private-project-name',
      const Duration(seconds: 1),
    );

    expect(await monitor.sampleNow(), isTrue);
    expect(await monitor.sampleNow(), isTrue);
    final File file = File('${root.path}/runtime-activity-2026-10-30.jsonl');
    final List<Map<String, dynamic>> rows = (await file.readAsLines())
        .map((String line) => jsonDecode(line) as Map<String, dynamic>)
        .toList();
    expect(rows.first['workloadTimingsMs'], <String, dynamic>{
      'project-scan': <String, int>{'count': 2, 'total': 13, 'max': 9},
      'scan-fingerprint': <String, int>{'count': 2, 'total': 8, 'max': 5},
    });
    expect(rows.last['workloadTimingsMs'], <String, dynamic>{});
    expect(await file.readAsString(), isNot(contains('private-project-name')));
  });
}
