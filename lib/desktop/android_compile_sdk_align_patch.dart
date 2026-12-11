import 'dart:io';

/// Raises plugin subprojects' `compileSdk` to a floor so AGP's
/// `verifyReleaseResources` can link AppCompat themes.
///
/// Some Flutter plugins (notably `flutter_inappwebview` 1.1.x) hardcode
/// `compileSdk 34` in their own `android/build.gradle` while depending on a
/// newer `androidx.appcompat:appcompat` (1.7.x needs compileSdk 35). When the
/// plugin's `verifyReleaseResources` runs against that lower compileSdk it
/// cannot resolve `Base.V22.Theme.AppCompat` (and `.Light`):
///
/// ```
/// Execution failed for task ':flutter_inappwebview:verifyReleaseResources'.
///   > Android resource linking failed
///     error: resource style/Base.V22.Theme.AppCompat ... not found.
/// ```
///
/// Uses **`plugins.withId("com.android.library")`** — never `afterEvaluate` on
/// the root script when Flutter's `evaluationDependsOn(":app")` is present
/// (`Cannot run Project.afterEvaluate when the project is already evaluated`).
abstract final class AndroidCompileSdkAlignPatch {
  AndroidCompileSdkAlignPatch._();

  /// Minimum compileSdk for plugin modules (AppCompat 1.7 requires 35).
  static const int _floor = 35;

  static const String _marker =
      '// DeleteFix: compileSdk $_floor floor — AGP resource linking (Base.V*.Theme.AppCompat)';
  static const String _markerGroovy =
      '# DeleteFix: compileSdk $_floor floor — AGP resource linking (Base.V*.Theme.AppCompat)';

  static final RegExp _brokenKtsOnBaseExtension = RegExp(
    r'findByType<com\.android\.build\.gradle\.BaseExtension>\(\)\?\.apply\s*\{[^}]*\bcompileSdk\b',
    multiLine: true,
  );

  static bool _hasEvaluationDependsOn(String content) =>
      content.contains('evaluationDependsOn');

  /// True when the Delete Fix compileSdk block still uses `afterEvaluate`.
  static bool compileSdkBlockUsesAfterEvaluate(String content) {
    if (!content.contains(_marker)) return false;
    final int markerAt = content.indexOf(_marker);
    final int subprojectsAt = content.indexOf('subprojects', markerAt);
    if (subprojectsAt < 0) return false;
    final int openBrace = content.indexOf('{', subprojectsAt);
    if (openBrace < 0) return false;
    var depth = 0;
    var closeAt = openBrace;
    for (var i = openBrace; i < content.length; i++) {
      final String ch = content[i];
      if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) {
          closeAt = i + 1;
          break;
        }
      }
    }
    final String block = content.substring(markerAt, closeAt);
    return block.contains('afterEvaluate');
  }

  /// `evaluationDependsOn(:app)` + compileSdk `afterEvaluate` → Gradle abort.
  static Future<bool> needsAfterEvaluateRepair(String projectRoot) async {
    final File kts = File('$projectRoot/android/build.gradle.kts');
    if (!await kts.exists()) return false;
    final String c = await kts.readAsString();
    if (!_hasEvaluationDependsOn(c)) return false;
    return compileSdkBlockUsesAfterEvaluate(c);
  }

  /// Replaces compileSdk floor `afterEvaluate` with `plugins.withId`.
  static Future<bool> repairAfterEvaluateConflictIfNeeded({
    required String projectRoot,
    required void Function(String line) log,
  }) async {
    if (!await needsAfterEvaluateRepair(projectRoot)) return false;
    final File kts = File('$projectRoot/android/build.gradle.kts');
    String content = stripAllCompileSdkFloorBlocks(await kts.readAsString());
    content = '$content\n${_ktsBlock()}';
    await kts.writeAsString(content);
    log(
      '▌ android/build.gradle.kts — compileSdk floor **afterEvaluate** 를 '
      '**plugins.withId** 로 교체 (evaluationDependsOn 충돌 해소)',
    );
    return true;
  }

  /// True when an `android/` Gradle project exists and the floor block is absent
  /// or unsafe.
  static Future<bool> needsAlignment(String projectRoot) async {
    final String root = projectRoot.trim();
    if (!await Directory('$root/android').exists()) return false;
    final File kts = File('$root/android/build.gradle.kts');
    if (await kts.exists()) {
      final String c = await kts.readAsString();
      if (_hasBrokenKtsBlock(c)) return true;
      if (_hasEvaluationDependsOn(c) && compileSdkBlockUsesAfterEvaluate(c)) {
        return true;
      }
      return !c.contains(_marker);
    }
    final File groovy = File('$root/android/build.gradle');
    if (await groovy.exists()) {
      final String c = await groovy.readAsString();
      if (!c.contains(_markerGroovy)) return true;
      if (_hasEvaluationDependsOn(c) && c.contains('afterEvaluate')) {
        return true;
      }
      return false;
    }
    return false;
  }

  static bool _hasBrokenKtsBlock(String content) =>
      content.contains(_marker) && _brokenKtsOnBaseExtension.hasMatch(content);

  /// Removes every Delete Fix compileSdk floor block (including broken ones).
  static String stripAllCompileSdkFloorBlocks(String content) {
    var out = content;
    while (out.contains(_marker) || out.contains(_markerGroovy)) {
      final int markerAt = out.contains(_marker)
          ? out.indexOf(_marker)
          : out.indexOf(_markerGroovy);
      final int lineStart =
          markerAt <= 0 ? 0 : (out.lastIndexOf('\n', markerAt - 1) + 1);
      final int subprojectsAt = out.indexOf('subprojects', markerAt);
      if (subprojectsAt < 0) {
        final int lineEnd = out.indexOf('\n', markerAt);
        out = out.substring(0, lineStart) +
            out.substring(lineEnd < 0 ? out.length : lineEnd + 1);
        continue;
      }
      final int openBrace = out.indexOf('{', subprojectsAt);
      if (openBrace < 0) {
        continue;
      }
      var depth = 0;
      var closeAt = openBrace;
      for (var i = openBrace; i < out.length; i++) {
        final String ch = out[i];
        if (ch == '{') {
          depth++;
        } else if (ch == '}') {
          depth--;
          if (depth == 0) {
            closeAt = i + 1;
            break;
          }
        }
      }
      var tail = closeAt;
      if (tail < out.length && out[tail] == '\n') {
        tail++;
      }
      out = out.substring(0, lineStart) + out.substring(tail);
    }
    return out.replaceAll(RegExp(r'\n{3,}'), '\n\n').trimRight();
  }

  /// Replaces a broken `compileSdk` on `BaseExtension` block with the safe one.
  static Future<bool> repairBrokenKtsBlockIfNeeded({
    required String projectRoot,
    required void Function(String line) log,
  }) async {
    final File kts = File('$projectRoot/android/build.gradle.kts');
    if (!await kts.exists()) return false;
    String content = await kts.readAsString();
    if (!_hasBrokenKtsBlock(content)) return false;
    log(
      '▌ android/build.gradle.kts — 잘못된 compileSdk 블록 제거 후 '
      '**compileSdkVersion($_floor)** floor 로 교체',
    );
    content = stripAllCompileSdkFloorBlocks(content);
    content = '$content\n${_ktsBlock()}';
    await kts.writeAsString(content);
    return true;
  }

  /// Appends the compileSdk floor block to the root `build.gradle(.kts)`.
  /// Returns true when the file was modified.
  static Future<bool> applyIfNeeded({
    required String projectRoot,
    required void Function(String line) log,
  }) async {
    final String root = projectRoot.trim();
    if (!await Directory('$root/android').exists()) return false;

    if (await repairAfterEvaluateConflictIfNeeded(
      projectRoot: root,
      log: log,
    )) {
      return true;
    }

    if (await repairBrokenKtsBlockIfNeeded(projectRoot: root, log: log)) {
      return true;
    }

    final File kts = File('$root/android/build.gradle.kts');
    if (await kts.exists()) {
      String content = await kts.readAsString();
      if (content.contains(_marker)) {
        return false;
      }
      content = '$content\n${_ktsBlock()}';
      await kts.writeAsString(content);
      log(
        '▌ android/build.gradle.kts 에 **compileSdk $_floor floor** 블록 추가 '
        '(flutter_inappwebview 등 플러그인 AppCompat 리소스 링크 오류 방지)',
      );
      return true;
    }

    final File groovy = File('$root/android/build.gradle');
    if (await groovy.exists()) {
      String content = await groovy.readAsString();
      if (content.contains(_markerGroovy)) {
        return false;
      }
      content = '$content\n${_groovyBlock()}';
      await groovy.writeAsString(content);
      log(
        '▌ android/build.gradle 에 **compileSdk $_floor floor** 블록 추가 '
        '(플러그인 AppCompat 리소스 링크 오류 방지)',
      );
      return true;
    }

    log('▌ android/build.gradle(.kts) 없음 — compileSdk floor 패치 생략');
    return false;
  }

  /// Raw block for bash `cat >>` (no leading newline).
  static String ktsBlockForEmbed() => _ktsBlock().trim();

  static String groovyBlockForEmbed() => _groovyBlock().trim();

  static String _ktsBlock() => '''
$_marker
subprojects {
    plugins.withId("com.android.library") {
        extensions.configure<com.android.build.gradle.LibraryExtension> {
            if ((compileSdk ?: 0) < $_floor) {
                compileSdk = $_floor
            }
        }
    }
}
''';

  static String _groovyBlock() => '''
$_markerGroovy
subprojects { subproject ->
    subproject.plugins.withId("com.android.library") {
        def androidExt = subproject.android
        int current = 0
        try {
            if (androidExt.hasProperty("compileSdk") && androidExt.compileSdk != null) {
                current = (androidExt.compileSdk as Integer)
            } else {
                current = ((androidExt.compileSdkVersion ?: "")
                    .replace("android-", "")).toInteger()
            }
        } catch (ignored) {
            current = 0
        }
        if (current < $_floor) {
            if (androidExt.hasProperty("compileSdk")) {
                androidExt.compileSdk = $_floor
            } else {
                androidExt.compileSdkVersion $_floor
            }
        }
    }
}
''';
}
