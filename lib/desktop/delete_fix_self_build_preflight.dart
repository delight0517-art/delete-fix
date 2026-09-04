import 'dart:io';

import 'dart_compile_autofix.dart';
import 'failure_patterns.dart';

/// Runs before in-app `build_release.sh` so syntax errors fail fast (no useless full-clean).
class DeleteFixSelfBuildPreflight {
  DeleteFixSelfBuildPreflight._();

  /// Returns false when `flutter analyze` reports errors (build would fail anyway).
  static Future<bool> analyzeOk({
    required String repoRoot,
    required void Function(String line) log,
    bool allowAutofix = true,
  }) async {
    log('▌ 자체 빌드 전 검사: `flutter analyze` …');
    try {
      final ProcessResult r = await Process.run(
        'flutter',
        <String>['analyze', '--no-fatal-infos'],
        workingDirectory: repoRoot,
      ).timeout(const Duration(minutes: 3));
      final String out = (r.stdout.toString() + r.stderr.toString()).trim();
      if (r.exitCode == 0) {
        log('▌ ✓ analyze 통과 — 빌드를 시작합니다.');
        return true;
      }
      if (allowAutofix && DartCompileAutofix.isEligible(out)) {
        log('▌ 자동 코딩 수리 시도 (Dart 컴파일 오류) …');
        final bool patched = await DartCompileAutofix.attemptRecovery(
          projectRoot: repoRoot,
          logText: out,
          log: log,
        );
        if (patched) {
          return analyzeOk(
            repoRoot: repoRoot,
            log: log,
            allowAutofix: false,
          );
        }
      }
      log('▌ ✗ **Dart 소스 오류** — `flutter clean` / `--full-clean` 만으로는 '
          '고쳐지지 않습니다. 아래 줄을 수정한 뒤 다시 빌드하세요.');
      for (final String line in out.split('\n').take(12)) {
        if (line.trim().isEmpty) continue;
        if (line.contains('Error:') ||
            line.contains("isn't a type") ||
            line.contains('•')) {
          log('▌   $line');
        }
      }
      if (failureLogLooksLikeFlutterDartCompileError(out)) {
        log(
          '▌ 자동 수리로 고칠 수 없으면 Cursor/에디터에서 `.dart` 를 수정한 뒤 '
          '「Delete Fix 자체 최신 빌드」를 다시 누르세요.',
        );
      }
      return false;
    } on Exception catch (e) {
      log('▌ analyze 실행 실패 ($e) — 빌드는 계속 시도합니다.');
      return true;
    }
  }
}
