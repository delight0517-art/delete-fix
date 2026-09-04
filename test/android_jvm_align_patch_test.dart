import 'dart:io';

import 'package:app_delete_assistant/desktop/android_jvm_align_patch.dart';
import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('failureLogLooksLikeGradleAfterEvaluateAlreadyEvaluated', () {
    expect(
      failureLogLooksLikeGradleAfterEvaluateAlreadyEvaluated('''
Cannot run Project.afterEvaluate(Action) when the project is already evaluated.
'''),
      isTrue,
    );
  });

  test('repairCompileOptionsFinalized strips plugins.withId compileOptions', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_android_jvm3');
    addTearDown(() => tmp.deleteSync(recursive: true));
    await Directory('${tmp.path}/android').create(recursive: true);
    const String before = '''
subprojects {
    project.evaluationDependsOn(":app")
}

// DeleteFix: JVM 17 alignment for all modules
subprojects {
    if (name == "app") return@subprojects
    plugins.withId("com.android.library") {
        extensions.configure<com.android.build.gradle.LibraryExtension> {
            compileOptions {
                sourceCompatibility = JavaVersion.VERSION_17
                targetCompatibility = JavaVersion.VERSION_17
            }
        }
    }
    tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
        compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}
''';
    await File('${tmp.path}/android/build.gradle.kts').writeAsString(before);
    final bool ok = await AndroidJvmAlignPatch.repairCompileOptionsFinalizedIfNeeded(
      projectRoot: tmp.path,
      log: (_) {},
    );
    expect(ok, isTrue);
    final String after =
        await File('${tmp.path}/android/build.gradle.kts').readAsString();
    expect(after, contains('if (name == "app") return@subprojects'));
    expect(after, isNot(contains('plugins.withId("com.android.library")')));
  });

  test('repairCompileOptionsFinalized strips withPlugin compileOptions', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_android_jvm2');
    addTearDown(() => tmp.deleteSync(recursive: true));
    await Directory('${tmp.path}/android').create(recursive: true);
    const String before = '''
// DeleteFix: JVM 17 alignment for all modules
subprojects {
    pluginManager.withPlugin("com.android.application") {
        extensions.findByType<com.android.build.gradle.AppExtension>()?.compileOptions {
            sourceCompatibility = JavaVersion.VERSION_17
        }
    }
    tasks.withType<JavaCompile>().configureEach {
        sourceCompatibility = JavaVersion.VERSION_17.toString()
    }
}
''';
    await File('${tmp.path}/android/build.gradle.kts').writeAsString(before);
    final bool ok = await AndroidJvmAlignPatch.repairCompileOptionsFinalizedIfNeeded(
      projectRoot: tmp.path,
      log: (_) {},
    );
    expect(ok, isTrue);
    final String after =
        await File('${tmp.path}/android/build.gradle.kts').readAsString();
    expect(
      after,
      isNot(contains('pluginManager.withPlugin("com.android.application")')),
    );
    expect(after, contains('if (name == "app") return@subprojects'));
  });

  test('repairAfterEvaluateConflict replaces DeleteFix afterEvaluate block', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_android_jvm');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory android = Directory('${tmp.path}/android');
    await android.create(recursive: true);
    const String before = '''
subprojects {
    project.evaluationDependsOn(":app")
}

// DeleteFix: JVM 17 alignment for all modules
subprojects {
    afterEvaluate {
        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
            compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        }
    }
}
''';
    await File('${android.path}/build.gradle.kts').writeAsString(before);

    final List<String> log = <String>[];
    final bool ok = await AndroidJvmAlignPatch.repairAfterEvaluateConflictIfNeeded(
      projectRoot: tmp.path,
      log: log.add,
    );
    expect(ok, isTrue);

    final String after = await File('${android.path}/build.gradle.kts').readAsString();
    expect(after, contains('if (name == "app") return@subprojects'));
    expect(
      after,
      isNot(contains('pluginManager.withPlugin("com.android.application")')),
    );
    expect(after, contains(_markerProbe));
  });
}

/// Mirror package-private marker for assertion only.
const String _markerProbe = 'DeleteFix: JVM 17 alignment for all modules';
