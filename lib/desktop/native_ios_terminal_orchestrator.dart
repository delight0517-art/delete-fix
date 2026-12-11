import 'package:flutter/foundation.dart';

import 'ios_coredevice_tunnel_warmup.dart';
import 'ios_device_rebuild_history.dart';
import 'ios_entitlement_provisioning_fix.dart';
import 'ios_install_stall_guard.dart';
import 'ios_install_route_memory.dart';
import 'ios_install_version_floor.dart';
import 'ios_manual_terminal_recipe.dart';
import 'ios_native_dep_tier.dart';
import 'ios_preserve_app_data.dart';
import 'ios_terminal_recipe_guard.dart';
import 'native_ios_device_blueprint.dart';
import 'native_apple_build.dart';
import 'native_ios_build_speed_self_heal.dart';
import 'recovery_prefs.dart';
import 'ios_derived_data_corruption_autofix.dart';
import 'ios_terminal_build_orchestrator.dart';
import 'ios_pipeline_skip_optimizer.dart';
import 'project_build_fast_path.dart';
import 'terminal_build_watchdog.dart';
import 'terminal_script_header.dart';

/// Bash body for **native** Xcode iOS build + devicectl install (no Flutter).
///
/// Mirrors [InstallerPipeline.rebuildNativeIosAndInstall] so Terminal and
/// in-app jobs stay aligned.
class NativeIosTerminalOrchestrator {
  NativeIosTerminalOrchestrator._();

  static Future<IosTerminalBuildBundle> prepare({
    required String projectRoot,
    required String coreDeviceUuid,
    required String bundleIdentifier,
    String? productNameHint,
    void Function(String line)? log,
  }) async {
    final String root = projectRoot.trim();
    final void Function(String line) out = log ?? (_) {};
    await prepareCapacitorIosProject(projectRoot: root, logLine: out);
    await IosEntitlementProvisioningFix.proactiveStripDevBlockers(
      projectRoot: root,
      log: out,
    );

    final NativeXcodeLayout? layout = discoverNativeXcodeLayout(root);
    if (layout == null) {
      out('✗ .xcodeproj / .xcworkspace 를 찾지 못했어요.');
      throw StateError('native_ios_terminal: no_xcode_layout');
    }

    String? schemeListFailure;
    final List<String> schemes = await listXcodeSchemes(
      workingDirectory: root,
      layout: layout,
      onFailure: (String message) {
        schemeListFailure = message;
        out('✗ $message');
      },
    );
    final String? scheme = pickSchemeName(
      schemes,
      productHint: productNameHint,
    );
    if (scheme == null || scheme.isEmpty) {
      if (schemeListFailure == null) {
        out('✗ xcodebuild scheme 를 고르지 못했어요.');
      }
      if (schemeListFailure != null) {
        throw StateError('native_ios_terminal: scheme_list_failed');
      }
      throw StateError('native_ios_terminal: no_scheme');
    }

    out('▌ Terminal 네이티브 iOS · scheme=$scheme');
    final NativeIosBuildSpeedPreflight speedPreflight =
        await NativeIosBuildSpeedSelfHeal.analyze(projectRoot: root);
    for (final String line in NativeIosBuildSpeedSelfHeal.statusLinesKo(
      speedPreflight,
    )) {
      out(line);
    }
    final bool preserveAppData =
        await RecoveryPrefs.getPreserveAppDataAcrossReinstall();
    final int? lastInstallSec =
        await IosDeviceRebuildHistory.lastInstallOnlySecondsFromProjectLog(
          root,
        );
    final int? lastTotalSec =
        await IosDeviceRebuildHistory.lastSuccessDurationSeconds(root);
    final int installTimeout =
        IosInstallStallGuard.recommendedInstallTimeoutSeconds(
          lastInstallOnlySeconds: lastInstallSec,
          lastSuccessTotalSeconds: lastTotalSec,
          tier: IosNativeDepTier.medium,
        );
    final String devId = coreDeviceUuid.trim();
    final String bundle = bundleIdentifier.trim();
    final String fastPathEmbed = await IosPipelineSkipOptimizer.bashEmbedBlock(
      projectRoot: root,
      bundleId: bundle,
      deviceId: devId,
      nativeOnly: true,
    );
    for (final String line in await IosPipelineSkipOptimizer.formatPlanLinesKo(
      projectRoot: root,
      bundleId: bundle,
      deviceId: devId,
      nativeOnly: true,
    )) {
      out(line);
    }
    final String bashBody = _composeBashBody(
      projectRoot: root,
      layout: layout,
      scheme: scheme,
      derivedDataPath: derivedDataPathForDeleteFix(root),
      coreDeviceUuid: devId,
      bundleIdentifier: bundle,
      speedPreflight: speedPreflight,
      preserveAppData: preserveAppData,
      installTimeoutSeconds: installTimeout,
      fastPathEmbed: fastPathEmbed,
    );

    return IosTerminalBuildBundle(
      bashBody: bashBody,
      buildRoot: root,
      canonicalRoot: root,
      usedMirror: false,
    );
  }

  @visibleForTesting
  static String composeBashBodyForTest({
    required String projectRoot,
    required NativeXcodeLayout layout,
    required String scheme,
    required String derivedDataPath,
    required String coreDeviceUuid,
    required String bundleIdentifier,
    NativeIosBuildSpeedPreflight? speedPreflight,
    bool preserveAppData = false,
    int installTimeoutSeconds = 420,
    String fastPathEmbed = '',
  }) => _composeBashBody(
    projectRoot: projectRoot,
    layout: layout,
    scheme: scheme,
    derivedDataPath: derivedDataPath,
    coreDeviceUuid: coreDeviceUuid,
    bundleIdentifier: bundleIdentifier,
    preserveAppData: preserveAppData,
    installTimeoutSeconds: installTimeoutSeconds,
    fastPathEmbed: fastPathEmbed,
    speedPreflight:
        speedPreflight ??
        const NativeIosBuildSpeedPreflight(
          nativeOnly: true,
          cachedScriptStale: false,
          hasActiveDerivedData: false,
          legacyRunDerivedDataCount: 0,
          pathNeedsMirror: false,
          preferFastDebug: false,
          derivedDataRoot: '/tmp/dd',
        ),
  );

  static String _composeBashBody({
    required String projectRoot,
    required NativeXcodeLayout layout,
    required String scheme,
    required String derivedDataPath,
    required String coreDeviceUuid,
    required String bundleIdentifier,
    required NativeIosBuildSpeedPreflight speedPreflight,
    bool preserveAppData = false,
    int installTimeoutSeconds = 420,
    String fastPathEmbed = '',
  }) {
    final String qRoot = _shellQuote(projectRoot);
    final String qScheme = _shellQuote(scheme);
    final String qDdRoot = _shellQuote(derivedDataPath);
    final String qDev = _shellQuote(coreDeviceUuid);

    final String speedEcho = NativeIosBuildSpeedSelfHeal.bashPreflightEchoBlock(
      speedPreflight,
    );

    final String xcodeBody = layout.hasWorkspace
        ? 'xcodebuild -workspace ${_shellQuote(layout.workspacePath!)} '
              '-scheme $qScheme -configuration "\$_DF_XC_CONFIG" '
              '-destination generic/platform=iOS '
              '-derivedDataPath "\$_DF_DD_RUN" '
              '-allowProvisioningUpdates -allowProvisioningDeviceRegistration '
              '\$_DF_XC_SPEED build'
        : 'xcodebuild -project ${_shellQuote(layout.projectPath!)} '
              '-scheme $qScheme -configuration "\$_DF_XC_CONFIG" '
              '-destination generic/platform=iOS '
              '-derivedDataPath "\$_DF_DD_RUN" '
              '-allowProvisioningUpdates -allowProvisioningDeviceRegistration '
              '\$_DF_XC_SPEED build';

    final String innerWatchdogRun = TerminalBuildWatchdog.invokeFunction(
      label: 'xcodebuild Release',
      livenessNeedleShellQuoted: qRoot,
      logShellExpr: '"\$_DF_MC_BUILD_LOG"',
      functionName: '_df_run_xcodebuild_release',
    );
    final String innerWatchdogRetry = TerminalBuildWatchdog.invokeFunction(
      label: 'xcodebuild (ModuleCache 재시도)',
      livenessNeedleShellQuoted: qRoot,
      logShellExpr: '"\$_DF_MC_BUILD_LOG"',
      functionName: '_df_run_xcodebuild_release',
      appendLog: true,
    );

    return '''
echo "▶ ${TerminalScriptHeader.stamp} · 네이티브 Xcode Terminal (xcodebuild + devicectl)"
DELETEFIX_CANONICAL_ROOT=$qRoot
cd $qRoot
${IosTerminalRecipeGuard.bashPathGuardAfterCd()}
$fastPathEmbed
${NativeIosDeviceBlueprint.bashBlocks()}
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:\$PATH"
$speedEcho
_DF_XC_CONFIG="\${DELETEFIX_NATIVE_CONFIGURATION:-Release}"
if [ "\$_DF_XC_CONFIG" = "Debug" ]; then
  echo "▌ xcodebuild configuration: Debug (빠른 개발 설치 · Delete Fix 설정)"
else
  echo "▌ xcodebuild configuration: Release (배포에 가까운 빌드)"
fi
if [ "\${DELETEFIX_OUTER_WATCHDOG:-0}" != "1" ]; then
${TerminalBuildWatchdog.bashHelperBlock()}
fi
_DF_DD_ROOT=$qDdRoot
mkdir -p "\$_DF_DD_ROOT"
_DF_XC_SPEED=""
if [ "\$_DF_XC_CONFIG" = "Debug" ]; then
  _DF_JOBS=\$(/usr/sbin/sysctl -n hw.ncpu 2>/dev/null || echo 4)
  [ "\$_DF_JOBS" -gt 8 ] && _DF_JOBS=8
  # ENABLE_DEBUG_DYLIB=NO — 2026-09-13 harugirok/사계기록 incident: Xcode's
  # default Debug config links the app against a "stub executor" debug dylib
  # (libPreviewsJITStubExecutor) that only runs when Xcode/lldb is attached
  # to inject real code into it. Launched without a debugger — exactly how
  # Delete Fix's devicectl install+launch and a homescreen tap both work —
  # the process self-terminates within ~4 seconds with **no crash log**
  # (looks like nothing happened, not a crash), which is indistinguishable
  # from a real install/permissions failure until someone thinks to check
  # Xcode build settings. Verified fix for that project: this flag removed
  # the stub-executor link step entirely, single real binary from then on,
  # confirmed alive 8s/28s+ vs ~4s before. Forcing it off for every "빠른
  # Debug 설치" build means no Xcode project ever hits this footgun through
  # Delete Fix again — Release builds are unaffected (this only applies to
  # Debug config, which Debug dylib support exists for in the first place).
  _DF_XC_SPEED="-parallelizeTargets COMPILER_INDEX_STORE_ENABLE=NO -jobs \$_DF_JOBS ENABLE_DEBUG_DYLIB=NO"
  echo "▌ Delete Fix fast-path · Debug xcodebuild (-parallelizeTargets · index store off · ENABLE_DEBUG_DYLIB=NO — 디버거 없이도 안 꺼지게)"
fi
_df_xc_speed_sanitize() {
  case "\$_DF_XC_SPEED" in
    *"-parallelizeTargets YES"*)
      echo "▌ Delete Fix self-heal · parallelizeTargets YES 제거 (Unknown build action YES 방지)"
      _DF_XC_SPEED="\${_DF_XC_SPEED//-parallelizeTargets YES /-parallelizeTargets }"
      _DF_XC_SPEED="\${_DF_XC_SPEED//-parallelizeTargets YES/-parallelizeTargets}"
      ;;
  esac
}
_df_xc_speed_sanitize
_DF_DD_ACTIVE="\$_DF_DD_ROOT/active"
_df_native_promote_legacy_run_to_active() {
  if [ -d "\$_DF_DD_ACTIVE/Build" ] || [ -d "\$_DF_DD_ACTIVE/ModuleCache.noindex" ]; then
    return 0
  fi
  local _best
  _best=\$(ls -td "\$_DF_DD_ROOT"/run_* 2>/dev/null | /usr/bin/head -1 || true)
  if [ -n "\$_best" ] && [ -d "\$_best" ]; then
    echo "▌ Delete Fix self-heal · 이전 run_* DerivedData → active 승격"
    echo "▌   원본: \$_best"
    rm -rf "\$_DF_DD_ACTIVE" 2>/dev/null || true
    if mv "\$_best" "\$_DF_DD_ACTIVE" 2>/dev/null; then
      echo "▌   ✓ active=\$_DF_DD_ACTIVE (다음 빌드부터 증분)"
    else
      mkdir -p "\$_DF_DD_ACTIVE"
      echo "▌   ⚠ 승격 실패 — 신규 active 로 첫 빌드"
    fi
  fi
}
_df_native_promote_legacy_run_to_active
_df_native_select_derived_data() {
  if [ -d "\$_DF_DD_ACTIVE/Build" ] || [ -d "\$_DF_DD_ACTIVE/ModuleCache.noindex" ]; then
    echo "▌ Delete Fix self-heal · DerivedData **재사용** → \$_DF_DD_ACTIVE (증분·PCM 캐시 유지)"
    echo "▌   앱 내 네이티브 빌드와 동일한 캐시 루트입니다. **두 번째 빌드부터** 훨씬 빨라집니다."
  else
    mkdir -p "\$_DF_DD_ACTIVE"
    echo "▌ DerivedData **신규** → \$_DF_DD_ACTIVE"
    echo "▌   첫 네이티브 빌드: Swift PCM + Release WMO → **5~15분** 로그가 조용할 수 있음"
  fi
  _DF_DD_RUN="\$_DF_DD_ACTIVE"
  export _DF_DD_RUN
}
_df_native_rotate_derived_data() {
  local _arch="\$_DF_DD_ROOT/archived_\$(date +%Y%m%d_%H%M%S)"
  if [ -d "\$_DF_DD_ACTIVE" ]; then
    mv "\$_DF_DD_ACTIVE" "\$_arch" 2>/dev/null || rm -rf "\$_DF_DD_ACTIVE"
    echo "▌ Delete Fix self-heal · 손상 DerivedData 보관 → \$_arch"
  fi
  mkdir -p "\$_DF_DD_ACTIVE"
  _DF_DD_RUN="\$_DF_DD_ACTIVE"
  export _DF_DD_RUN
}
_df_native_select_derived_data
echo "▌ DerivedData root: \$_DF_DD_ROOT"
echo "▌ DerivedData active: \$_DF_DD_RUN"
DF_TARGET_BUNDLE=${_shellQuote(bundleIdentifier)}
APP=""
_DF_XC_EXIT=0
if [ "\${PO_SKIP_NATIVE_BUILD:-0}" = "1" ] && [ -n "\${PO_NATIVE_INSTALL_APP:-}" ]; then
  _DF_CACHED_BUNDLE="\$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "\$PO_NATIVE_INSTALL_APP/Info.plist" 2>/dev/null || true)"
  if [ "\$_DF_CACHED_BUNDLE" != "\$DF_TARGET_BUNDLE" ]; then
    echo "▌ Delete Fix self-heal · install-only 캐시 번들 ID 불일치 (\${_DF_CACHED_BUNDLE:-읽기 실패} ≠ \$DF_TARGET_BUNDLE) → xcodebuild 전체 재실행"
    PO_SKIP_NATIVE_BUILD=0
  fi
fi
if [ "\${PO_SKIP_NATIVE_BUILD:-0}" = "1" ] && [ -n "\${PO_NATIVE_INSTALL_APP:-}" ]; then
  echo ""
  echo "▌ pipeline skip · xcodebuild 생략 — 최근 .app install-only"
  echo "▌   \$PO_NATIVE_INSTALL_APP"
  echo "▌ Delete Fix · 이번 Terminal은 **설치만** — 예상 10~90초 (직전 전체 빌드 분은 포함 안 됨)"
  APP="\$PO_NATIVE_INSTALL_APP"
else
echo "▌ xcodebuild · scheme=$scheme"
${IosDerivedDataCorruptionAutofix.bashPreFlutterBuildWaitSnippet}
${NativeIosDeviceBlueprint.bashInvokeBeforeXcodebuild()}
if [ "\${DELETEFIX_OUTER_WATCHDOG:-0}" = "1" ]; then
  echo "▌ watchdog: 상위 iPhone 스크립트가 모니터링 (중복 하트비트 없음)"
else
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "▌ Delete Fix watchdog · Release Swift(WMO) — 이 빌드 vs Mac 전체 CPU 구분"
  echo "▌ 소스가 많으면 **5~15분** 로그가 없을 수 있습니다"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
fi
export CI=1
export NSUnbufferedIO=YES

_df_run_xcodebuild_release() {
  _df_xc_speed_sanitize
  $xcodeBody
}

# === Delete Fix · ModuleCache 손상 자동 복구 ===
_DF_MC_BUILD_LOG="\$(mktemp -t df_xc_build.XXXXXX)"
if [ "\${DELETEFIX_OUTER_WATCHDOG:-0}" = "1" ]; then
  _df_run_xcodebuild_release
  _DF_XC_EXIT=\$?
else
$innerWatchdogRun
_DF_XC_EXIT=\$?
fi
if [ "\$_DF_XC_EXIT" -ne 0 ]; then
  if /usr/bin/grep -qE 'ModuleCache\\.noindex.*\\.pcm.*not found|failed to emit precompiled module|SwiftExplicitDependencyGeneratePcm|module file not found' "\$_DF_MC_BUILD_LOG" 2>/dev/null; then
    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "▌ Delete Fix · Xcode 모듈 캐시 손상 감지 — 자동 복구"
    echo "▌ ModuleCache.noindex 를 지우고 (다음 빌드에서 Xcode가 새로 생성) 재시도합니다"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    _DF_MC_PATH="\${HOME}/Library/Developer/Xcode/DerivedData/ModuleCache.noindex"
    if [ -d "\$_DF_MC_PATH" ]; then
      rm -rf "\$_DF_MC_PATH"
      echo "▌ ✓ ModuleCache.noindex 삭제 완료"
    else
      echo "▌ ModuleCache.noindex 없음 — 건너뜁니다"
    fi
    # Also clear the project-local DerivedData module cache in case it has the stale PCMs
    _DF_LOCAL_MC="\$_DF_DD_RUN/ModuleCache.noindex"
    if [ -d "\$_DF_LOCAL_MC" ]; then
      rm -rf "\$_DF_LOCAL_MC"
      echo "▌ ✓ 프로젝트 로컬 ModuleCache.noindex 삭제 완료"
    fi
    _DF_LOCAL_MC2="\$_DF_DD_RUN/Build/Intermediates.noindex"
    if [ -d "\$_DF_LOCAL_MC2" ]; then
      rm -rf "\$_DF_LOCAL_MC2"
      echo "▌ ✓ Intermediates.noindex 삭제 완료 (PCM 참조 초기화)"
    fi
    _df_native_rotate_derived_data
    echo "▌ DerivedData active: \$_DF_DD_RUN"
    echo ""
    echo "▌ ↻ xcodebuild 재시도…"
    echo ""
    if [ "\${DELETEFIX_OUTER_WATCHDOG:-0}" = "1" ]; then
      _df_run_xcodebuild_release
      _DF_XC_EXIT=\$?
    else
$innerWatchdogRetry
    _DF_XC_EXIT=\$?
    fi
  elif /usr/bin/grep -qiE 'database is locked|build\\.db.*disk i/o|disk I/O error' "\$_DF_MC_BUILD_LOG" 2>/dev/null; then
    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "▌ Delete Fix self-heal · build.db 잠금 — peer xcodebuild 대기 후 1회 재시도"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    _df_wait_peer_xcodebuild
    echo "▌ ↻ xcodebuild 재시도 (build.db)…"
    echo ""
    if [ "\${DELETEFIX_OUTER_WATCHDOG:-0}" = "1" ]; then
      _df_run_xcodebuild_release
      _DF_XC_EXIT=\$?
    else
$innerWatchdogRetry
    _DF_XC_EXIT=\$?
    fi
  fi
fi
rm -f "\$_DF_MC_BUILD_LOG"
if [ "\$_DF_XC_EXIT" -ne 0 ]; then
  echo "✗ xcodebuild 실패 (exit \$_DF_XC_EXIT)"
  exit "\$_DF_XC_EXIT"
fi
# === end ModuleCache 자동 복구 ===
echo ""
echo "▌ DerivedData 아래에서 최신 .app 검색…"
NEWEST=0
while IFS= read -r -d '' f; do
  m=\$(stat -f %m "\$f" 2>/dev/null || echo 0)
  if [ "\$m" -gt "\$NEWEST" ]; then
    NEWEST="\$m"
    APP="\$f"
  fi
done < <(find "\$_DF_DD_RUN" -name '*.app' -type d -print0 2>/dev/null)
fi
if [ -z "\$APP" ]; then
  echo "✗ \$_DF_DD_RUN 아래에서 .app 을 찾지 못했어요."
  exit 1
fi
echo "▌ 빌드 결과: \$APP"
echo ""
# A selected Xcode row may point at an embedded extension (for example
# `com.example.app.screentime`). The built .app is the installable host app;
# use its identity consistently for version checks, install bookkeeping, and
# launch when the selected target is one of its extensions.
DF_BUILT_APP_BUNDLE="\$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "\$APP/Info.plist" 2>/dev/null || true)"
if [ -n "\$DF_BUILT_APP_BUNDLE" ] && [ "\$DF_TARGET_BUNDLE" != "\$DF_BUILT_APP_BUNDLE" ]; then
  case "\$DF_TARGET_BUNDLE" in
    "\$DF_BUILT_APP_BUNDLE."*)
      echo "▌ Delete Fix · 확장 번들 선택을 호스트 앱으로 보정: \$DF_TARGET_BUNDLE → \$DF_BUILT_APP_BUNDLE"
      DF_TARGET_BUNDLE="\$DF_BUILT_APP_BUNDLE"
      ;;
  esac
fi
DF_DEVICE_ID=$qDev
${IosInstallVersionFloor.bashHelperBlock()}
_df_ios_install_version_floor "\$APP" "\$DF_DEVICE_ID" "\$DF_TARGET_BUNDLE" || exit 1
DF_INSTALL_LOG="\$(mktemp -t df_native_install.XXXXXX)"
export DELETEFIX_INSTALL_TIMEOUT=$installTimeoutSeconds
export DELETEFIX_INSTALL_STALL_SEC="\${DELETEFIX_INSTALL_STALL_SEC:-\${DF_IR_STALL_SWITCH_SEC:-60}}"
${IosCoredeviceTunnelWarmup.bashHelperSnippet}
${IosInstallRouteMemory.bashHelperSnippet}
${preserveAppData ? '''
${IosPreserveAppData.helperFunctions(qDev: qDev, qBundle: r'"$DF_TARGET_BUNDLE"', enabledByDefault: preserveAppData)}
_df_preserve_backup_maybe
''' : 'echo "▌ Delete Fix · 앱 데이터 백업 끔 — 설치만 진행 (더보기에서 켤 수 있음)"'}
_df_install_route_execute "\$APP"
DF_INSTALL_EXIT=\$?
DF_INSTALLED_BUNDLE="\$(/usr/bin/grep -E '^[[:space:]]*•[[:space:]]*bundleID:' "\$DF_INSTALL_LOG" | head -1 | /usr/bin/awk -F': ' '{print \$2}' | tr -d ' \\r')"
if [ "\$DF_INSTALL_EXIT" -eq 0 ] && [ -z "\${DF_INSTALLED_BUNDLE:-}" ]; then
  DF_INSTALLED_BUNDLE="\$DF_TARGET_BUNDLE"
fi
rm -f "\$DF_INSTALL_LOG"
if [ "\$DF_INSTALL_EXIT" -ne 0 ]; then
  echo "✗ iPhone 설치 실패 (exit \$DF_INSTALL_EXIT) — USB 직결·폰 잠금 해제 후 「Terminal에서 빌드」 재시도"
  exit "\$DF_INSTALL_EXIT"
fi
echo ">> installed bundle id (per devicectl): \${DF_INSTALLED_BUNDLE:-?}"
_df_record_install_route_json
${preserveAppData ? '_df_preserve_restore' : ''}
echo ""
echo "▌ 실행 (devicectl process launch)"
${IosManualTerminalRecipe.launchInstalledBlock(qDev: qDev, targetBundle: bundleIdentifier, targetBundleFromShell: true)}
''';
  }

  static String _shellQuote(String s) => "'${s.replaceAll("'", "'\\''")}'";
}
