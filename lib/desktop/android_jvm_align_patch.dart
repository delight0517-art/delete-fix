import 'dart:io';

/// Aligns Java 8 vs Kotlin 21 JVM target mismatches in Flutter `android/`.
class AndroidJvmAlignPatch {
  AndroidJvmAlignPatch._();

  static const String _marker = '# DeleteFix: JVM 17 alignment for all modules';
  static const String _markerKts = '// DeleteFix: JVM 17 alignment for all modules';

  static final RegExp _ktsStrongJvmRe = RegExp(
    r'afterEvaluate\s*\{[\s\S]*KotlinCompile[\s\S]*JVM_17',
    multiLine: true,
  );

  static bool _hasEvaluationDependsOn(String content) =>
      content.contains('evaluationDependsOn');

  /// Delete Fix `afterEvaluate` + Flutter `evaluationDependsOn(:app)` →
  /// `Cannot run Project.afterEvaluate when the project is already evaluated`.
  static Future<bool> needsAfterEvaluateRepair(String projectRoot) async {
    final File kts = File('$projectRoot/android/build.gradle.kts');
    if (!await kts.exists()) return false;
    final String c = await kts.readAsString();
    if (!c.contains(_markerKts)) return false;
    if (!_hasEvaluationDependsOn(c)) return false;
    return c.contains('afterEvaluate');
  }

  /// Replaces broken Delete Fix `afterEvaluate` block with `plugins.withId`.
  static Future<bool> repairAfterEvaluateConflictIfNeeded({
    required String projectRoot,
    required void Function(String line) log,
  }) async {
    if (!await needsAfterEvaluateRepair(projectRoot)) return false;
    final File kts = File('$projectRoot/android/build.gradle.kts');
    String content = await kts.readAsString();
    final int markerStart = content.indexOf(_markerKts);
    if (markerStart < 0 ||
        _findDeleteFixJvmBlockEnd(content) == null) {
      log(
        '▌ android/build.gradle.kts — Delete Fix JVM 블록을 수동 확인하세요 '
        '(evaluationDependsOn + afterEvaluate 충돌)',
      );
      return false;
    }
    content = _replaceDeleteFixJvmBlock(content, _ktsTasksOnlyBlock());
    await kts.writeAsString(content);
    log(
      '▌ android/build.gradle.kts — **afterEvaluate** JVM 블록을 '
      'task-only 방식으로 교체 (evaluationDependsOn 충돌 해소)',
    );
    return true;
  }

  /// True when `android/` exists and JVM 17 alignment is missing or weak.
  static Future<bool> needsAlignment(String projectRoot) async {
    if (await needsAfterEvaluateRepair(projectRoot)) return true;
    final Directory androidDir = Directory('$projectRoot/android');
    if (!await androidDir.exists()) return false;
    final File kts = File('$projectRoot/android/build.gradle.kts');
    if (await kts.exists()) {
      final String c = await kts.readAsString();
      if (c.contains(_markerKts) && !_hasEvaluationDependsOn(c)) return false;
      if (c.contains(_markerKts) &&
          _hasEvaluationDependsOn(c) &&
          !c.contains('afterEvaluate')) {
        return false;
      }
      if (_ktsStrongJvmRe.hasMatch(c)) return false;
      return true;
    }
    final File groovy = File('$projectRoot/android/build.gradle');
    if (await groovy.exists()) {
      return !groovy.readAsStringSync().contains(_marker);
    }
    return true;
  }

  /// Upgrades hand-written `build.gradle.kts` blocks that set Kotlin outside
  /// `afterEvaluate` (receive_sharing_intent JVM 1.8 vs 21).
  static Future<bool> upgradeWeakKtsBlockIfNeeded({
    required String projectRoot,
    required void Function(String line) log,
  }) async {
    final File kts = File('$projectRoot/android/build.gradle.kts');
    if (!await kts.exists()) return false;
    String content = await kts.readAsString();
    if (content.contains(_markerKts) || _ktsStrongJvmRe.hasMatch(content)) {
      return false;
    }
    final int kotlinIdx = content.indexOf('KotlinCompile');
    if (kotlinIdx < 0) return false;
    final int afterIdx = content.indexOf('afterEvaluate');
    if (afterIdx >= 0 && afterIdx < kotlinIdx) {
      return false;
    }
    final String block = _hasEvaluationDependsOn(content)
        ? _ktsPluginsBlock(includeLeadingComment: true)
        : '''
// DeleteFix: JVM 17 — plugins (receive_sharing_intent 등) Java/Kotlin 통일
subprojects {
    afterEvaluate {
        extensions.findByType<com.android.build.gradle.BaseExtension>()?.compileOptions {
            sourceCompatibility = JavaVersion.VERSION_17
            targetCompatibility = JavaVersion.VERSION_17
        }
        tasks.withType<JavaCompile>().configureEach {
            sourceCompatibility = JavaVersion.VERSION_17.toString()
            targetCompatibility = JavaVersion.VERSION_17.toString()
        }
        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
            compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        }
    }
}
''';
    content = '$content\n$block';
    await kts.writeAsString(content);
    log('▌ android/build.gradle.kts — KotlinCompile 을 afterEvaluate 로 보강');
    return true;
  }

  /// Returns true if `android/build.gradle` or `build.gradle.kts` was updated.
  static Future<bool> applyIfNeeded({
    required String projectRoot,
    required void Function(String line) log,
  }) async {
    if (await repairAfterEvaluateConflictIfNeeded(
      projectRoot: projectRoot,
      log: log,
    )) {
      return true;
    }
    if (await repairCompileOptionsFinalizedIfNeeded(
      projectRoot: projectRoot,
      log: log,
    )) {
      return true;
    }
    final File kts = File('$projectRoot/android/build.gradle.kts');
    if (await kts.exists()) {
      return _applyKts(kts, projectRoot, log);
    }
    final File groovy = File('$projectRoot/android/build.gradle');
    if (await groovy.exists()) {
      return _applyGroovy(groovy, projectRoot, log);
    }
    log('▌ android/build.gradle(.kts) 없음 — JVM 패치 생략');
    return false;
  }

  static Future<bool> _applyGroovy(
    File rootGradle,
    String projectRoot,
    void Function(String line) log,
  ) async {
    String content = await rootGradle.readAsString();
    if (content.contains(_marker)) {
      log('▌ JVM 17 정렬 블록이 이미 있어요');
      return false;
    }

    final String block = '''

$_marker
subprojects { subproject ->
    subproject.plugins.withId("com.android.library") {
        subproject.android {
            compileOptions {
                sourceCompatibility JavaVersion.VERSION_17
                targetCompatibility JavaVersion.VERSION_17
            }
        }
    }
    subproject.plugins.withId("com.android.application") {
        subproject.android {
            compileOptions {
                sourceCompatibility JavaVersion.VERSION_17
                targetCompatibility JavaVersion.VERSION_17
            }
        }
    }
    subproject.tasks.withType(org.jetbrains.kotlin.gradle.tasks.KotlinCompile).configureEach {
        kotlinOptions {
            jvmTarget = "17"
        }
    }
}
''';

    content = '$content$block';
    await rootGradle.writeAsString(content);
    log('▌ android/build.gradle 에 **JVM 17** 정렬 블록 추가 (플러그인 Kotlin/Java 일치)');

    await _bumpAppGradleJvm17(projectRoot, log);
    return true;
  }

  static Future<bool> _applyKts(
    File rootGradle,
    String projectRoot,
    void Function(String line) log,
  ) async {
    String content = await rootGradle.readAsString();
    if (content.contains(_markerKts)) {
      if (await needsAfterEvaluateRepair(projectRoot)) {
        return repairAfterEvaluateConflictIfNeeded(
          projectRoot: projectRoot,
          log: log,
        );
      }
      log('▌ JVM 17 정렬 블록이 이미 있어요 (Kotlin DSL)');
      return false;
    }

    final bool usePlugins = _hasEvaluationDependsOn(content);
    final String block = usePlugins
        ? '\n${_ktsPluginsBlock()}'
        : '''

$_markerKts
subprojects {
    afterEvaluate {
        extensions.findByName("android")?.let { ext ->
            (ext as com.android.build.gradle.BaseExtension).compileOptions {
                sourceCompatibility = JavaVersion.VERSION_17
                targetCompatibility = JavaVersion.VERSION_17
            }
        }
        tasks.withType<JavaCompile>().configureEach {
            sourceCompatibility = JavaVersion.VERSION_17.toString()
            targetCompatibility = JavaVersion.VERSION_17.toString()
        }
        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
            compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        }
    }
}
''';

    content = '$content$block';
    await rootGradle.writeAsString(content);
    log(
      usePlugins
          ? '▌ android/build.gradle.kts 에 **JVM 17** 정렬 블록 추가 '
              '(plugins.withId — evaluationDependsOn 과 호환)'
          : '▌ android/build.gradle.kts 에 **JVM 17** 정렬 블록 추가 '
              '(afterEvaluate — receive_sharing_intent 등 플러그인)',
    );

    await _bumpAppGradleJvm17(projectRoot, log);
    return true;
  }

  static String _replaceDeleteFixJvmBlock(String content, String newBlock) {
    final int markerStart = content.indexOf(_markerKts);
    final int? blockEnd = _findDeleteFixJvmBlockEnd(content);
    if (markerStart < 0 || blockEnd == null) return content;
    var cutStart = markerStart;
    if (cutStart > 0 && content[cutStart - 1] == '\n') cutStart--;
    final String head = content.substring(0, cutStart).trimRight();
    final String tail = content.substring(blockEnd).trimLeft();
    if (tail.isEmpty) {
      return '$head\n$newBlock';
    }
    return '$head\n$newBlock\n$tail';
  }

  /// Returns end index (exclusive) of the `subprojects { … }` block at [_markerKts].
  static int? _findDeleteFixJvmBlockEnd(String content) {
    final int markerStart = content.indexOf(_markerKts);
    if (markerStart < 0) return null;
    final int subStart = content.indexOf('subprojects {', markerStart);
    if (subStart < 0) return null;
    var depth = 0;
    for (var i = subStart; i < content.length; i++) {
      final String ch = content[i];
      if (ch == '{') depth++;
      if (ch == '}') {
        depth--;
        if (depth == 0) return i + 1;
      }
    }
    return null;
  }

  /// True when Delete Fix JVM block uses `withPlugin` / `plugins.withId` + `compileOptions`
  /// (breaks AGP 8+ — `sourceCompatibility has been finalized`).
  static Future<bool> needsCompileOptionsFinalizedRepair(String projectRoot) async {
    final File kts = File('$projectRoot/android/build.gradle.kts');
    if (!await kts.exists()) return false;
    final String c = await kts.readAsString();
    if (!c.contains(_markerKts)) return false;
    final String? jvmBlock = _deleteFixJvmBlockSlice(c);
    if (jvmBlock == null) return false;
    if (!jvmBlock.contains('compileOptions')) return false;
    if (jvmBlock.contains('plugins.withId') ||
        jvmBlock.contains('pluginManager.withPlugin')) {
      return true;
    }
    return false;
  }

  static String? _deleteFixJvmBlockSlice(String content) {
    final int markerStart = content.indexOf(_markerKts);
    if (markerStart < 0) return null;
    final int? blockEnd = _findDeleteFixJvmBlockEnd(content);
    if (blockEnd == null) return null;
    return content.substring(markerStart, blockEnd);
  }

  /// Replaces JVM block that touches finalized `compileOptions` with task-only config.
  static Future<bool> repairCompileOptionsFinalizedIfNeeded({
    required String projectRoot,
    required void Function(String line) log,
  }) async {
    if (!await needsCompileOptionsFinalizedRepair(projectRoot)) return false;
    final File kts = File('$projectRoot/android/build.gradle.kts');
    String content = await kts.readAsString();
    final int markerStart = content.indexOf(_markerKts);
    if (markerStart < 0 || _findDeleteFixJvmBlockEnd(content) == null) {
      return false;
    }
    final String next = _replaceDeleteFixJvmBlock(content, _ktsTasksOnlyBlock());
    final String? jvmSlice = _deleteFixJvmBlockSlice(next);
    if (jvmSlice != null &&
        jvmSlice.contains('compileOptions') &&
        (jvmSlice.contains('plugins.withId') ||
            jvmSlice.contains('pluginManager.withPlugin'))) {
      log('▌ JVM 블록 교체 실패 — android/build.gradle.kts 수동 확인');
      return false;
    }
    await kts.writeAsString(next);
    log(
      '▌ android/build.gradle.kts — JVM 블록을 **tasks.withType** 만 쓰도록 교체 '
      '(sourceCompatibility finalized 오류 방지)',
    );
    return true;
  }

  /// JVM 17 — `afterEvaluate` on plugin modules only (`:app` excluded).
  static String _ktsTasksOnlyBlock({bool includeLeadingComment = false}) {
    final String head = includeLeadingComment
        ? '// DeleteFix: JVM 17 — Flutter plugins (:app 제외)\n'
        : '';
    return '''
$head$_markerKts
subprojects {
    if (name == "app") return@subprojects
    afterEvaluate {
        extensions.findByType<com.android.build.gradle.BaseExtension>()?.compileOptions {
            sourceCompatibility = JavaVersion.VERSION_17
            targetCompatibility = JavaVersion.VERSION_17
        }
    }
    tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
        compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}
''';
  }

  /// JVM 17 without [Project.afterEvaluate] (safe when `evaluationDependsOn` is set).
  static String _ktsPluginsBlock({bool includeLeadingComment = false}) =>
      _ktsTasksOnlyBlock(includeLeadingComment: includeLeadingComment);

  /// Embedded in generated Terminal bash (stale-script JVM afterEvaluate repair).
  static String tasksOnlyKtsBlockForEmbed() => _ktsTasksOnlyBlock().trim();

  static Future<void> _bumpAppGradleJvm17(
    String projectRoot,
    void Function(String line) log,
  ) async {
    for (final String name in <String>['build.gradle', 'build.gradle.kts']) {
      final File appGradle = File('$projectRoot/android/app/$name');
      if (!await appGradle.exists()) continue;
      var text = await appGradle.readAsString();
      var changed = false;
      if (text.contains("jvmTarget = '1.8'") ||
          text.contains('jvmTarget = "1.8"')) {
        text = text
            .replaceAll("jvmTarget = '1.8'", "jvmTarget = '17'")
            .replaceAll('jvmTarget = "1.8"', 'jvmTarget = "17"');
        changed = true;
      }
      if (text.contains('VERSION_1_8')) {
        text = text
            .replaceAll('JavaVersion.VERSION_1_8', 'JavaVersion.VERSION_17');
        changed = true;
      }
      if (changed) {
        await appGradle.writeAsString(text);
        log('▌ android/app/$name → Java/Kotlin **17**');
      }
    }
  }
}
