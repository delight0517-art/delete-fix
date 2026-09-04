import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/deploy_platform_targets.dart';
import 'package:app_delete_assistant/desktop/deploy_tab_guard.dart';
import 'package:app_delete_assistant/desktop/models.dart';

void main() {
  test('iPhone tab blocks mac-only Flutter without ios/', () async {
    final FlutterProject p = FlutterProject(
      rootPath: '/tmp/deletefix_test_mac_only',
      productName: 'MacOnly',
      packageName: 'mac_only',
      kind: ProjectKind.flutter,
      iosBundleIds: const <String>[],
      macosBundleIds: const <String>['com.example.mac'],
      recentMacAppPath: null,
      lastModified: DateTime.now(),
    );
    expect(await DeployPlatformTargets.hasIos(p), isFalse);
    expect(await DeployPlatformTargets.hasMac(p), isTrue);

    final DeployTabGuardVerdict v = await DeployTabGuard.evaluate(
      tab: DeployActiveTab.iphone,
      project: p,
    );
    expect(v.mayProceed, isFalse);
    expect(v.titleKo, contains('iPhone용 앱이 없'));
    expect(v.suggestedTabKo, 'Mac 탭');
  });
}
