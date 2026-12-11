import 'dart:io';

/// Native iOS **실기기 빌드·설치 블루프린트** (RiseSync / XcodeGen 프로젝트).
///
/// Encodes: `generic/platform=iOS` → devicectl 분리 설치, optional xcodegen,
/// Debug fast iteration, CoreDevice UUID vs hardware UDID, common device errors.
abstract final class NativeIosDeviceBlueprint {
  NativeIosDeviceBlueprint._();

  static const String capability = 'native_ios_device_blueprint';

  static const List<String> koreanGuidanceLines = <String>[
    '▌ 📱 네이티브 실기기 블루프린트 (RiseSync 계열)',
    '▌ ① `generic/platform=iOS` 로 .app 빌드 → **devicectl** 로 분리 설치',
    '▌    (xcodebuild가 기기 `Device is busy` 로 멈추는 것 방지)',
    '▌ ② 설치: **CoreDevice UUID** (`devicectl list`) — UDID 와 다름',
    '▌ ③ 빠른 UI 테스트: Debug + `RiseSync-Test.entitlements` (HealthKit/HomeKit 생략)',
    '▌ ④ `Untrusted Developer` → 폰 설정 → 일반 → VPN 및 기기 관리 → 신뢰',
  ];

  /// True when [projectRoot] uses XcodeGen (`project.yml`).
  static Future<bool> projectUsesXcodegen(String projectRoot) async {
    final String root = projectRoot.trim();
    if (root.isEmpty) return false;
    return File('$root/project.yml').exists();
  }

  /// Bash: optional xcodegen + blueprint banner (after `cd` project root).
  static String bashBlocks() => r'''
# === Delete Fix · native device blueprint (generic iOS + devicectl) ===
_df_native_blueprint_banner() {
  echo "▌ blueprint · generic/platform=iOS 빌드 → devicectl 분리 설치 (Device busy 방지)"
  echo "▌ blueprint · CoreDevice UUID 로 설치 · UDID(xctrace) 와 다를 수 있음"
}
_df_native_run_xcodegen_if_needed() {
  [ -f project.yml ] || return 0
  # Linked worktrees omit ignored local xcconfigs. Reuse only this repo's
  # canonical config files, without copying secrets or overwriting local files.
  local _common _canonical _config
  _common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  _canonical="${_common%/.git}"
  if [ -n "$_common" ] && [ "$_canonical" != "$PWD" ] && [ -d "$_canonical/.git" ]; then
    while IFS= read -r -d '' _config; do
      grep -Fq -- "$_config" project.yml || continue
      [ -f "$_canonical/$_config" ] || continue
      [ ! -e "$_config" ] && [ ! -L "$_config" ] || continue
      git check-ignore -q -- "$_config" || continue
      mkdir -p "$(dirname "$_config")" || return 1
      ln -s "$_canonical/$_config" "$_config" || return 1
      echo "▌ 기존 저장소의 로컬 xcconfig 연결: $_config"
    done < <(git -C "$_canonical" ls-files -z --others --ignored --exclude-standard -- '*.xcconfig')
  fi
  if [ "${DF_FP_SKIP_XCODEGEN:-0}" = "1" ]; then
    _df_fp_log_skip "xcodegen 생략 (project.yml 동일)" "5"
    return 0
  fi
  if ! command -v xcodegen >/dev/null 2>&1; then
    echo "▌ ⚠ project.yml 있음 — xcodegen 미설치 (brew install xcodegen)"
    return 0
  fi
  echo "▌ xcodegen generate (project.yml → .xcodeproj)"
  xcodegen generate 2>&1 | /usr/bin/sed 's/^/▌   /'
  local _rc=${PIPESTATUS[0]}
  if [ "$_rc" -ne 0 ]; then
    echo "✗ xcodegen 실패 (exit $_rc)"
    exit "$_rc"
  fi
}
# === end native device blueprint ===
''';

  static String bashInvokeBeforeXcodebuild() => r'''
_df_native_blueprint_banner
_df_native_run_xcodegen_if_needed
''';
}
