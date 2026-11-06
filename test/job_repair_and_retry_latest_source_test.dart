import 'dart:io';

import 'package:app_delete_assistant/desktop/job_repair_and_retry.dart';
import 'package:app_delete_assistant/desktop/job_retry.dart';
import 'package:app_delete_assistant/desktop/models.dart';
import 'package:flutter_test/flutter_test.dart';

FlutterProject _project(String rootPath) => FlutterProject(
  packageName: rootPath,
  rootPath: rootPath,
  iosBundleIds: const <String>['com.test.repair'],
  macosBundleIds: const <String>[],
  recentMacAppPath: null,
  lastModified: DateTime(2026),
  kind: ProjectKind.flutter,
);

Future<void> _writeSource(String rootPath, DateTime modified) async {
  final File source = File('$rootPath/lib/main.dart');
  await source.parent.create(recursive: true);
  await source.writeAsString('// source fixture');
  await source.setLastModified(modified);
}

void main() {
  test(
    'refreshes discovery and resolves one latest source before repair',
    () async {
      final Directory temp = await Directory.systemTemp.createTemp(
        'deletefix-repair-latest-source-',
      );
      try {
        final String oldRoot = '${temp.path}/older';
        final String latestRoot = '${temp.path}/latest';
        await _writeSource(oldRoot, DateTime(2026, 1));
        await _writeSource(latestRoot, DateTime(2026, 2));

        DateTime scanAt = DateTime(2026, 3);
        final DateTime oldScanAt = scanAt;
        final List<FlutterProject> found = <FlutterProject>[
          _project(oldRoot),
          _project(latestRoot),
        ];
        final JobRetrySpec? retry =
            await JobRepairAndRetry.prepareLatestSourceRetry(
              spec: JobRetrySpec(
                kind: JobRetryKind.iosReinstall,
                projectRoot: oldRoot,
                bundleId: 'com.test.repair',
              ),
              previousScanAt: oldScanAt,
              rescan: () async => scanAt = DateTime(2026, 4),
              scannedAt: () => scanAt,
              projects: () => found,
            );

        expect(retry?.projectRoot, latestRoot);
        expect(retry?.bundleId, 'com.test.repair');
      } finally {
        if (await temp.exists()) await temp.delete(recursive: true);
      }
    },
  );

  test('refuses repair when discovery did not refresh', () async {
    final DateTime scanAt = DateTime(2026, 3);
    final JobRetrySpec? retry =
        await JobRepairAndRetry.prepareLatestSourceRetry(
          spec: JobRetrySpec(
            kind: JobRetryKind.iosReinstall,
            projectRoot: '/old/source',
            bundleId: 'com.test.repair',
          ),
          previousScanAt: scanAt,
          rescan: () async {},
          scannedAt: () => scanAt,
          projects: () => <FlutterProject>[],
        );

    expect(retry, isNull);
  });

  test('does not source-repair a saved install artifact', () async {
    var scanned = false;
    final JobRetrySpec? retry =
        await JobRepairAndRetry.prepareLatestSourceRetry(
          spec: const JobRetrySpec(
            kind: JobRetryKind.installFromPath,
            projectRoot: '/old/source',
            installPath: '/old/build/Runner.app',
          ),
          previousScanAt: DateTime(2026, 3),
          rescan: () async => scanned = true,
          scannedAt: () => DateTime(2026, 4),
          projects: () => <FlutterProject>[],
        );

    expect(retry, isNull);
    expect(scanned, isFalse);
  });

  test('ignores a malformed discovered project with an empty root', () async {
    final DateTime scanAt = DateTime(2026, 3);
    final JobRetrySpec? retry =
        await JobRepairAndRetry.prepareLatestSourceRetry(
          spec: JobRetrySpec(
            kind: JobRetryKind.iosReinstall,
            projectRoot: '/stale/source',
            bundleId: 'com.test.repair',
          ),
          previousScanAt: scanAt,
          rescan: () async {},
          scannedAt: () => DateTime(2026, 4),
          projects: () => <FlutterProject>[_project('')],
        );

    expect(retry, isNull);
  });
}
