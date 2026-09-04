import 'dart:io';

import 'package:app_delete_assistant/desktop/deploy_platform_targets.dart';
import 'package:app_delete_assistant/desktop/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('hasMac true when macos folder exists without bundle ids', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_mac_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    await Directory('${tmp.path}/macos').create();
    await File('${tmp.path}/macos/Podfile').writeAsString('# pod');

    final FlutterProject p = FlutterProject(
      packageName: 'demo',
      productName: 'Demo App',
      rootPath: tmp.path,
      iosBundleIds: const <String>[],
      macosBundleIds: const <String>[],
      recentMacAppPath: null,
      lastModified: DateTime.now(),
    );

    expect(await DeployPlatformTargets.hasMac(p), isTrue);
  });
}
