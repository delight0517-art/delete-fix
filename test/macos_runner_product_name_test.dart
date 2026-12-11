import 'dart:io';

import 'package:app_delete_assistant/desktop/macos_runner_product_name.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fromPbxproj prefers explicit PRODUCT_NAME over Runner', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_mac_name_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory xcode = Directory(
      '${tmp.path}/macos/Runner.xcodeproj',
    );
    await xcode.create(recursive: true);
    await File('${xcode.path}/project.pbxproj').writeAsString('''
PRODUCT_NAME = CutSync;
PRODUCT_NAME = Runner;
PRODUCT_NAME = "\$(TARGET_NAME)";
''');
    final String? name =
        await MacosRunnerProductName.fromPbxproj(tmp.path);
    expect(name, 'CutSync');
  });

  test('resolveDisplayName falls back to pubspec when pbxproj missing', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_mac_name2_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final String name = await MacosRunnerProductName.resolveDisplayName(
      projectRoot: tmp.path,
      pubspecPackageName: 'video_editor_auto_sync',
    );
    expect(name, 'video_editor_auto_sync');
  });
}
