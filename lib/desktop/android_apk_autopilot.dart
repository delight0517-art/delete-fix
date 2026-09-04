import 'dart:io';

import 'android_compile_sdk_align_patch.dart';
import 'android_jvm_align_patch.dart';
import 'failure_patterns.dart';
import 'silent_log.dart';

/// Automatic fixes before retrying `flutter build apk` (Gradle/SDK/cache).
class AndroidApkAutopilot {
  AndroidApkAutopilot._();

  static final Set<String> _recoveryDoneForProject = <String>{};

  /// Whether this failure log is worth an automatic repair pass.
  static bool isEligible(String logText) {
    if (logText.trim().isEmpty) return false;
    // Dart/API errors in the target app — `flutter clean` does not fix these.
    if (failureLogLooksLikeFlutterDartCompileError(logText)) return false;
    if (failureLogLooksLikeAndroidApkGradleNotProduced(logText)) return true;
    if (failureLogLooksLikeAndroidSdkMissing(logText)) return true;
    if (failureLogLooksLikeAndroidGradlePluginConflict(logText)) return true;
    if (failureLogLooksLikeAndroidMinSdkConflict(logText)) return true;
    if (failureLogLooksLikeAndroidJvmTargetMismatch(logText)) return true;
    if (failureLogLooksLikeGradleAfterEvaluateAlreadyEvaluated(logText)) {
      return true;
    }
    if (failureLogLooksLikeGradleSourceCompatibilityFinalized(logText)) {
      return true;
    }
    if (failureLogLooksLikeAndroidResourceLinkingAppCompat(logText)) {
      return true;
    }
    return false;
  }

  /// Extra `flutter build apk` flags after seeing specific log errors.
  static List<String> suggestedBuildFlags(String logText) {
    final List<String> out = <String>[];
    if (failureLogLooksLikeAndroidGradleDependencyValidation(logText)) {
      out.add('--android-skip-build-dependency-validation');
    }
    return out;
  }

  /// Runs repair steps once per [projectRoot] per app session. Returns true if
  /// any step ran (caller should retry build).
  static Future<bool> attemptRecovery({
    required String projectRoot,
    required String logText,
    required void Function(String line) log,
  }) async {
    final String key = projectRoot.trim();
    if (key.isEmpty || !isEligible(logText)) return false;
    if (_recoveryDoneForProject.contains(key)) {
      log('▌ 자동 복구는 이 프로젝트당 한 번만 실행됩니다 (이미 시도함).');
      return false;
    }
    _recoveryDoneForProject.add(key);

    log('▌ ─── Android APK 자동 복구 (Gradle/SDK/캐시) ───');
    await SilentLog.info('android_apk_autopilot', 'start project=$key');

    var steps = 0;

    if (failureLogLooksLikeAndroidSdkMissing(logText)) {
      steps += await _acceptAndroidLicenses(log) ? 1 : 0;
    }

    steps += await _runFlutterPubGet(projectRoot, log) ? 1 : 0;

    if (failureLogLooksLikeAndroidApkGradleNotProduced(logText) ||
        failureLogLooksLikeAndroidGradlePluginConflict(logText) ||
        failureLogLooksLikeAndroidMinSdkConflict(logText)) {
      steps += await _runFlutterClean(projectRoot, log) ? 1 : 0;
      steps += await _runGradleClean(projectRoot, log) ? 1 : 0;
    }

    steps += await _ensureGradlewExecutable(projectRoot, log) ? 1 : 0;

    if (failureLogLooksLikeGradleAfterEvaluateAlreadyEvaluated(logText)) {
      steps += await AndroidJvmAlignPatch.repairAfterEvaluateConflictIfNeeded(
            projectRoot: projectRoot,
            log: log,
          )
          ? 1
          : 0;
    }

    if (failureLogLooksLikeGradleSourceCompatibilityFinalized(logText)) {
      steps += await AndroidJvmAlignPatch.repairCompileOptionsFinalizedIfNeeded(
            projectRoot: projectRoot,
            log: log,
          )
          ? 1
          : 0;
    }

    if (failureLogLooksLikeAndroidJvmTargetMismatch(logText)) {
      steps += await AndroidJvmAlignPatch.applyIfNeeded(
            projectRoot: projectRoot,
            log: log,
          )
          ? 1
          : 0;
    }

    if (failureLogLooksLikeAndroidResourceLinkingAppCompat(logText) ||
        failureLogLooksLikeAndroidCompileSdkKtsScriptError(logText)) {
      steps += await AndroidCompileSdkAlignPatch.repairBrokenKtsBlockIfNeeded(
            projectRoot: projectRoot,
            log: log,
          )
          ? 1
          : 0;
      steps += await AndroidCompileSdkAlignPatch.applyIfNeeded(
            projectRoot: projectRoot,
            log: log,
          )
          ? 1
          : 0;
    }

    if (steps == 0) {
      log('▌ 자동 복구: 적용할 안전한 단계가 없었어요.');
      return false;
    }

    log('▌ 자동 복구 $steps단계 완료 — APK 빌드를 **한 번** 다시 시도합니다.');
    if (failureLogLooksLikeAndroidGradleDependencyValidation(logText)) {
      log(
        '▌ 재시도 시 `--android-skip-build-dependency-validation` 플래그를 '
        '붙입니다 (Flutter/AGP 버전 경고 우회).',
      );
    }
    return true;
  }

  static Future<bool> _runFlutterPubGet(
    String projectRoot,
    void Function(String line) log,
  ) async {
    log('▌ `flutter pub get` …');
    final int code = await _runFlutter(projectRoot, <String>['pub', 'get']);
    if (code == 0) {
      log('▌ ✓ pub get 완료');
      return true;
    }
    log('▌ ⚠ pub get exit $code (계속 진행)');
    return false;
  }

  static Future<bool> _runFlutterClean(
    String projectRoot,
    void Function(String line) log,
  ) async {
    log('▌ `flutter clean` (오래된 Gradle/APK 캐시 정리) …');
    final int code = await _runFlutter(projectRoot, <String>['clean']);
    if (code == 0) {
      log('▌ ✓ flutter clean 완료');
      return true;
    }
    log('▌ ⚠ flutter clean exit $code');
    return false;
  }

  static Future<bool> _runGradleClean(
    String projectRoot,
    void Function(String line) log,
  ) async {
    final File gradlew = File('$projectRoot/android/gradlew');
    if (!await gradlew.exists()) {
      log('▌ android/gradlew 없음 — Gradle clean 생략');
      return false;
    }
    log('▌ `android/gradlew clean` …');
    try {
      final ProcessResult r = await Process.run(
        './gradlew',
        <String>['clean'],
        workingDirectory: '$projectRoot/android',
      ).timeout(const Duration(minutes: 8));
      if (r.exitCode == 0) {
        log('▌ ✓ Gradle clean 완료');
        return true;
      }
      final String tail = _tail(r.stdout.toString() + r.stderr.toString());
      if (tail.isNotEmpty) log('▌ Gradle: $tail');
    } on Exception catch (e) {
      log('▌ Gradle clean 실패: $e');
    }
    return false;
  }

  static Future<bool> _ensureGradlewExecutable(
    String projectRoot,
    void Function(String line) log,
  ) async {
    final File gradlew = File('$projectRoot/android/gradlew');
    if (!await gradlew.exists()) return false;
    try {
      await Process.run('chmod', <String>['+x', gradlew.path]);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _acceptAndroidLicenses(
    void Function(String line) log,
  ) async {
    log('▌ Android SDK 라이선스 자동 수락 시도 …');
    try {
      final ProcessResult r = await Process.run(
        '/bin/bash',
        <String>[
          '-lc',
          'yes | flutter doctor --android-licenses 2>&1 | tail -20',
        ],
      ).timeout(const Duration(minutes: 3));
      final String out = (r.stdout.toString() + r.stderr.toString()).trim();
      if (out.isNotEmpty) {
        for (final String line in out.split('\n').take(8)) {
          if (line.trim().isNotEmpty) log('▌   $line');
        }
      }
      if (r.exitCode == 0) {
        log('▌ ✓ android-licenses 완료');
        return true;
      }
      log('▌ ⚠ licenses exit ${r.exitCode} — Android Studio에서 수동 수락 필요할 수 있어요');
    } on Exception catch (e) {
      log('▌ licenses 실패: $e');
    }
    return false;
  }

  static Future<int> _runFlutter(
    String projectRoot,
    List<String> args,
  ) async {
    final String? flutter = await _resolveFlutterBin();
    if (flutter == null) return 127;
    final ProcessResult r = await Process.run(
      flutter,
      args,
      workingDirectory: projectRoot,
    ).timeout(const Duration(minutes: 15));
    return r.exitCode;
  }

  static Future<String?> _resolveFlutterBin() async {
    final ProcessResult which = await Process.run('which', <String>['flutter']);
    if (which.exitCode == 0) {
      final String p = which.stdout.toString().trim();
      if (p.isNotEmpty) return p;
    }
    for (final String p in <String>[
      '/opt/homebrew/bin/flutter',
      '/usr/local/bin/flutter',
    ]) {
      if (await File(p).exists()) return p;
    }
    return null;
  }

  static String _tail(String text, {int maxLines = 4}) {
    final List<String> lines = text
        .split('\n')
        .map((String s) => s.trim())
        .where((String s) => s.isNotEmpty)
        .toList();
    if (lines.isEmpty) return '';
    return lines.sublist(lines.length > maxLines ? lines.length - maxLines : 0).join(' · ');
  }
}
