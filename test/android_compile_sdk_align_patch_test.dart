import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/android_compile_sdk_align_patch.dart';

void main() {
  test('repair replaces broken BaseExtension.compileSdk block', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_sdk_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory android = Directory('${tmp.path}/android');
    await android.create(recursive: true);
    final File kts = File('${android.path}/build.gradle.kts');
    await kts.writeAsString('''
plugins { id("com.android.application") version "8.1.0" apply false }

// DeleteFix: compileSdk 35 floor — AGP resource linking (Base.V*.Theme.AppCompat)
subprojects {
    afterEvaluate {
        extensions.findByType<com.android.build.gradle.BaseExtension>()?.apply {
            val current = compileSdk ?: 0
            if (current < 35) {
                compileSdk = 35
            }
        }
    }
}
''');

    final List<String> log = <String>[];
    final bool repaired = await AndroidCompileSdkAlignPatch.repairBrokenKtsBlockIfNeeded(
      projectRoot: tmp.path,
      log: log.add,
    );
    expect(repaired, isTrue);
    final String after = await kts.readAsString();
    expect(after.contains('val current = compileSdk ?:'), isFalse);
    expect(after, contains('plugins.withId("com.android.library")'));
    expect(after, contains('LibraryExtension'));
    expect(after, isNot(contains('afterEvaluate')));
  });

  test('repairAfterEvaluateConflict replaces compileSdk afterEvaluate block', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_sdk_ae');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory android = Directory('${tmp.path}/android');
    await android.create(recursive: true);
    const String before = '''
subprojects {
    project.evaluationDependsOn(":app")
}

// DeleteFix: compileSdk 35 floor — AGP resource linking (Base.V*.Theme.AppCompat)
subprojects {
    afterEvaluate {
        extensions.findByType<com.android.build.gradle.LibraryExtension>()?.apply {
            if ((compileSdk ?: 0) < 35) {
                compileSdk = 35
            }
        }
    }
}
''';
    await File('${android.path}/build.gradle.kts').writeAsString(before);

    final List<String> log = <String>[];
    final bool ok = await AndroidCompileSdkAlignPatch.repairAfterEvaluateConflictIfNeeded(
      projectRoot: tmp.path,
      log: log.add,
    );
    expect(ok, isTrue);

    final String after = await File('${android.path}/build.gradle.kts').readAsString();
    expect(after, contains('plugins.withId("com.android.library")'));
    expect(after, isNot(contains('afterEvaluate')));
    expect(after, contains('evaluationDependsOn'));
  });

  test('ktsBlockForEmbed uses plugins.withId not afterEvaluate', () {
    final String block = AndroidCompileSdkAlignPatch.ktsBlockForEmbed();
    expect(block, contains('plugins.withId("com.android.library")'));
    expect(block, isNot(contains('afterEvaluate')));
  });
}
