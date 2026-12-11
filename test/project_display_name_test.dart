import 'dart:io';

import 'package:app_delete_assistant/desktop/project_display_name.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('resolveForAndroid reads android string app label', () async {
    final Directory root = await Directory.systemTemp.createTemp(
      'df_app_name_',
    );
    addTearDown(() => root.deleteSync(recursive: true));
    await File('${root.path}/pubspec.yaml').writeAsString('''
name: isle
''');
    await File(
      '${root.path}/android/app/src/main/AndroidManifest.xml',
    ).create(recursive: true);
    await File(
      '${root.path}/android/app/src/main/AndroidManifest.xml',
    ).writeAsString('''
<manifest>
  <application android:label="@string/app_name" />
</manifest>
''');
    await File(
      '${root.path}/android/app/src/main/res/values/strings.xml',
    ).create(recursive: true);
    await File(
      '${root.path}/android/app/src/main/res/values/strings.xml',
    ).writeAsString('''
<resources>
  <string name="app_name">Isle Focus</string>
</resources>
''');

    expect(await ProjectDisplayName.resolveForAndroid(root.path), 'Isle Focus');
  });

  test('resolveForAndroid falls back to pubspec name', () async {
    final Directory root = await Directory.systemTemp.createTemp(
      'df_app_name_pubspec_',
    );
    addTearDown(() => root.deleteSync(recursive: true));
    await File('${root.path}/pubspec.yaml').writeAsString('''
name: fallback_app
''');

    expect(
      await ProjectDisplayName.resolveForAndroid(root.path),
      'fallback_app',
    );
  });
}
