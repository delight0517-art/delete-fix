import 'dart_material_icon_autofix.dart';
import 'flutter_ios_native_assets_fix.dart';
import 'ios_coredevice_tunnel_warmup.dart';
import 'ios_derived_data_corruption_autofix.dart';
import 'ios_entitlement_provisioning_fix.dart';
import 'ios_appex_duplicate_bundle_fix.dart';
import 'ios_install_framework_codesign_fix.dart';
import 'receive_sharing_intent_extension_fix.dart';
import 'stale_mirror_dart_autofix.dart';
import 'swift_ios_sdk_api_patches.dart';
import 'swift_target_membership_fix.dart';
import 'xcode_info_plist_collision_fix.dart';

/// Wraps a build script [body] (raw xcodebuild / flutter build commands) with
/// Delete Fix's terminal-side auto-fix runner.
///
/// The wrapped script:
///   1. Tees all build output into a per-project log file.
///   2. Runs the original build commands in a subshell.
///   3. On non-zero exit, runs each embedded Python autofix script against
///      the log. If **any** of them applies a patch (exit 0), the build is
///      re-run **once** (the autofix-budget check at the per-pattern Dart
///      side is not duplicated here, but each script bails on exit 2 when its
///      pattern isn't present, so unmatched patterns add no overhead).
///   4. Exits with the LAST attempt's status.
///
/// To teach the terminal path about a new self-healing pattern, add a new
/// `pythonAutofixSource` constant to a sibling module and include it in
/// [_pythonAutofixes] below.
abstract final class TerminalAutofixWrapper {
  TerminalAutofixWrapper._();

  /// Ordered list of `(id, pythonSource)`. The id is used as the temp-file
  /// suffix so each script lands in its own file and any debugging
  /// `print('[xxx-autofix] …')` output is unambiguous.
  ///
  /// Add a new entry here when you ship a new Python autofix module. Order
  /// matters only for log readability — every script runs every time, each
  /// short-circuits via exit-code 2 when its pattern is absent.
  static const List<({String id, String source})> _pythonAutofixes =
      <({String id, String source})>[
    (id: 'stalemirror', source: StaleMirrorDartAutofix.pythonAutofixSource),
    (id: 'darticon', source: DartMaterialIconAutofix.pythonAutofixSource),
    (id: 'entitlementprov', source: IosEntitlementProvisioningFix.pythonAutofixSource),
    (id: 'rsishareext', source: ReceiveSharingIntentExtensionFix.pythonAutofixSource),
    (id: 'appexdup', source: IosAppexDuplicateBundleFix.pythonAutofixSource),
    (id: 'deriveddata', source: IosDerivedDataCorruptionAutofix.pythonAutofixSource),
    (id: 'frameworksign', source: IosInstallFrameworkCodesignFix.pythonAutofixSource),
    (id: 'nativeassets', source: FlutterIosNativeAssetsFix.pythonAutofixSource),
    (id: 'infoplist', source: XcodeInfoPlistCollisionFix.pythonAutofixSource),
    (id: 'swiftapi', source: SwiftIosSdkApiPatches.pythonAutofixSource),
    (id: 'swifttarget', source: SwiftTargetMembershipFix.pythonAutofixSource),
  ];

  /// Bash `deletefix_report_dart_error` function: detects a **Dart/Flutter
  /// source compile error** in the build log and prints an explicit
  /// "fix the code yourself — Delete Fix won't touch it" report.
  ///
  /// This is deliberately **not** an auto-fix. A Dart syntax error, an
  /// undefined getter (`'PlatformBlockCopy' isn't defined`), or a missing
  /// import is a *business-logic* bug, not a cache/Xcode-config problem. If
  /// self-heal tried to "repair" it by deleting caches and retrying, it would
  /// just burn time, and editing the source line itself risks breaking app
  /// behaviour. So the correct design is: detect precisely, point the developer
  /// at the exact `file:line`, and stop on the failing exit status.
  ///
  /// Returns 0 (and prints the report) when a Dart compile error is present so
  /// the caller can skip the generic "no pattern matched" message; returns 1
  /// when the log has no Dart compile error.
  ///
  /// Mirrors the Dart-side detector
  /// `failureLogLooksLikeFlutterDartCompileError` so the terminal path and the
  /// in-app orchestrator agree on what counts as an un-healable code error.
  static const String dartCompileErrorReportSnippet = r'''
deletefix_report_dart_error() {
  # 0 = printed a Dart code-error report (do NOT clean cache / retry)
  # 1 = no Dart compile error in the log
  if /usr/bin/grep -aq 'Target kernel_snapshot_program failed' "$DELETEFIX_LOG" 2>/dev/null \
     || /usr/bin/grep -aEq "Error: .* isn't defined" "$DELETEFIX_LOG" 2>/dev/null \
     || /usr/bin/grep -aEq "Error when reading '[^']+\\.dart': No such file or directory" "$DELETEFIX_LOG" 2>/dev/null \
     || /usr/bin/grep -aEq '\.dart:[0-9]+:[0-9]+: ?Error:' "$DELETEFIX_LOG" 2>/dev/null; then
    echo "▌ 🚨 Delete Fix · Dart 코드 자체의 문법 에러/오타입니다 (캐시 문제 아님)."
    if /usr/bin/grep -aq "No such file or directory" "$DELETEFIX_LOG" 2>/dev/null; then
      if [ -n "${DELETE_FIX_CANONICAL_ROOT:-}" ] && [ "$DELETE_FIX_CANONICAL_ROOT" != "$DELETEFIX_PROJECT_ROOT" ]; then
        echo "▌    **공백·쉼표 경로 미러**에서 `lib/` 가 원본보다 오래됐을 수 있어요."
        echo "▌    위 자동 수리가 lib/ rsync 를 시도했어요 — 실패 시 「Terminal에서 빌드」로 스크립트 재생성."
      else
        echo "▌    **import 대상 .dart 파일이 프로젝트에 없어요** — Git 누락·rename 후 import 미수정."
        echo "▌    Delete Fix 앱이 실패 후 import 경로 수정·임시 스텁을 시도할 수 있어요."
      fi
    fi
    echo "▌    캐시를 지우거나 코드를 강제로 고치지 않습니다 — 직접 수정해야 해요."
    echo "▌ ──────────────────────────────────────────────"
    echo "▌ 🔍 발견된 코드 에러:"
    /usr/bin/grep -anE "(\.dart:[0-9]+:[0-9]+: ?Error:|^Error:|isn't defined|Error when reading ')" "$DELETEFIX_LOG" 2>/dev/null \
      | /usr/bin/sed 's/^/▌   /' \
      | /usr/bin/tail -n 12
    echo "▌ ──────────────────────────────────────────────"
    echo "▌ 👉 위 Dart 파일의 해당 줄을 열어 오타/누락된 import 를 직접 고쳐주세요."
    {
      echo ""
      echo "▌ Delete Fix · dart diagnosis (appended to disk log for Cursor)"
      /usr/bin/grep -anE "(\.dart:[0-9]+:[0-9]+: ?Error:|^Error:|isn't defined|Error when reading ')" "$DELETEFIX_LOG" 2>/dev/null \
        | /usr/bin/tail -n 20
    } >> "$DELETEFIX_LOG"
    return 0
  fi
  return 1
}
''';

  static const String xcodeAccountRequiredGuard = r'''
deletefix_report_xcode_account_required() {
  if /usr/bin/grep -aqF 'No Accounts: Add a new account' "$DELETEFIX_LOG" 2>/dev/null; then
    echo "▌ Xcode 개발자 계정이 없어 같은 빌드를 자동 반복하지 않습니다."
    echo "▌ Xcode → Settings → Accounts에서 로그인한 뒤 Delete Fix에서 다시 시도하세요."
    return 0
  fi
  return 1
}
''';

  /// Bash `deletefix_report_swift_scope_error` function: detects Swift
  /// `Cannot find 'Type' in scope` compiler failures and prints a focused
  /// checklist. This is a source-level app error (missing target membership /
  /// missing import / renamed symbol), so we diagnose clearly and skip generic
  /// "no pattern matched" output noise.
  static const String swiftScopeErrorReportSnippet = r'''
deletefix_report_swift_scope_error() {
  # 0 = printed a Swift missing-symbol report
  # 1 = no matching Swift scope error found
  if ! /usr/bin/grep -Eq "Swift Compiler Error|Cannot find '.*' in scope" "$DELETEFIX_LOG" 2>/dev/null; then
    return 1
  fi
  if ! /usr/bin/grep -Eq "Cannot find '.*' in scope" "$DELETEFIX_LOG" 2>/dev/null; then
    return 1
  fi

  local _sym _loc
  _sym=$(/usr/bin/sed -nE "s/.*Cannot find '([[:alnum:]_]+)' in scope.*/\1/p" "$DELETEFIX_LOG" | /usr/bin/head -n 1)
  _loc=$(/usr/bin/sed -nE "s#^(/.*\.swift:[0-9]+:[0-9]+).*$#\1#p" "$DELETEFIX_LOG" | /usr/bin/head -n 1)

  echo "▌ 🚨 Delete Fix · Swift 심볼 누락 (코드/타깃 설정 오류)"
  if [ -n "$_sym" ]; then
    echo "▌   심볼: $_sym"
  fi
  if [ -n "$_loc" ]; then
    echo "▌   위치: $_loc"
  fi
  echo "▌ ──────────────────────────────────────────────"
  if [[ "${_sym:-}" == *Factory ]]; then
    echo "▌ Factory 타입 누락 패턴: 해당 .swift 파일이 Runner Target Membership에서 빠진 경우가 많습니다."
  fi
  echo "▌ 체크리스트:"
  echo "▌  1) Xcode에서 Runner 열기 (ios/Runner.xcworkspace)"
  echo "▌  2) 누락 심볼 정의 파일(.swift) 선택 → File Inspector → Target Membership → Runner 체크"
  echo "▌  3) 사용하는 파일(ScreenTimeBridge/AppDelegate 등)에 필요한 import 확인"
  echo "▌  4) Product → Clean Build Folder 후 재빌드"
  echo "▌ ──────────────────────────────────────────────"
  echo "▌ 로그: $DELETEFIX_LOG"
  return 0
}
''';

  /// Bash report for native xcodebuild Swift source errors (`.swift:line:col:
  /// error:`). Not signing / entitlement — avoids false AlarmKit import noise.
  static const String swiftSourceErrorReportSnippet = r'''
deletefix_report_swift_source_error() {
  if ! /usr/bin/grep -qE '\.swift:[0-9]+:[0-9]+: error:' "$DELETEFIX_LOG" 2>/dev/null; then
    return 1
  fi
  if ! /usr/bin/grep -qE '\*\* BUILD FAILED \*\*|The following build commands failed:' "$DELETEFIX_LOG" 2>/dev/null; then
    return 1
  fi
  if /usr/bin/grep -q 'problem signing your application' "$DELETEFIX_LOG" 2>/dev/null; then
    return 1
  fi

  echo "▌ 🚨 Delete Fix · Swift 소스 코드 컴파일 오류 (서명·Delete Fix 문제 아님)"
  echo "▌    Xcode가 프로젝트 `.swift` 파일 문법/타입을 거부했어요."
  echo "▌ ──────────────────────────────────────────────"
  echo "▌ 🔍 발견된 Swift 에러 (최근):"
  /usr/bin/grep -E '\.swift:[0-9]+:[0-9]+: error:' "$DELETEFIX_LOG" 2>/dev/null \
    | /usr/bin/grep -v '/Pods/' \
    | /usr/bin/grep -v '/DerivedData/' \
    | /usr/bin/sed 's/^/▌   /' \
    | /usr/bin/tail -n 10
  echo "▌ ──────────────────────────────────────────────"
  if /usr/bin/grep -q "static member '" "$DELETEFIX_LOG" 2>/dev/null \
     && /usr/bin/grep -q 'cannot be used on instance' "$DELETEFIX_LOG" 2>/dev/null; then
    echo "▌ 💡 `static` 함수/프로퍼티는 `Self.` 또는 타입 이름으로 호출하세요."
  fi
  if /usr/bin/grep -q "extraneous argument label 'category:'" "$DELETEFIX_LOG" 2>/dev/null; then
    echo "▌ 💡 `RiseLog.log(메시지, \"카테고리\")` — `category:` 라벨은 없어요."
  fi
  if /usr/bin/grep -Eq "Cannot find '.*' in scope" "$DELETEFIX_LOG" 2>/dev/null; then
    echo "▌ 💡 심볼 누락: 함수 이름 오타·import·Target Membership 을 확인하세요."
  fi
  echo "▌ 👉 위 파일·줄을 Xcode에서 열어 고친 뒤 「Terminal에서 빌드」를 다시 실행하세요."
  echo "▌ 로그: $DELETEFIX_LOG"
  DELETEFIX_SWIFT_SOURCE_ERR=0
  return 0
}
''';

  /// Bash report when project path commas/spaces broke `DART_DEFINES`.
  static const String commaPathDefineFlagReportSnippet = r'''
deletefix_report_comma_path_define_flag() {
  if ! /usr/bin/grep -qi 'Improperly formatted define flag' "$DELETEFIX_LOG" 2>/dev/null; then
    return 1
  fi
  echo "▌ 🚨 Delete Fix · 프로젝트 경로 공백·쉼표 (define flag)"
  echo "▌   Flutter/Xcode가 쉼표 경로를 split → \`Improperly formatted define flag\`"
  echo "▌   (예: \`AI chat, Educate/…\` → \`Educate/프로젝트/lib/main.dart\` 조각만 보임)"
  echo "▌ ──────────────────────────────────────────────"
  echo "▌ ✅ Delete Fix self-heal: **rsync 미러** (symlink만으로는 부족)"
  echo "▌   iPhone 탭 → **「Terminal에서 빌드」** 재실행 (최신 Delete Fix)"
  echo "▌   또는 앱 실패 로그 → **Debug 설치 (미러)** / **폴더 이름 정리**"
  echo "▌ 로그: $DELETEFIX_LOG"
  return 0
}
''';

  /// When release Terminal pipeline failed but project has `tool/install_iphone.sh`.
  static const String projectInstallFallbackReportSnippet = r'''
deletefix_report_project_install_fallback() {
  if /usr/bin/grep -q '프로젝트 설치 스크립트' "$DELETEFIX_LOG" 2>/dev/null \
     && ! /usr/bin/grep -q 'flutter pub get' "$DELETEFIX_LOG" 2>/dev/null \
     && ! /usr/bin/grep -q 'flutter build ios' "$DELETEFIX_LOG" 2>/dev/null; then
    echo "▌ ─── Delete Fix · 프로젝트 설치 스크립트 즉시 실패 ───"
    echo "▌ 이미 \`tool/install_iphone.sh\` **profile** 경로였지만, 로그가 거의 없이 끝났어요."
    echo "▌ 원인: 구버전 Delete Fix가 **device ID를 스크립트 argv[1]에 안 넘김**"
    echo "▌   → \`flutter devices\` awk 가 \`(mobile)\` 를 잡아 devicectl 이 exit 255."
    echo "▌ ✅ iPhone 탭 → **「Terminal에서 빌드」** (최신 Delete Fix · device ID 전달)"
    echo "▌    또는: cd 프로젝트 && bash tool/install_iphone.sh <CoreDevice-UUID>"
    return 0
  fi
  if [ -f "$DELETEFIX_PROJECT_ROOT/scripts/self-heal-install.sh" ]; then
    echo "▌ ─── Delete Fix · 프로젝트 self-heal-install ───"
    echo "▌ 이 프로젝트는 \`scripts/self-heal-install.sh\` **검증 경로**가 있어요."
    echo "▌ iPhone 탭 → **「Terminal에서 빌드」** (최신 Delete Fix는 자동 사용) 또는"
    echo "▌ **「프로젝트 rebuild」** 버튼."
    return 0
  fi
  if [ -f "$DELETEFIX_PROJECT_ROOT/version.json" ]; then
    if python3 -c "
import json, pathlib, sys, os
root = pathlib.Path(os.environ['DELETEFIX_PROJECT_ROOT'])
try:
    data = json.loads((root / 'version.json').read_text())
    script = data.get('rebuild', {}).get('native-ios-device', '')
    sys.exit(0 if script and (root / script).is_file() else 1)
except Exception:
    sys.exit(1)
" 2>/dev/null; then
      echo "▌ ─── Delete Fix · 프로젝트 rebuild (version.json) ───"
      echo "▌ Terminal Delete Fix 스크립트가 실패했지만 이 프로젝트는"
      echo "▌ \`scripts/rebuild.sh native-ios-device\` 로 **검증된 self-heal 경로**가 있어요."
      echo "▌ iPhone 탭 → **「Terminal에서 빌드」** (최신 Delete Fix는 자동 사용) 또는"
      echo "▌ **「프로젝트 rebuild」** 버튼을 누르세요."
      return 0
    fi
  fi
  local _script=""
  for _c in scripts/install-device-native.sh tool/install_iphone.sh scripts/install_iphone.sh tool/install_ios.sh; do
    if [ -f "$DELETEFIX_PROJECT_ROOT/$_c" ]; then
      _script="$_c"
      break
    fi
  done
  [ -n "$_script" ] || return 1
  if /usr/bin/grep -qE "Built build/ios/iphoneos|BUILD SUCCEEDED|✓ Built build/ios" "$DELETEFIX_LOG" 2>/dev/null; then
    return 1
  fi
  echo "▌ ─── Delete Fix · 프로젝트 설치 스크립트 (profile 우회) ───"
  echo "▌ Terminal **release** 가 실패했지만, 이 프로젝트의 \`$_script\` 는"
  echo "▌ \`flutter build ios --profile\` + devicectl 로 **성공한 적이 있는** 얇은 경로예요."
  echo "▌ Delete Fix iPhone 탭 → **「프로젝트 설치 스크립트」** 또는"
  echo "▌ 실패 로그의 **「Profile로 시도 (Isle와 동일)」** 버튼을 사용하세요."
  echo "▌ (release 와 profile 은 다른 빌드 — 스토어 제출 전에는 release 도 확인)"
  return 0
}
''';

  /// Composes the full bash script (preamble + autofix runner + body + retry
  /// + footer) and returns it.
  ///
  /// - [preamble] is the result of `TerminalScriptHeader.bashPreamble(...)`
  ///   (or any other shebang+comment header).
  /// - [setOptions] is the `set -...` line to start the wrapped runner with
  ///   (e.g. `set -uo pipefail`).
  /// - [body] is the actual build command text (single-line or multi-line).
  ///   It runs inside a bash function so multi-line `||` chains stay scoped.
  /// - [projectRoot] / [logPath] become `$DELETEFIX_PROJECT_ROOT` and
  ///   `$DELETEFIX_LOG` for the embedded Python autofixes.
  /// - [scriptKindKo] appears in the final exit footer message
  ///   (e.g. "Mac 빌드 스크립트" or "iPhone 빌드·설치 스크립트").
  /// - [bodyRunsWithSetE] = `true` if [body] already relies on `set -e` to
  ///   abort on error; when `true` the runner adds `set -e` inside the
  ///   function so `tee | run` reports the right exit code via PIPESTATUS.
  /// - [sentinelPath] when set (external Terminal pipeline), writes
  ///   `success` / `failed` for Delete Fix job drawer polling.
  static String compose({
    required String preamble,
    required String setOptions,
    required String body,
    required String projectRoot,
    required String logPath,
    required String scriptKindKo,
    bool bodyRunsWithSetE = true,
    String? sentinelPath,
    String? cancelPath,
    String? pidFilePath,
    String completionHook = '',
    String successKoMessage = '빌드·설치가 완료됐어요. 이 창을 닫아도 됩니다.',
  }) {
    final String qRoot = _shellQuote(projectRoot);
    final String qLog = _shellQuote(logPath);
    final String? sentinel = sentinelPath?.trim();
    final bool useSentinel = sentinel != null && sentinel.isNotEmpty;
    final String qSentinel = useSentinel ? _shellQuote(sentinel) : '';
    final String? cancelMarker = cancelPath?.trim();
    final bool useCancelMarker = cancelMarker != null && cancelMarker.isNotEmpty;
    final String qCancelMarker =
        useCancelMarker ? _shellQuote(cancelMarker) : '';
    final String cancelInit = useCancelMarker
        ? '''
DELETEFIX_CANCEL_FILE=$qCancelMarker
DELETEFIX_WAS_CANCELLED=0
'''
        : '''
DELETEFIX_CANCEL_FILE=
DELETEFIX_WAS_CANCELLED=0
''';
    final String? pidFile = pidFilePath?.trim();
    final bool usePidFile = pidFile != null && pidFile.isNotEmpty;
    final String qPidFile = usePidFile ? _shellQuote(pidFile) : '';
    final String pidInit = usePidFile
        ? '''
DELETEFIX_PID_FILE=$qPidFile
printf '%s\\n' "\$\$" > "\$DELETEFIX_PID_FILE"
'''
        : 'DELETEFIX_PID_FILE=\n';
    final String sentinelInit = useSentinel
        ? '''
DELETEFIX_SENTINEL=$qSentinel
rm -f "\$DELETEFIX_SENTINEL"
'''
        : '';
    final String sentinelFooter = useSentinel
        ? '''
if [[ \$DELETEFIX_WAS_CANCELLED -eq 1 ]]; then
  echo "cancelled" > "\$DELETEFIX_SENTINEL"
elif [[ \$DELETEFIX_STATUS -eq 0 ]]; then
  echo ""
  echo "✓ $successKoMessage"
  echo "success" > "\$DELETEFIX_SENTINEL"
else
  echo "failed" > "\$DELETEFIX_SENTINEL"
fi
'''
        : '';

    // Each Python autofix gets its own heredoc + temp file + cleanup trap.
    final StringBuffer pyBlocks = StringBuffer();
    final StringBuffer pyTrapList = StringBuffer();
    final StringBuffer pyTryList = StringBuffer();

    for (int i = 0; i < _pythonAutofixes.length; i++) {
      final ({String id, String source}) e = _pythonAutofixes[i];
      final String varName = 'DELETEFIX_AUTOFIX_${e.id.toUpperCase()}';
      pyBlocks.writeln(
        '$varName="\$(mktemp -t delete_fix_${e.id}.XXXXXX.py)"',
      );
      pyBlocks.writeln(
        "cat > \"\$$varName\" <<'DELETEFIX_PYEOF_${e.id.toUpperCase()}'",
      );
      pyBlocks.writeln(e.source);
      pyBlocks.writeln('DELETEFIX_PYEOF_${e.id.toUpperCase()}');
      pyBlocks.writeln();

      if (i > 0) pyTrapList.write(' ');
      pyTrapList.write('"\$$varName"');

      pyTryList.writeln('''
  if python3 "\$$varName" "\$DELETEFIX_PROJECT_ROOT" "\$DELETEFIX_LOG"; then
    deletefix_autofix_any_ok=0
  fi''');
    }

    if (useCancelMarker) {
      if (pyTrapList.isNotEmpty) pyTrapList.write(' ');
      pyTrapList.write('"\$DELETEFIX_CANCEL_FILE"');
    }
    if (usePidFile) {
      if (pyTrapList.isNotEmpty) pyTrapList.write(' ');
      pyTrapList.write('"\$DELETEFIX_PID_FILE"');
    }

    final String setInsideRunner = bodyRunsWithSetE ? '  set -e\n' : '';

    return '''$preamble$setOptions

DELETEFIX_PROJECT_ROOT=$qRoot
DELETEFIX_LOG=$qLog
DELETEFIX_SWIFT_SOURCE_ERR=1
$cancelInit
$pidInit
$sentinelInit
${pyBlocks.toString().trimRight()}

trap 'rm -f ${pyTrapList.toString()}' EXIT

# Start a fresh session log (keep path stable — Delete Fix tails this file).
{
  echo "# Delete Fix Terminal session \$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "# project: \$DELETEFIX_PROJECT_ROOT"
} > "\$DELETEFIX_LOG"

deletefix_run_build() {
$setInsideRunner$body
}

deletefix_log_reports_already_installed_version() {
  /usr/bin/grep -Eq 'Refusing MOA ([^:[:space:]]+): it is not newer than verified installed-version floor in source \\1([.[:space:]]|\$)' "\$DELETEFIX_LOG"
}

deletefix_try_autofix() {
  # Returns 0 if ANY embedded autofix applied a remediation (caller should
  # retry the build), non-zero if none matched. Each script self-skips on
  # exit-code 2 when its specific pattern is absent.
  if ! command -v python3 >/dev/null 2>&1; then
    echo "▌ Delete Fix · 자동 수리 건너뜀 (python3 없음)"
    return 1
  fi
  deletefix_autofix_any_ok=1
${pyTryList.toString().trimRight()}
  return \$deletefix_autofix_any_ok
}
$dartCompileErrorReportSnippet
$xcodeAccountRequiredGuard
$swiftScopeErrorReportSnippet
$swiftSourceErrorReportSnippet
$commaPathDefineFlagReportSnippet
$projectInstallFallbackReportSnippet
${IosEntitlementProvisioningFix.bashManualStepsReportSnippet}
${ReceiveSharingIntentExtensionFix.bashReportSnippet}
${IosCoredeviceTunnelWarmup.bashInstallFailureReportSnippet}
# First attempt — tee output to both the user's Terminal and the log.
if [[ -n \$DELETEFIX_CANCEL_FILE && -e \$DELETEFIX_CANCEL_FILE ]]; then
  DELETEFIX_WAS_CANCELLED=1
  DELETEFIX_STATUS=130
else
  deletefix_run_build 2>&1 | _df_tee_ts_pipe "\$DELETEFIX_LOG"
  DELETEFIX_STATUS=\${PIPESTATUS[0]}
fi

if [[ -n \$DELETEFIX_CANCEL_FILE && -e \$DELETEFIX_CANCEL_FILE ]]; then
  DELETEFIX_WAS_CANCELLED=1
  DELETEFIX_STATUS=130
  echo "▌ Delete Fix · 취소를 받아 이 작업을 종료합니다."
elif [[ \$DELETEFIX_STATUS -ne 0 ]] && deletefix_recover_install_success_exit; then
  DELETEFIX_STATUS=0
elif [[ \$DELETEFIX_STATUS -ne 0 ]] && deletefix_log_reports_already_installed_version; then
  echo "✓ 이미 최신 버전 설치됨! (요청 버전과 확인된 기기 설치 버전이 같습니다)"
  DELETEFIX_STATUS=0
elif [[ \$DELETEFIX_STATUS -ne 0 ]]; then
  echo ""
  if deletefix_log_build_succeeded; then
    echo "▌ ─── Delete Fix · 설치 실패 (빌드는 성공 · exit \$DELETEFIX_STATUS) ───"
    deletefix_report_install_device_not_found || true
    echo "▌ 로그: \$DELETEFIX_LOG"
  else
    echo "▌ ─── Delete Fix · 빌드 실패 자동 진단 (exit \$DELETEFIX_STATUS) ───"
    if deletefix_report_xcode_account_required; then
      : # Apple account setup requires an owner action; alternate build routes cannot add it.
    elif deletefix_try_autofix; then
      echo "▌ ↻ Delete Fix · 자동 수리 적용 — 빌드를 한 번 더 시도합니다"
      echo ""
      deletefix_run_build 2>&1 | _df_tee_ts_pipe -a "\$DELETEFIX_LOG"
      DELETEFIX_STATUS=\${PIPESTATUS[0]}
    elif deletefix_report_dart_error; then
      : # Dart 코드 에러 — 위에 안내함. 자동 수리/재시도하지 않습니다.
      echo "▌ 로그: \$DELETEFIX_LOG"
    elif deletefix_report_swift_scope_error; then
      : # Swift 심볼 누락 — 위에 안내함. 자동 수리/재시도하지 않습니다.
      echo "▌ 로그: \$DELETEFIX_LOG"
    elif deletefix_report_swift_source_error; then
      : # Swift 소스 컴파일 — 위에 안내함. 서명 체크리스트는 생략.
      echo "▌ 로그: \$DELETEFIX_LOG"
    elif deletefix_report_comma_path_define_flag; then
      : # 경로 공백·쉼표 — 미러 스크립트 재생성 안내
      echo "▌ 로그: \$DELETEFIX_LOG"
    elif deletefix_report_project_install_fallback; then
      : # 프로젝트 tool/install_iphone.sh profile 우회
      echo "▌ 로그: \$DELETEFIX_LOG"
    elif deletefix_report_receive_sharing_extension; then
      : # receive_sharing_intent · Share Extension
      echo "▌ 로그: \$DELETEFIX_LOG"
    else
      echo "▌ Delete Fix · 자동 수리할 수 있는 패턴을 찾지 못했어요."
      echo "▌ 로그: \$DELETEFIX_LOG"
    fi
    if [[ \$DELETEFIX_STATUS -ne 0 ]] && [[ \$DELETEFIX_SWIFT_SOURCE_ERR -ne 0 ]]; then
      deletefix_report_entitlement_provisioning || true
      deletefix_report_receive_sharing_extension || true
      deletefix_report_install_device_not_found || true
    fi
  fi
fi

if [[ -n \$DELETEFIX_CANCEL_FILE && -e \$DELETEFIX_CANCEL_FILE ]]; then
  DELETEFIX_WAS_CANCELLED=1
  DELETEFIX_STATUS=130
fi

$completionHook
$sentinelFooter
echo ""
echo "✓ $scriptKindKo 종료 (exit \$DELETEFIX_STATUS)"
if [[ \$DELETEFIX_WAS_CANCELLED -eq 0 && \$DELETEFIX_STATUS -eq 0 ]]; then
  read -r -p "Enter 키로 Terminal 창을 닫을 수 있어요…" _ || true
fi
exit \$DELETEFIX_STATUS
''';
  }

  static String _shellQuote(String path) =>
      "'${path.replaceAll("'", "'\\''")}'";
}
