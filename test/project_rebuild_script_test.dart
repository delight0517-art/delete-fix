import 'dart:io';

import 'package:app_delete_assistant/desktop/project_rebuild_script.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('resolves native-ios-device from version.json', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_rebuild_');
    await File('${tmp.path}/version.json').writeAsString('''
{
  "rebuild": {
    "native-ios-device": "scripts/self-heal-install.sh"
  }
}
''');
    await Directory('${tmp.path}/scripts').create(recursive: true);
    await File('${tmp.path}/scripts/rebuild.sh').writeAsString('#!/bin/bash\ntrue\n');
    await File('${tmp.path}/scripts/self-heal-install.sh')
        .writeAsString('#!/bin/bash\ntrue\n');

    final ProjectRebuildRoute? route =
        await ProjectRebuildScript.resolveNativeIosDeviceRoute(tmp.path);
    expect(route, isNotNull);
    expect(route!.usesRebuildSh, isTrue);
    expect(route.scriptRelativePath, 'scripts/self-heal-install.sh');

    final body = ProjectRebuildScript.terminalBuildBundle(
      projectRoot: tmp.path,
      route: route,
      coreDeviceUuid: 'FF688590-6923-5264-8C92-DEA3F99775A5',
    );
    expect(body.bashBody, contains('scripts/rebuild.sh'));
    expect(body.bashBody, contains('self-heal-install'));
    expect(body.bashBody, isNot(contains('-parallelizeTargets YES')));
  });

  test('falls back to conventional self-heal-install.sh', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_rebuild2_');
    await Directory('${tmp.path}/scripts').create(recursive: true);
    await File('${tmp.path}/scripts/self-heal-install.sh')
        .writeAsString('#!/bin/bash\ntrue\n');

    final ProjectRebuildRoute? route =
        ProjectRebuildScript.findNativeIosDeviceRouteSync(tmp.path);
    expect(route, isNotNull);
    expect(route!.scriptRelativePath, 'scripts/self-heal-install.sh');
  });
}
