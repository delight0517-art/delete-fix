import 'package:app_delete_assistant/desktop/latest_ios_retry_source.dart';
import 'package:app_delete_assistant/desktop/models.dart';
import 'package:app_delete_assistant/desktop/job_retry.dart';
import 'package:flutter_test/flutter_test.dart';

FlutterProject project(String path, DateTime modified, {String bundle = 'com.test.app'}) =>
    FlutterProject(
      packageName: path,
      rootPath: path,
      iosBundleIds: <String>[bundle],
      macosBundleIds: const <String>[],
      recentMacAppPath: null,
      lastModified: modified,
    );

void main() {
  test('selects newest matching bundle source', () {
    final old = project('/old', DateTime(2026, 1));
    final newest = project('/new', DateTime(2026, 2));
    expect(latestIosRetrySource(<FlutterProject>[old, newest], 'com.test.app'), newest);
  });

  test('returns null for missing or tied candidates', () {
    expect(latestIosRetrySource(<FlutterProject>[], 'com.test.app'), isNull);
    final time = DateTime(2026, 2);
    expect(
      latestIosRetrySource(<FlutterProject>[project('/a', time), project('/b', time)], 'com.test.app'),
      isNull,
    );
  });
  test('both iOS retry routes rebind the saved stale path to latest source', () {
  final older = project('/old-checkout', DateTime(2026, 1));
  final latest = project('/latest-checkout', DateTime(2026, 2));
  for (final kind in <JobRetryKind>[
    JobRetryKind.iosReinstall,
    JobRetryKind.terminalInstall,
  ]) {
    final rebound = rebindIosRetryToLatestSource(
      JobRetrySpec(kind: kind, projectRoot: '/stale-terminal-path', bundleId: 'com.test.app'),
      <FlutterProject>[older, latest],
    );
    expect(rebound?.projectRoot, '/latest-checkout');
    expect(rebound?.kind, kind);
  }
  });

  test('iOS retry refuses missing bundle and tied latest sources', () {
  final spec = JobRetrySpec(
    kind: JobRetryKind.terminalInstall,
    projectRoot: '/stale',
    bundleId: 'com.test.app',
  );
  expect(rebindIosRetryToLatestSource(spec, <FlutterProject>[]), isNull);
  final time = DateTime(2026, 2);
  expect(
    rebindIosRetryToLatestSource(
      spec,
      <FlutterProject>[project('/a', time), project('/b', time)],
    ),
    isNull,
  );
  });
}
