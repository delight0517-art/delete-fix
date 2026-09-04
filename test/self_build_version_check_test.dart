import 'package:app_delete_assistant/desktop/self_build_version_check.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SelfBuildCompareResult.freshness', () {
    test('alreadyLatest when running matches Applications', () {
      const DeleteFixBundleVersion running = DeleteFixBundleVersion(
        version: '1.2.0',
        buildNumber: '2605152213',
        sourceLabel: 'run',
      );
      const DeleteFixBundleVersion apps = DeleteFixBundleVersion(
        version: '1.2.0',
        buildNumber: '2605152213',
        sourceLabel: 'apps',
      );
      const SelfBuildCompareResult r = SelfBuildCompareResult(
        running: running,
        applications: apps,
        pubspecVersion: '1.2.0',
      );
      expect(r.freshness, SelfBuildFreshness.alreadyLatest);
      expect(r.shouldOfferSkip, isTrue);
    });

    test('runningOlderThanInstalled when build numbers differ', () {
      const SelfBuildCompareResult r = SelfBuildCompareResult(
        running: DeleteFixBundleVersion(
          version: '1.2.0',
          buildNumber: '2605152200',
          sourceLabel: 'run',
        ),
        applications: DeleteFixBundleVersion(
          version: '1.2.0',
          buildNumber: '2605152213',
          sourceLabel: 'apps',
        ),
      );
      expect(r.freshness, SelfBuildFreshness.runningOlderThanInstalled);
    });

    test('newerBuildAvailable when repo artifact is newer', () {
      const SelfBuildCompareResult r = SelfBuildCompareResult(
        running: DeleteFixBundleVersion(
          version: '1.2.0',
          buildNumber: '2605152210',
          sourceLabel: 'run',
        ),
        applications: DeleteFixBundleVersion(
          version: '1.2.0',
          buildNumber: '2605152210',
          sourceLabel: 'apps',
        ),
        repoArtifact: DeleteFixBundleVersion(
          version: '1.2.0',
          buildNumber: '2605152215',
          sourceLabel: 'repo',
        ),
      );
      expect(r.freshness, SelfBuildFreshness.newerBuildAvailable);
    });
  });
}
