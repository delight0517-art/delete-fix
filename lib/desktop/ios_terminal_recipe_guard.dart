import 'flutter_ios_space_safe_build_link.dart';
import 'ios_project_path_risk.dart';

/// Ensures clipboard / Terminal scripts never embed unsafe project paths in
/// executable lines (`cd`, `.app` paths, `flutter build` cwd).
abstract final class IosTerminalRecipeGuard {
  IosTerminalRecipeGuard._();

  /// Throws [StateError] when [recipe] would send the user to build from a
  /// canonical path that needs a mirror (comma / space / tab).
  static void assertExecutableLinesUseSafeRoot({
    required String recipe,
    required String canonicalRoot,
    required String safeBuildRoot,
    required bool usedMirror,
  }) {
    if (!IosProjectPathRisk.needsSpaceSafeMirror(canonicalRoot)) {
      return;
    }
    if (!usedMirror) {
      throw StateError(
        'Delete Fix: mirror required for path with comma/space but '
        'recipe was generated without mirror: $canonicalRoot',
      );
    }
    final List<String> bad = _unsafePathVariants(canonicalRoot);
    for (final String line in recipe.split('\n')) {
      final String t = line.trim();
      if (t.isEmpty || t.startsWith('#')) continue;
      if (!_looksExecutable(t)) continue;
      for (final String unsafe in bad) {
        if (unsafe.isNotEmpty && line.contains(unsafe)) {
          throw StateError(
            'Delete Fix: recipe still references unsafe path in: $t',
          );
        }
      }
    }
    if (!recipe.contains(safeBuildRoot)) {
      throw StateError(
        'Delete Fix: mirror recipe must reference safe build root '
        '($safeBuildRoot)',
      );
    }
  }

  static bool _looksExecutable(String trimmed) {
    if (trimmed.startsWith('cd ')) return true;
    if (trimmed.contains('build/ios/iphoneos/Runner.app')) return true;
    if (trimmed.contains('flutter build ios')) return true;
    if (trimmed.contains('devicectl device install')) return true;
    return false;
  }

  static List<String> _unsafePathVariants(String canonical) {
    final Set<String> out = <String>{canonical};
    if (canonical.endsWith('/')) {
      out.add(canonical.substring(0, canonical.length - 1));
    }
    return out
        .where(IosProjectPathRisk.needsSpaceSafeMirror)
        .toList();
  }

  /// Bash snippet: abort early if cwd still has comma/space (stale paste).
  ///
  /// Self-healing order:
  ///   1. `DELETEFIX_MIRROR_ROOT` env var (app-injected rsync mirror) — preferred.
  ///   2. **On-the-fly rsync mirror** — same cache root as
  ///      [FlutterIosSpaceSafeBuildLink] (symlink alone is not enough).
  ///   3. Fail with a clear hint as a last resort.
  static String bashPathGuardAfterCd() {
    final String rsyncBlock =
        FlutterIosSpaceSafeBuildLink.bashOnTheFlyRsyncMirrorSelfHealBlock();
    return '''
# === Delete Fix · 경로 검사 (공백·쉼표 → define flag 실패) ===
deletefix_guard_project_path() {
  if [[ "\$PWD" != *,* && "\$PWD" != *" "* ]]; then
    return 0
  fi
  echo "▌ 경로 검사 실패 — 경로에 공백/쉼표 포함: \$PWD"
  if [[ -n "\${DELETEFIX_MIRROR_ROOT:-}" && -d "\${DELETEFIX_MIRROR_ROOT}" ]]; then
    echo "▌ Delete Fix 미러 경로로 자동 전환 → \$DELETEFIX_MIRROR_ROOT"
    cd "\$DELETEFIX_MIRROR_ROOT"
    export FLUTTER_APPLICATION_PATH="\$DELETEFIX_MIRROR_ROOT"
    return 0
  fi
  local _df_canonical
  if [[ -n "\${DELETEFIX_CANONICAL_ROOT:-}" && -d "\${DELETEFIX_CANONICAL_ROOT}" ]]; then
    _df_canonical="\$DELETEFIX_CANONICAL_ROOT"
  else
    _df_canonical="\$PWD"
  fi
$rsyncBlock
  if [[ -n "\${DELETEFIX_CANONICAL_ROOT:-}" ]]; then
    echo "▌ 등록된 원본 경로: \$DELETEFIX_CANONICAL_ROOT"
  fi
  echo "FAIL: 프로젝트 경로에 쉼표 또는 공백이 있고, rsync 미러 자동 생성도 실패했습니다."
  echo "HINT: Delete Fix 앱에서 「Terminal에서 빌드」를 다시 실행하세요."
  echo "HINT: 폴더 이름의 공백·쉼표를 `-` 로 바꾸거나 「폴더 이름 정리」 버튼을 사용하세요."
  return 1
}
deletefix_guard_project_path || exit 1
# === end path guard ===''';
  }
}
