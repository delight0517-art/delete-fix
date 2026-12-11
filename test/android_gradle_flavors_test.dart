import 'dart:io';

import 'package:app_delete_assistant/desktop/android_apk_locator.dart';
import 'package:app_delete_assistant/desktop/android_gradle_flavors.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parse productFlavors from kotlin dsl', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_flavor_');
    final File gradle = File('${tmp.path}/android/app/build.gradle.kts');
    await gradle.create(recursive: true);
    await gradle.writeAsString('''
android {
    productFlavors {
        create("editor") {
            applicationId = "com.example.editor"
        }
    }
}
''');
    final List<String> flavors =
        await AndroidGradleFlavorProbe.listProductFlavors(tmp.path);
    expect(flavors, contains('editor'));
    final List<String> args =
        await AndroidGradleFlavorProbe.flutterBuildApkExtraArgs(tmp.path);
    expect(args, <String>['--flavor', 'editor']);
    await tmp.delete(recursive: true);
  });

  test('findBuiltReleaseApk prefers flavor release apk', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_apk_');
    final Directory out = Directory(
      '${tmp.path}/build/app/outputs/flutter-apk',
    );
    await out.create(recursive: true);
    await File('${out.path}/app-editor-release.apk').writeAsString('x');
    final String? path = await findBuiltReleaseApk(tmp.path);
    expect(path, endsWith('app-editor-release.apk'));
    await tmp.delete(recursive: true);
  });
}
