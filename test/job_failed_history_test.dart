import 'dart:convert';
import 'dart:io';

import 'package:app_delete_assistant/desktop/job_failed_history.dart';
import 'package:app_delete_assistant/desktop/job_retry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;
  late JobFailedHistoryStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('deletefix-job-history-');
    store = JobFailedHistoryStore(
      file: File('${tempDir.path}/retryable_failed_jobs.json'),
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('round-trips retry parameters and ignores malformed entries', () async {
    const JobRetrySpec spec = JobRetrySpec(
      kind: JobRetryKind.terminalInstall,
      projectRoot: '/Applications/Example',
      bundleId: 'com.example.app',
      deviceId: 'DEVICE-1',
      deviceDisplayName: 'iPhone',
      wirelessDeploy: true,
      siblingBundleSuffix: '.debug',
      busyIosBundleId: 'com.example.busy',
      installPath: '/tmp/example.ipa',
      productNameGuess: 'Example',
      nativeIos: true,
    );
    final DateTime failedAt = DateTime.utc(2026, 11, 6, 10);

    await store.record(
      id: 'job-1',
      title: '재설치',
      subtitle: 'Example',
      failedAt: failedAt,
      retrySpec: spec,
    );
    final File file = File('${tempDir.path}/retryable_failed_jobs.json');
    final String source = await file.readAsString();
    final Map<String, dynamic> json = Map<String, dynamic>.from(
      (jsonDecode(source) as Map),
    );
    (json['entries'] as List<dynamic>).add(<String, Object?>{'id': 3});
    await file.writeAsString(jsonEncode(json));

    final List<JobFailedHistoryEntry> entries = await store.load();
    expect(entries, hasLength(1));
    expect(entries.single.id, 'job-1');
    expect(entries.single.failedAt, failedAt);
    expect(entries.single.retrySpec.toJson(), spec.toJson());
  });

  test('keeps only the newest bounded failure history', () async {
    for (var i = 0; i < JobFailedHistoryStore.maxEntries + 3; i++) {
      await store.record(
        id: 'job-$i',
        title: '재설치',
        subtitle: 'Example $i',
        failedAt: DateTime.utc(2026, 11, 6).add(Duration(minutes: i)),
        retrySpec: const JobRetrySpec(
          kind: JobRetryKind.iosReinstall,
          projectRoot: '/Applications/Example',
        ),
      );
    }

    final List<JobFailedHistoryEntry> entries = await store.load();
    expect(entries, hasLength(JobFailedHistoryStore.maxEntries));
    expect(entries.first.id, 'job-${JobFailedHistoryStore.maxEntries + 2}');
    expect(entries.last.id, 'job-3');
  });

  test('removes entries when finished jobs are cleared', () async {
    const JobRetrySpec spec = JobRetrySpec(
      kind: JobRetryKind.iosReinstall,
      projectRoot: '/Applications/Example',
    );
    for (final String id in <String>['job-1', 'job-2']) {
      await store.record(
        id: id,
        title: '재설치',
        subtitle: 'Example',
        failedAt: DateTime.utc(2026, 11, 6),
        retrySpec: spec,
      );
    }

    await store.removeMany(<String>['job-1']);
    expect((await store.load()).map((e) => e.id), <String>['job-2']);
  });
}
