import 'dart:io';

import 'flutter_ios_device_id_resolver.dart';
import 'flutter_ios_native_assets_fix.dart';
import 'ios_appex_duplicate_bundle_fix.dart';
import 'ios_device_rebuild_history.dart';
import 'ios_installed_build_probe.dart';
import 'ios_install_version_floor.dart';
import 'ios_install_framework_codesign_fix.dart';
import 'ios_install_route_memory.dart';
import 'ios_install_stall_guard.dart';
import 'ios_coredevice_tunnel_warmup.dart';
import 'ios_entitlement_provisioning_fix.dart';
import 'ios_native_dep_tier.dart';
import 'ios_preserve_app_data.dart';
import 'ios_project_path_risk.dart';
import 'ios_terminal_build_orchestrator.dart';
import 'ios_terminal_recipe_guard.dart';
import 'native_apple_build.dart';
import 'native_ios_terminal_orchestrator.dart';
import 'recovery_prefs.dart';
import 'terminal_script_header.dart';

/// Low-level Terminal recipe text. **Call [IosTerminalRecipeService.build]**
/// from UI — it runs mirror prep + validation before copy/launch.
///
/// Copy-paste **shell commands only** for when Delete Fix’s GUI pipeline
/// keeps crashing — same general flow as in-app reinstall: `pub get` →
/// `flutter build ios --release` → install via `flutter install` and/or
/// `devicectl` (CoreDevice UUID differs from Flutter’s device id).
abstract final class IosManualTerminalRecipe {
  IosManualTerminalRecipe._();

  static String _shellSingleQuoted(String s) =>
      "'${s.replaceAll("'", "'\\''")}'";

  /// Per-project adaptive install timeout: reads recorded install-only duration
  /// from `runtime/logs/iphone_last_install.json`, falls back to total history.
  static Future<int> _adaptiveInstallTimeout(String projectRoot) async {
    final int? lastInstallSec =
        await IosDeviceRebuildHistory.lastInstallOnlySecondsFromProjectLog(
          projectRoot,
        );
    final int? lastTotalSec =
        await IosDeviceRebuildHistory.lastSuccessDurationSeconds(projectRoot);
    return IosInstallStallGuard.recommendedInstallTimeoutSeconds(
      lastInstallOnlySeconds: lastInstallSec,
      lastSuccessTotalSeconds: lastTotalSec,
      tier: IosNativeDepTier.medium,
    );
  }

  static Future<String> _flutterBin() async {
    final ProcessResult w = await Process.run('which', <String>[
      'flutter',
    ], runInShell: false);
    if (w.exitCode == 0) {
      final String p = w.stdout.toString().trim();
      if (p.isNotEmpty) return p;
    }
    const List<String> candidates = <String>[
      '/opt/homebrew/bin/flutter',
      '/usr/local/bin/flutter',
    ];
    for (final String p in candidates) {
      if (await File(p).exists()) return p;
    }
    return 'flutter';
  }

  /// Returns a block of `#` comments and **zsh/bash** commands (one per line).
  static Future<String> build({
    required String projectRoot,
    required String coreDeviceUuid,
    required String bundleIdentifier,
    String? deviceNameHint,
    String? productNameHint,
    String? siblingSuffixNote,

    /// When [IosTerminalRecipeService] already ran mirror prep, pass it here
    /// so rsync does not run twice.
    IosTerminalBuildBundle? preparedFlutterBundle,
  }) async {
    final String root = projectRoot.trim();
    final String devId = coreDeviceUuid.trim();
    final String bundle = bundleIdentifier.trim();

    if (!await File('$root/pubspec.yaml').exists()) {
      final NativeXcodeLayout? layout = discoverNativeXcodeLayout(root);
      if (layout != null) {
        return _buildNativeXcode(
          projectRoot: root,
          coreDeviceUuid: devId,
          bundleIdentifier: bundle,
          layout: layout,
          productNameHint: productNameHint,
        );
      }
    }

    if (IosProjectPathRisk.needsSpaceSafeMirror(root)) {
      return _buildFlutterWithSpaceSafeOrchestrator(
        projectRoot: root,
        coreDeviceUuid: devId,
        bundleIdentifier: bundle,
        deviceNameHint: deviceNameHint,
        siblingSuffixNote: siblingSuffixNote,
        prepared: preparedFlutterBundle,
      );
    }

    final String flutter = await _flutterBin();
    final String fq = _shellSingleQuoted(flutter);
    final String qRoot = _shellSingleQuoted(root);
    final String qDev = _shellSingleQuoted(devId);
    final String qBundle = _shellSingleQuoted(bundle);
    final String qRunnerApp = _shellSingleQuoted(
      '$root/build/ios/iphoneos/Runner.app',
    );

    String? flutterDeviceId;
    try {
      flutterDeviceId =
          await FlutterIosDeviceIdResolver.resolveFlutterInstallDeviceId(
            flutterExecutable: flutter,
            coreDeviceId: devId,
            deviceNameHint: deviceNameHint,
            log: null,
          );
    } catch (_) {
      /* ignore */
    }

    final StringBuffer b = StringBuffer();
    // Enable `#` comments in zsh before printing any of them. Silences
    // dozens of `zsh: command not found: #` lines when the user pastes
    // the whole block into a zsh prompt (default on macOS). No-op in bash.
    b.writeln(TerminalScriptHeader.zshCommentsEnableLine);
    for (final String line in TerminalScriptHeader.commentLines(
      scriptKind: 'iPhone release build and install manual',
      extraLine:
          'Paste from cd line below. Or use job action Open in Terminal.',
    )) {
      b.writeln(line);
    }
    b.writeln('#');
    b.writeln('# Do not paste Delete Fix header lines into zsh as commands.');
    b.writeln('# Copy from the cd line through devicectl launch only.');
    b.writeln('#');
    b.writeln('# CoreDevice UUID devicectl: $devId');
    b.writeln('# Bundle ID install-run: $bundle');
    if (siblingSuffixNote != null && siblingSuffixNote.isNotEmpty) {
      b.writeln('# 별도 앱: $siblingSuffixNote');
      b.writeln(
        '# 빌드 전 ios/Runner.xcodeproj 번들 ID를 위 ID로 맞추거나, '
        'Delete Fix 「별도 앱」 설치로 패치하세요.',
      );
    }
    if (flutterDeviceId != null && flutterDeviceId.isNotEmpty) {
      b.writeln('# Flutter install device id: $flutterDeviceId');
    }
    b.writeln('');
    b.writeln('cd $qRoot');
    b.writeln(IosTerminalRecipeGuard.bashPathGuardAfterCd());
    b.writeln('');
    b.writeln(_stripStaleProvisioningProfilesBlock());
    b.writeln('');
    b.writeln(IosEntitlementProvisioningFix.bashPreflightWarnBlock());
    b.writeln('');
    b.writeln(
      _alignAndVerifyBlock(
        targetBundle: bundle,
        qRoot: qRoot,
        qBundle: qBundle,
      ),
    );
    b.writeln(IosAppexDuplicateBundleFix.bashDedupeBlock());
    b.writeln('');
    b.writeln(FlutterIosNativeAssetsFix.bashEnsureBlock(flutterQuoted: fq));
    b.writeln(IosInstallFrameworkCodesignFix.bashBlock());
    b.writeln(
      'if [ "\${DELETEFIX_DID_NATIVE_ASSETS_DEEP_CLEAN:-0}" != "1" ]; then',
    );
    b.writeln('  $fq pub get');
    b.writeln('fi');
    b.writeln('$fq build ios --release');
    b.writeln('');
    b.writeln(
      _postBuildVerifyBlock(
        qRunnerApp: qRunnerApp,
        targetBundle: bundle,
        qDev: qDev,
      ),
    );
    b.writeln('');
    b.writeln('# --- install A: flutter install (best-effort) ---');
    b.writeln(
      _flutterInstallBlock(flutterQuoted: fq, flutterDeviceId: flutterDeviceId),
    );
    b.writeln('');
    b.writeln(
      '# --- install B: xcrun devicectl (parse installed bundleID) ---',
    );
    b.writeln(
      _installAndParseBlock(
        qDev: qDev,
        qRunnerApp: qRunnerApp,
        qRoot: qRoot,
        deviceNameHint: deviceNameHint,
        preserveAppData:
            await RecoveryPrefs.getPreserveAppDataAcrossReinstall(),
        flutterQuoted: fq,
        installTimeoutSeconds: await _adaptiveInstallTimeout(root),
      ),
    );
    b.writeln('');
    b.writeln('# --- launch (always launch what was actually installed) ---');
    b.writeln(_launchInstalledBlock(qDev: qDev, targetBundle: bundle));
    return b.toString();
  }

  /// Comma/space paths break `flutter build ios` (`Improperly formatted define
  /// flag`). Mirrors [ExternalTerminalRunner]: rsync mirror + xcconfig lock in
  /// Dart, then Terminal runs build/install from the safe root.
  static Future<String> _buildFlutterWithSpaceSafeOrchestrator({
    required String projectRoot,
    required String coreDeviceUuid,
    required String bundleIdentifier,
    String? deviceNameHint,
    String? siblingSuffixNote,
    IosTerminalBuildBundle? prepared,
  }) async {
    final String root = projectRoot.trim();
    final String devId = coreDeviceUuid.trim();
    final String bundle = bundleIdentifier.trim();

    final IosTerminalBuildBundle orch =
        prepared ??
        await IosTerminalBuildOrchestrator.prepare(
          projectRoot: root,
          coreDeviceUuid: devId,
          bundleIdentifier: bundle,
          deviceNameHint: deviceNameHint,
          lightweightDartPrep: false,
        );

    final String buildRoot = orch.buildRoot;
    final String flutter = await _flutterBin();
    final String fq = _shellSingleQuoted(flutter);
    final String qRoot = _shellSingleQuoted(buildRoot);
    final String qDev = _shellSingleQuoted(devId);
    final String qBundle = _shellSingleQuoted(bundle);
    final String qRunnerApp = _shellSingleQuoted(
      '$buildRoot/build/ios/iphoneos/Runner.app',
    );

    String? flutterDeviceId;
    try {
      flutterDeviceId =
          await FlutterIosDeviceIdResolver.resolveFlutterInstallDeviceId(
            flutterExecutable: flutter,
            coreDeviceId: devId,
            deviceNameHint: deviceNameHint,
            log: null,
          );
    } catch (_) {
      /* ignore */
    }

    final StringBuffer b = StringBuffer();
    b.writeln(TerminalScriptHeader.zshCommentsEnableLine);
    for (final String line in TerminalScriptHeader.commentLines(
      scriptKind: 'iPhone release build and install manual',
      extraLine: '경로에 공백·쉼표 — Delete Fix가 미러 복사 후 이 스크립트를 생성했습니다.',
    )) {
      b.writeln(line);
    }
    b.writeln('#');
    b.writeln('# Do not paste Delete Fix header lines into zsh as commands.');
    b.writeln('# Copy from the cd line through devicectl launch only.');
    b.writeln('#');
    b.writeln('# CoreDevice UUID devicectl: $devId');
    b.writeln('# Bundle ID install-run: $bundle');
    if (orch.usedMirror) {
      b.writeln('# 원본 프로젝트: ${orch.canonicalRoot}');
      b.writeln('# 빌드 루트(미러, 쉼표 없음): $buildRoot');
    }
    if (siblingSuffixNote != null && siblingSuffixNote.isNotEmpty) {
      b.writeln('# 별도 앱: $siblingSuffixNote');
    }
    if (flutterDeviceId != null && flutterDeviceId.isNotEmpty) {
      b.writeln('# Flutter install device id: $flutterDeviceId');
    }
    b.writeln('');
    b.writeln('cd $qRoot');
    b.writeln(IosTerminalRecipeGuard.bashPathGuardAfterCd());
    b.writeln('');
    b.writeln(_stripStaleProvisioningProfilesBlock());
    b.writeln('');
    b.writeln(IosEntitlementProvisioningFix.bashPreflightWarnBlock());
    b.writeln('');
    b.writeln(
      _alignAndVerifyBlock(
        targetBundle: bundle,
        qRoot: qRoot,
        qBundle: qBundle,
      ),
    );
    b.writeln(IosAppexDuplicateBundleFix.bashDedupeBlock());
    b.writeln('');
    b.writeln(_orchestratorBashAfterCd(orch.bashBody));
    b.writeln('');
    b.writeln(IosInstallFrameworkCodesignFix.bashBlock());
    b.writeln('');
    b.writeln(
      _postBuildVerifyBlock(
        qRunnerApp: qRunnerApp,
        targetBundle: bundle,
        qDev: qDev,
      ),
    );
    b.writeln('');
    b.writeln('# --- install A: flutter install (best-effort) ---');
    b.writeln(
      _flutterInstallBlock(flutterQuoted: fq, flutterDeviceId: flutterDeviceId),
    );
    b.writeln('');
    b.writeln(
      '# --- install B: xcrun devicectl (parse installed bundleID) ---',
    );
    b.writeln(
      _installAndParseBlock(
        qDev: qDev,
        qRunnerApp: qRunnerApp,
        qRoot: qRoot,
        deviceNameHint: deviceNameHint,
        preserveAppData:
            await RecoveryPrefs.getPreserveAppDataAcrossReinstall(),
        flutterQuoted: fq,
        installTimeoutSeconds: await _adaptiveInstallTimeout(root),
      ),
    );
    b.writeln('');
    b.writeln('# --- launch (always launch what was actually installed) ---');
    b.writeln(_launchInstalledBlock(qDev: qDev, targetBundle: bundle));
    return b.toString();
  }

  /// Drops leading `cd` / banner lines from [IosTerminalBuildOrchestrator] body
  /// because the manual recipe already `cd`s into [buildRoot].
  static String _orchestratorBashAfterCd(String bashBody) {
    final List<String> lines = bashBody.split('\n');
    final List<String> out = <String>[];
    bool pastCd = false;
    for (final String line in lines) {
      final String t = line.trim();
      if (!pastCd) {
        if (t.startsWith('cd ')) {
          pastCd = true;
          continue;
        }
        if (t.startsWith('echo "▌ Delete Fix 자동') ||
            t.startsWith('echo "▌ 원본:') ||
            t.startsWith('echo "▌ 빌드 루트')) {
          continue;
        }
        if (t.isEmpty) continue;
      }
      if (t.startsWith('echo "▌ --- 실행')) break;
      if (t.startsWith('xcrun devicectl device process launch')) break;
      if (t.startsWith('xcrun devicectl device install app')) break;
      if (t.startsWith('echo "▌ --- 설치')) break;
      out.add(line);
    }
    return out.join('\n').trim();
  }

  /// Removes Xcode references to deleted manual `.mobileprovision` files.
  static String _stripStaleProvisioningProfilesBlock() => '''
# === Delete Fix · stale manual provisioning profile (self-heal) ===
DF_PBXPROJ_STRIP="ios/Runner.xcodeproj/project.pbxproj"
if [ -f "\$DF_PBXPROJ_STRIP" ] && /usr/bin/grep -qE 'PROVISIONING_PROFILE = .*\\.mobileprovision' "\$DF_PBXPROJ_STRIP" 2>/dev/null; then
  echo "▌ Delete Fix self-heal: missing .mobileprovision 경로를 pbxproj에서 제거 → Automatic signing"
  /usr/bin/sed -i '' \\
    -e '/PROVISIONING_PROFILE = .*\\/Provisioning Profiles\\/.*\\.mobileprovision/d' \\
    -e '/PROVISIONING_PROFILE = .*\\.mobileprovision/d' \\
    "\$DF_PBXPROJ_STRIP"
  /usr/bin/sed -i '' 's/CODE_SIGN_STYLE = Manual;/CODE_SIGN_STYLE = Automatic;/g' "\$DF_PBXPROJ_STRIP"
  /usr/bin/sed -i '' 's/PROVISIONING_PROFILE_SPECIFIER = [^;]*;/PROVISIONING_PROFILE_SPECIFIER = "";/g' "\$DF_PBXPROJ_STRIP"
fi
# === end stale provisioning ===''';

  /// Reads current PRODUCT_BUNDLE_IDENTIFIER from Runner.xcodeproj; if it
  /// differs from [targetBundle], patches the pbxproj in-place (with backup)
  /// and registers an EXIT trap to restore the original. Idempotent — running
  /// twice is safe.
  static String _alignAndVerifyBlock({
    required String targetBundle,
    required String qRoot,
    required String qBundle,
  }) {
    final String qTarget = _shellSingleQuoted(targetBundle);
    return '''
# === Delete Fix · pbxproj bundle-ID alignment (self-correcting) ===
# Why: prevents "installed base bundle, launched sibling" mismatch.
DF_TARGET_BUNDLE=$qTarget
DF_PBXPROJ="ios/Runner.xcodeproj/project.pbxproj"
DF_PBXPROJ_BAK=""

if [ ! -f "\$DF_PBXPROJ" ]; then
  echo "FAIL: project.pbxproj not found at \$DF_PBXPROJ"
  exit 1
fi

# Lists EVERY distinct non-excluded PRODUCT_BUNDLE_IDENTIFIER literal in the
# pbxproj — not just the first. A Runner target has Debug/Release/Profile
# configs; if any one of them drifts (e.g. Release still says base bundle),
# the build picks it up. Self-healing requires sweeping all three.
_df_is_extension_bundle() {
  local _last="\${1##*.}"
  local _lower
  _lower="\$(printf '%s' "\$_last" | /usr/bin/tr '[:upper:]' '[:lower:]')"
  case "\$_lower" in
    extension|service|monitor|widget|watch|tests|test|appex|report|notification|share|dnsproxy|contentblocker|deviceactivity|runnertests|uitests)
      return 0 ;;
  esac
  case "\$_lower" in
    *extension|*service|*monitor|*widget|*report|*blocker|*contentblocker|*notification|*share|*deviceactivity|*appex|*tests)
      return 0 ;;
  esac
  return 1
}

_df_read_all_main_bundle_ids() {
  /usr/bin/awk '
    /PRODUCT_BUNDLE_IDENTIFIER[[:space:]]*=/ {
      val = \$0
      sub(/.*PRODUCT_BUNDLE_IDENTIFIER[[:space:]]*=[[:space:]]*/, "", val)
      sub(/[[:space:]]*;.*\$/, "", val)
      gsub(/"/, "", val)
      if (val ~ /\\\$\\{/) next
      if (val == "") next
      n = split(val, parts, ".")
      lastPart = parts[n]
      lastLower = tolower(lastPart)
      if (lastLower ~ /(extension|service|widget|monitor|report|contentblocker|blocker|notification|share|deviceactivity|appex|tests)\$/) next
      print val
    }
  ' "\$1" | /usr/bin/sort -u
}

_df_pick_main_bundle_from_list() {
  local _best="" _best_score=-1 _id _other _score
  while IFS= read -r _id; do
    [ -z "\$_id" ] && continue
    if _df_is_extension_bundle "\$_id"; then continue; fi
    _score=0
    while IFS= read -r _other; do
      [ -z "\$_other" ] && continue
      [ "\$_other" = "\$_id" ] && continue
      case "\$_other" in "\$_id."*) _score=\$((_score + 1));; esac
    done <<DF_EOF_INNER
\$DF_ALL_BUNDLES
DF_EOF_INNER
    if [ "\$_score" -gt "\$_best_score" ] || { [ "\$_score" -eq "\$_best_score" ] && [ -n "\$_best" ] && [ "\${#_id}" -lt "\${#_best}" ]; }; then
      _best="\$_id"
      _best_score="\$_score"
    elif [ "\$_score" -eq "\$_best_score" ] && [ -z "\$_best" ]; then
      _best="\$_id"
      _best_score="\$_score"
    fi
  done <<DF_EOF_OUTER
\$DF_ALL_BUNDLES
DF_EOF_OUTER
  printf '%s' "\$_best"
}

DF_ALL_BUNDLES="\$(_df_read_all_main_bundle_ids "\$DF_PBXPROJ" || true)"
DF_MAIN_BUNDLE="\$(_df_pick_main_bundle_from_list)"
DF_CURRENT_BUNDLE="\${DF_MAIN_BUNDLE:-\$(printf '%s\\n' "\$DF_ALL_BUNDLES" | /usr/bin/head -n1)}"
DF_BUNDLES_FLAT="\$(printf '%s' "\$DF_ALL_BUNDLES" | /usr/bin/tr '\\n' ' ')"
echo ">> pbxproj bundle id : \${DF_CURRENT_BUNDLE:-?}"
echo ">> pbxproj all main  : \${DF_BUNDLES_FLAT:-?}"
case "\$DF_TARGET_BUNDLE" in
  *.widget)
    DF_WIDGET_PARENT="\${DF_TARGET_BUNDLE%.widget}"
    if [ -n "\$DF_MAIN_BUNDLE" ]; then
      echo "▌ Delete Fix self-heal: .widget target → 메인 앱 \$DF_MAIN_BUNDLE"
      DF_TARGET_BUNDLE="\$DF_MAIN_BUNDLE"
    elif [ -n "\$DF_WIDGET_PARENT" ]; then
      echo "▌ Delete Fix self-heal: .widget target → \$DF_WIDGET_PARENT"
      DF_TARGET_BUNDLE="\$DF_WIDGET_PARENT"
    fi
    ;;
esac
if [ -n "\$DF_MAIN_BUNDLE" ] && [ "\$DF_TARGET_BUNDLE" != "\$DF_MAIN_BUNDLE" ]; then
  case "\$DF_TARGET_BUNDLE" in
    "\$DF_MAIN_BUNDLE."*)
      echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      echo "▌ Delete Fix self-heal: 확장(appex)·위젯 번들이 target으로 잡혔어요."
      echo "▌ target을 메인 앱 번들로 자동 교정: \$DF_TARGET_BUNDLE -> \$DF_MAIN_BUNDLE"
      echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      DF_TARGET_BUNDLE="\$DF_MAIN_BUNDLE"
      ;;
  esac
fi
if [ -n "\$DF_MAIN_BUNDLE" ] && _df_is_extension_bundle "\$DF_TARGET_BUNDLE"; then
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "▌ Delete Fix self-heal: 위젯/확장 번들 ID가 target으로 잡혔어요."
  echo "▌ target을 메인 앱 번들로 자동 교정: \$DF_TARGET_BUNDLE -> \$DF_MAIN_BUNDLE"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  DF_TARGET_BUNDLE="\$DF_MAIN_BUNDLE"
fi
echo ">> target  bundle id : \$DF_TARGET_BUNDLE"

_df_restore_pbxproj() {
  if [ -n "\${DF_PBXPROJ_BAK:-}" ] && [ -f "\${DF_PBXPROJ_BAK:-/nonexistent}" ]; then
    cp "\$DF_PBXPROJ_BAK" "\$DF_PBXPROJ" 2>/dev/null || true
    rm -f "\$DF_PBXPROJ_BAK"
    echo ">> pbxproj restored from backup (git state clean)"
  fi
}
trap _df_restore_pbxproj EXIT

DF_NEEDS_PATCH=0
while IFS= read -r _df_val; do
  [ -z "\$_df_val" ] && continue
  case "\$_df_val" in "\${DF_TARGET_BUNDLE}."*) continue;; esac
  if _df_is_extension_bundle "\$_df_val"; then continue; fi
  if [ "\$_df_val" != "\$DF_TARGET_BUNDLE" ]; then
    DF_NEEDS_PATCH=1
    break
  fi
done <<EOF
\$DF_ALL_BUNDLES
EOF

if [ "\$DF_NEEDS_PATCH" -eq 1 ]; then
  echo ">> aligning pbxproj: sweeping all main configs -> \$DF_TARGET_BUNDLE"
  DF_PBXPROJ_BAK="\$DF_PBXPROJ.deletefixbak.\$\$"
  cp "\$DF_PBXPROJ" "\$DF_PBXPROJ_BAK"
  while IFS= read -r _df_val; do
    [ -z "\$_df_val" ] && continue
    [ "\$_df_val" = "\$DF_TARGET_BUNDLE" ] && continue
    # Safety net: skip any bundle ID that is already a child of the target
    # (i.e. an App Extension). awk exclusion above handles naming-convention
    # cases; this catches anything that slipped through.
    case "\$_df_val" in "\${DF_TARGET_BUNDLE}."*) echo ">>   skip (extension): \$_df_val"; continue;; esac
    echo ">>   patching: \$_df_val -> \$DF_TARGET_BUNDLE"
    /usr/bin/sed -i '' \\
      -e "s|PRODUCT_BUNDLE_IDENTIFIER = \$_df_val;|PRODUCT_BUNDLE_IDENTIFIER = \$DF_TARGET_BUNDLE;|g" \\
      -e "s|PRODUCT_BUNDLE_IDENTIFIER = \\"\$_df_val\\";|PRODUCT_BUNDLE_IDENTIFIER = \$DF_TARGET_BUNDLE;|g" \\
      "\$DF_PBXPROJ"
  done <<EOF
\$DF_ALL_BUNDLES
EOF
  DF_RECHECK_ALL="\$(_df_read_all_main_bundle_ids "\$DF_PBXPROJ" || true)"
  DF_BAD=""
  while IFS= read -r _df_val; do
    [ -z "\$_df_val" ] && continue
    case "\$_df_val" in "\${DF_TARGET_BUNDLE}."*) continue;; esac
    if _df_is_extension_bundle "\$_df_val"; then continue; fi
    if [ "\$_df_val" != "\$DF_TARGET_BUNDLE" ]; then
      DF_BAD="\$DF_BAD \$_df_val"
    fi
  done <<EOF
\$DF_RECHECK_ALL
EOF
  if [ -n "\$DF_BAD" ]; then
    echo "FAIL: pbxproj alignment didn't stick — unaligned bundles:\$DF_BAD"
    echo "HINT: check for build configuration with non-literal bundle id (\\\$(...))"
    exit 1
  fi
  echo "OK: pbxproj fully aligned to \$DF_TARGET_BUNDLE (all main configs)"
else
  echo "OK: pbxproj already matches target across all main configs — no patch needed"
fi
# === end alignment ===''';
  }

  /// pbxproj bundle-ID alignment for external Terminal orchestrator (same block
  /// as clipboard recipes, without duplicate mirror/cd preamble).
  static String alignAndVerifyBlock({required String targetBundle}) =>
      _alignAndVerifyBlock(targetBundle: targetBundle, qRoot: '', qBundle: '');

  /// Verifies that the built .app's CFBundleIdentifier matches the launch
  /// target. If not, abort install/launch — otherwise we would silently
  /// install one bundle and launch a stale sibling.
  static String _postBuildVerifyBlock({
    required String qRunnerApp,
    required String targetBundle,
    required String qDev,
  }) {
    final String qTarget = _shellSingleQuoted(targetBundle);
    return '''
# === Delete Fix · post-build bundle-ID verification ===
DF_APP=$qRunnerApp
DF_DEVICE_ID=$qDev
# Unquoted default: double-quoted \${DF_TARGET_BUNDLE:-…} kept literal quotes in the value.
DF_TARGET_BUNDLE=\${DF_TARGET_BUNDLE:-$qTarget}
case "\$DF_TARGET_BUNDLE" in
  \'*\')
    echo "▌ Delete Fix self-heal: target 번들 ID 쉘 따옴표 아티팩트 제거"
    DF_TARGET_BUNDLE=\${DF_TARGET_BUNDLE#\'}
    DF_TARGET_BUNDLE=\${DF_TARGET_BUNDLE%\'}
    ;;
esac
if [ ! -d "\$DF_APP" ]; then
  echo "FAIL: built .app not found at \$DF_APP"
  exit 1
fi
DF_BUILT_BUNDLE="\$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "\$DF_APP/Info.plist" 2>/dev/null || true)"
DF_BUILT_VERSION="\$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "\$DF_APP/Info.plist" 2>/dev/null || true)"
DF_BUILT_SHORT_VERSION="\$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "\$DF_APP/Info.plist" 2>/dev/null || true)"
echo ">> built bundle id : \${DF_BUILT_BUNDLE:-?}"
echo ">> built app version: \${DF_BUILT_SHORT_VERSION:-?}+\${DF_BUILT_VERSION:-?}"
echo ">> target bundle id: \$DF_TARGET_BUNDLE"
if [ -z "\$DF_BUILT_BUNDLE" ]; then
  echo "FAIL: could not read CFBundleIdentifier from built .app"
  exit 1
fi
if _df_is_extension_bundle "\$DF_BUILT_BUNDLE"; then
  echo "FAIL: built .app has extension bundle id (\$DF_BUILT_BUNDLE) — Runner must use the main app id."
  echo "HINT: Delete Fix 앱에서 「Terminal에서 빌드」를 다시 눌러 스크립트를 갱신하세요."
  exit 1
fi
if [ "\$DF_BUILT_BUNDLE" != "\$DF_TARGET_BUNDLE" ]; then
  _df_cmp_target="\$DF_TARGET_BUNDLE"
  case "\$_df_cmp_target" in
    \'*\') _df_cmp_target=\${_df_cmp_target#\'}; _df_cmp_target=\${_df_cmp_target%\'} ;;
  esac
  if [ "\$DF_BUILT_BUNDLE" = "\$_df_cmp_target" ]; then
    echo "▌ Delete Fix self-heal: built 번들 ID 일치 (target 따옴표 아티팩트만 제거)"
    DF_TARGET_BUNDLE="\$_df_cmp_target"
  else
    echo "FAIL: built bundle (\$DF_BUILT_BUNDLE) != target (\$DF_TARGET_BUNDLE)"
    echo "HINT: Flutter ignored the pbxproj patch. Likely causes:"
    echo "   · Xcode workspace has overriding xcconfig (Debug/Release.xcconfig)"
    echo "   · Build configuration uses \\\$(PRODUCT_BUNDLE_IDENTIFIER) from a different .xcconfig"
    echo "Aborting install/launch so the old sibling can't be launched by mistake."
    exit 1
  fi
fi
if [ -d "\$DF_APP/PlugIns" ]; then
  DF_APPEX_IDS=""
  DF_APPEX_DUP=0
  for _df_appex in "\$DF_APP/PlugIns"/*.appex; do
    [ -d "\$_df_appex" ] || continue
    _df_aid=\$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "\$_df_appex/Info.plist" 2>/dev/null || true)
    [ -n "\$_df_aid" ] || continue
    echo ">> built appex id : \$(basename "\$_df_appex") → \$_df_aid"
    case " \$DF_APPEX_IDS " in
      *" \$_df_aid "*) DF_APPEX_DUP=1 ;;
    esac
    DF_APPEX_IDS="\$DF_APPEX_IDS \$_df_aid"
    if [ "\$_df_aid" = "\$DF_TARGET_BUNDLE" ]; then
      echo "▌ Delete Fix self-heal: \$(basename "\$_df_appex") 가 메인 앱과 같은 번들 ID (\$_df_aid)"
      DF_APPEX_DUP=1
    fi
  done
  if [ "\$DF_APPEX_DUP" -eq 1 ]; then
    echo "FAIL: built .app PlugIns have duplicate or main-shared bundle identifiers"
    echo "HINT: 확장 타깃 PRODUCT_BUNDLE_IDENTIFIER 를 메인앱ID.확장폴더명 으로 맞춘 뒤 재빌드하세요."
    echo "HINT: Delete Fix 「Terminal에서 빌드」로 스크립트 재생성 시 빌드 전 자동 패치 + autofix 재시도."
    exit 1
  fi
fi
echo "OK: built bundle matches target"
${IosInstallVersionFloor.bashHelperBlock()}
_df_ios_install_version_floor "\$DF_APP" "\$DF_DEVICE_ID" "\$DF_TARGET_BUNDLE" || exit 1
# === end verify ===''';
  }

  /// `flutter install` may fail on stale ECID/CoreDevice mappings.
  /// Treat it as best-effort and continue to devicectl install path.
  static String _flutterInstallBlock({
    required String flutterQuoted,
    required String? flutterDeviceId,
  }) {
    // `flutter install` often uninstalls first, which wipes sandbox data.
    // Default to devicectl-only install path to preserve app data; allow
    // opt-in via env when users explicitly need flutter-tool install.
    const String gate = r'''
if [ "${DELETEFIX_USE_FLUTTER_INSTALL:-0}" != "1" ]; then
  echo "▌ Delete Fix self-heal: flutter install 단계는 기본 비활성화(데이터 초기화 방지)"
  echo "▌   필요 시만: export DELETEFIX_USE_FLUTTER_INSTALL=1"
else''';
    const String gateEnd = '\nfi';
    final String? dev = flutterDeviceId?.trim();
    if (dev == null || dev.isEmpty) {
      return '''$gate
# $flutterQuoted install -d "<flutter devices --machine 에서 본 실물 iPhone id>"
# 예: $flutterQuoted devices
echo "▌ flutter install id 미확인 — devicectl 설치 단계로 계속 진행합니다."
$gateEnd''';
    }
    final String qDev = _shellSingleQuoted(dev);
    return '''$gate
DF_FLUTTER_INSTALL_ID=$qDev
set +e
$flutterQuoted install -d "\$DF_FLUTTER_INSTALL_ID"
DF_FLUTTER_INSTALL_RC=\$?
set -e
if [[ \$DF_FLUTTER_INSTALL_RC -ne 0 ]]; then
  echo "▌ flutter install 실패 (exit \$DF_FLUTTER_INSTALL_RC) — devicectl 설치로 계속 진행합니다."
fi
$gateEnd''';
  }

  /// `devicectl install` and parse the bundleID out of its output so we can
  /// launch exactly what was installed (never a hardcoded sibling).
  static String _installAndParseBlock({
    required String qDev,
    required String qRunnerApp,
    required String qRoot,
    String? deviceNameHint,
    bool preserveAppData = true,
    required String flutterQuoted,
    int installTimeoutSeconds = 420,
  }) {
    final String qHint = _shellSingleQuoted((deviceNameHint ?? '').trim());
    // Preserve the *main app* data container across this install. Keyed on the
    // shell vars resolved by the earlier align/verify blocks (not a Dart
    // literal) and on `$DF_DEVICE_ID` so it tracks a fallback device too.
    final String preserveHelpers = IosPreserveAppData.helperFunctions(
      qDev: r'"$DF_DEVICE_ID"',
      qBundle: r'"${DF_TARGET_BUNDLE:-${DF_BUILT_BUNDLE:-}}"',
      enabledByDefault: preserveAppData,
    );
    return '''
DF_DEVICE_HINT=$qHint
DF_DEVICE_ID=$qDev
$preserveHelpers
DF_INSTALL_LOG="\$(mktemp -t df_install.XXXXXX)"
${IosCoredeviceTunnelWarmup.bashHelperSnippet}
${IosInstallRouteMemory.bashHelperSnippet}
export DELETEFIX_INSTALL_TIMEOUT=$installTimeoutSeconds
export DELETEFIX_INSTALL_STALL_SEC="\${DELETEFIX_INSTALL_STALL_SEC:-\${DF_IR_STALL_SWITCH_SEC:-60}}"
_df_run_install() {
  _df_run_install_with_progress
}
_df_run_install_with_progress() {
  _df_run_devicectl_install_with_stall_guard $qRunnerApp
  local _rc=\$?
  if [ "\$_rc" -eq 124 ] && [ "\${DF_INSTALL_METHOD:-}" = "ios_deploy_stall_switch" ]; then
    _df_try_ios_deploy_install $qRunnerApp
    return \$?
  fi
  return "\$_rc"
}
_df_install_log_looks_like_device_not_found() {
  /usr/bin/grep -qiE 'CoreDeviceError error 1011|CoreDeviceError error 1000|device was not found|requested device identifier|unable to locate a device matching' "\$DF_INSTALL_LOG"
}
_df_install_log_looks_like_bundle_id_conflict() {
  /usr/bin/grep -qiE 'BundleIDConflictWithOtherIdentifier|already installed, so we can.t install user app with that same identifier|App Extension with identifier' "\$DF_INSTALL_LOG"
}
_df_conflict_bundle_from_install_log() {
  /usr/bin/awk '/App Extension with identifier / { sub(/^.*App Extension with identifier /,""); print; exit }' "\$DF_INSTALL_LOG" 2>/dev/null | tr -d '\\r' || true
}
_df_uninstall_bundle_best_effort() {
  local _bid="\$1"
  [ -z "\$_bid" ] && return 0
  echo "▌ Delete Fix self-heal: 기존 설치 제거 (\$_bid)"
  xcrun devicectl device uninstall app --device "\$DF_DEVICE_ID" "\$_bid" 2>/dev/null || true
}
${IosInstalledBuildProbe.bashHelperBlock()}
_df_preserve_backup_maybe
echo "▌ devicectl device install app → \$DF_DEVICE_ID"
echo "▌ Delete Fix · 같은 번들 ID 덮어쓰기면 데이터 유지 · 삭제 후 설치면 초기화"
${IosInstallFrameworkCodesignFix.bashResignBeforeInstallLine()}
_df_install_route_execute $qRunnerApp
DF_INSTALL_EXIT=\$?
if [ "\$DF_INSTALL_EXIT" -ne 0 ]; then
  if _df_install_log_looks_like_device_not_found; then
    DF_FALLBACK_DEVICE="\$(_df_pick_fallback_device)"
    if [ -n "\$DF_FALLBACK_DEVICE" ] && [ "\$DF_FALLBACK_DEVICE" != "\$DF_DEVICE_ID" ]; then
      echo ""
      echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      echo "▌ Delete Fix self-heal: 저장된 device id(\$DF_DEVICE_ID) 를 찾지 못했어요."
      echo "▌ 자동으로 최신 CoreDevice 목록을 스캔해 다시 설치를 시도합니다."
      echo "▌ fallback device id: \$DF_FALLBACK_DEVICE"
      echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      DF_DEVICE_ID="\$DF_FALLBACK_DEVICE"
      : > "\$DF_INSTALL_LOG"
      ${IosInstallFrameworkCodesignFix.bashResignBeforeInstallLine()}
      _df_run_install
      DF_INSTALL_EXIT=\$?
    else
      echo ""
      echo "▌ Delete Fix self-heal: device UUID는 목록에 있지만 터널 unavailable — 워밍업 후 재시도"
      _df_warm_coredevice_tunnel || true
      : > "\$DF_INSTALL_LOG"
      ${IosInstallFrameworkCodesignFix.bashResignBeforeInstallLine()}
      _df_run_install
      DF_INSTALL_EXIT=\$?
    fi
    if [ "\$DF_INSTALL_EXIT" -ne 0 ] && _df_install_log_looks_like_device_not_found; then
      _df_try_ios_deploy_install $qRunnerApp
      DF_INSTALL_EXIT=\$?
    fi
    if [ "\$DF_INSTALL_EXIT" -ne 0 ] && _df_install_log_looks_like_device_not_found; then
      echo ""
      echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      echo "▌ 🚨 Delete Fix · iPhone 설치 실패 (CoreDeviceError 1011/1000)"
      echo "▌ 저장된 device id: \$DF_DEVICE_ID"
      _df_coredevice_print_status_ko || true
      echo "▌ ──────────────────────────────────────────────"
      echo "▌ 【1】 **USB 케이블 직결** (무선만 연결 시 터널·DDI 가 안 잡힐 수 있음)"
      echo "▌ 【2】 Xcode → Window → Devices and Simulators"
      echo "▌ 【3】 Delete Fix iPhone 탭 → 새로고침 → 「Terminal에서 빌드」"
      echo "▌ ──────────────────────────────────────────────"
      echo "▌ 빌드는 이미 성공 — 연결은 됐어도 **개발자 터널**만 고치면 설치됩니다."
      echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    fi
  fi
fi
if [ "\$DF_INSTALL_EXIT" -ne 0 ] && _df_install_log_looks_like_bundle_id_conflict; then
  echo ""
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "▌ Delete Fix self-heal: 확장 번들 ID가 이미 설치돼 충돌 — 제거 후 재설치"
  echo "▌   (제거 전 앱 데이터 백업 시도 — 스케줄·설정 유지)"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  _df_preserve_backup
  DF_CONFLICT_BUNDLE="\$(_df_conflict_bundle_from_install_log)"
  _df_uninstall_bundle_best_effort "\$DF_CONFLICT_BUNDLE"
  _df_uninstall_bundle_best_effort "\${DF_MAIN_BUNDLE:-}"
  _df_uninstall_bundle_best_effort "\${DF_TARGET_BUNDLE:-}"
  _df_uninstall_bundle_best_effort "\${DF_BUILT_BUNDLE:-}"
  sleep 2
  : > "\$DF_INSTALL_LOG"
  ${IosInstallFrameworkCodesignFix.bashResignBeforeInstallLine()}
  _df_run_install
  DF_INSTALL_EXIT=\$?
  _df_preserve_restore
fi
if [ "\$DF_INSTALL_EXIT" -ne 0 ] && _df_install_log_looks_like_invalid_signature; then
  _df_ios_signature_install_recovery $flutterQuoted
  ${IosInstallFrameworkCodesignFix.bashResignBeforeInstallLine()}
  : > "\$DF_INSTALL_LOG"
  _df_run_install
  DF_INSTALL_EXIT=\$?
fi
_df_install_ios_deploy_fallback_if_needed $qRunnerApp
DF_INSTALL_EXIT=\$?
DF_INSTALLED_BUNDLE="\$(/usr/bin/awk -F': ' '/^[[:space:]]*•[[:space:]]*bundleID:/ {print \$2; exit}' "\$DF_INSTALL_LOG" | tr -d ' \\r' || true)"
DF_INSTALL_LS_ID="\$(/usr/bin/awk -F': ' '/^[[:space:]]*•[[:space:]]*launchServicesIdentifier:/ {print \$2; exit}' "\$DF_INSTALL_LOG" | tr -d ' \\r' || true)"
echo ">> installed bundle id (per devicectl): \${DF_INSTALLED_BUNDLE:-?}"
echo ">> launch services id (per devicectl): \${DF_INSTALL_LS_ID:-?}"
rm -f "\$DF_INSTALL_LOG"
if [ "\$DF_INSTALL_EXIT" -ne 0 ]; then
  echo "FAIL: devicectl install (exit \$DF_INSTALL_EXIT) — 코드 서명(0xe8008014)이면 위 self-heal 후에도 실패했을 수 있어요."
  exit "\$DF_INSTALL_EXIT"
fi
DF_INSTALLED_BUILD=""
if [ "\${DF_FP_SKIP_INSTALL_PROBE:-0}" = "1" ] && [ -n "\${DF_BUILT_VERSION:-}" ] && [ "\${DF_BUILT_VERSION}" = "\${DF_FP_KNOWN_BUILT_VERSION:-}" ]; then
  echo "▌ Delete Fix fast-path · 설치 후 기기 버전 조회 생략 (빌드 버전 기억 일치)"
  DF_INSTALLED_BUILD="\$DF_BUILT_VERSION"
else
  DF_INSTALLED_BUILD="\$(_df_installed_build_version "\${DF_INSTALLED_BUNDLE:-\$DF_TARGET_BUNDLE}")"
fi
if [ -n "\${DF_INSTALLED_BUILD:-}" ]; then
  echo ">> installed app build (device): \$DF_INSTALLED_BUILD"
fi
if [ -n "\${DF_BUILT_VERSION:-}" ] && [ -n "\${DF_INSTALLED_BUILD:-}" ]; then
  if _df_build_stamps_match "\$DF_BUILT_VERSION" "\$DF_INSTALLED_BUILD"; then
    echo "▌ Delete Fix · 설치 버전 일치 (built=\$DF_BUILT_VERSION) — **업데이트 설치** · 데이터 유지"
  else
  echo ""
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "▌ Delete Fix self-heal: 설치 후 빌드 버전 불일치 감지"
  echo "▌ built=\$DF_BUILT_VERSION / installed(raw)=\$DF_INSTALLED_BUILD"
  echo "▌   normalized installed=\$(_df_normalize_build_stamp "\$DF_INSTALLED_BUILD")"
  _df_preserve_backup
  if [ -z "\$DF_PRESERVE_DIR" ] || [ ! -d "\$DF_PRESERVE_DIR" ]; then
    echo "▌ **데이터 백업 실패** — 강제 제거·재설치를 **건너뜁니다** (데이터 보호)"
    echo "▌ devicectl 설치는 이미 성공했을 수 있어요. 폰 홈에서 앱을 열어 확인하세요."
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  else
  echo "▌ 기존 앱이 유지된 것으로 보고, 제거 후 강제 재설치를 1회 수행합니다."
  echo "▌   (백업 완료 — 설치 후 자동 복원)"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  _df_uninstall_bundle_best_effort "\${DF_INSTALLED_BUNDLE:-\$DF_TARGET_BUNDLE}"
  sleep 2
  : > "\$DF_INSTALL_LOG"
  _df_run_install
  DF_INSTALL_EXIT=\$?
  _df_preserve_restore
  DF_INSTALLED_BUNDLE="\$(/usr/bin/awk -F': ' '/^[[:space:]]*•[[:space:]]*bundleID:/ {print \$2; exit}' "\$DF_INSTALL_LOG" | tr -d ' \\r' || true)"
  rm -f "\$DF_INSTALL_LOG"
  if [ "\$DF_INSTALL_EXIT" -ne 0 ]; then
    exit "\$DF_INSTALL_EXIT"
  fi
  DF_INSTALLED_BUILD="\$(_df_installed_build_version "\${DF_INSTALLED_BUNDLE:-\$DF_TARGET_BUNDLE}")"
  if [ -n "\${DF_BUILT_VERSION:-}" ] && [ -n "\${DF_INSTALLED_BUILD:-}" ] && ! _df_build_stamps_match "\$DF_BUILT_VERSION" "\$DF_INSTALLED_BUILD"; then
    echo "▌ Delete Fix · 재설치 후에도 버전 불일치 — installed=\$DF_INSTALLED_BUILD expected=\$DF_BUILT_VERSION"
    echo "▌ (설치 자체는 성공했을 수 있음 — 폰에서 앱 버전 확인)"
  fi
  fi
  fi
fi
# Record install route for next run (method + duration)
_df_record_install_route_json
DF_PRESERVE_DEV="\$DF_DEVICE_ID"
_df_preserve_restore''';
  }

  /// Post-build install + launch for [IosTerminalBuildOrchestrator] external
  /// Terminal scripts — same self-heal as copy-paste recipe (resign, retry,
  /// `0xe8008014` rebuild).
  static String orchestratorPostBuildInstallLaunch({
    required String flutterQuoted,
    required String qRunnerApp,
    required String qDev,
    required String qRoot,
    required String targetBundle,
    String? flutterDeviceId,
    String? deviceNameHint,
    bool preserveAppData = true,
    int installTimeoutSeconds = 420,
  }) {
    return '''
${_extensionBundleHelperBash()}
${_postBuildVerifyBlock(qRunnerApp: qRunnerApp, targetBundle: targetBundle, qDev: qDev)}
echo ""
echo "▌ --- 설치 A: flutter install ---"
${_flutterInstallBlock(flutterQuoted: flutterQuoted, flutterDeviceId: flutterDeviceId)}
echo ""
echo "▌ --- 설치 B: devicectl ---"
${_installAndParseBlock(qDev: qDev, qRunnerApp: qRunnerApp, qRoot: qRoot, deviceNameHint: deviceNameHint, preserveAppData: preserveAppData, flutterQuoted: flutterQuoted, installTimeoutSeconds: installTimeoutSeconds)}
echo ""
echo "▌ --- 실행 (잠금 시 자동 재시도) ---"
${_launchInstalledBlock(qDev: qDev, targetBundle: targetBundle)}
''';
  }

  static String _extensionBundleHelperBash() => '''
# === Delete Fix · bundle-id verify helpers (external Terminal) ===
_df_is_extension_bundle() {
  local _last="\${1##*.}"
  local _lower
  _lower="\$(printf '%s' "\$_last" | /usr/bin/tr '[:upper:]' '[:lower:]')"
  case "\$_lower" in
    extension|service|monitor|widget|watch|tests|test|appex|report|notification|share|dnsproxy|contentblocker|deviceactivity|runnertests|uitests)
      return 0 ;;
  esac
  case "\$_lower" in
    *extension|*service|*monitor|*widget|*report|*blocker|*contentblocker|*notification|*share|*deviceactivity|*appex|*tests)
      return 0 ;;
  esac
  return 1
}
# === end bundle-id verify helpers ===
''';

  /// Public alias for [native_ios_terminal_orchestrator] and tests.
  static String launchInstalledBlock({
    required String qDev,
    required String targetBundle,
    bool targetBundleFromShell = false,
  }) => _launchInstalledBlock(
    qDev: qDev,
    targetBundle: targetBundle,
    targetBundleFromShell: targetBundleFromShell,
  );

  /// Launches whatever was actually installed. Retries when the phone is
  /// locked; if install already succeeded, does not fail the whole script.
  static String _launchInstalledBlock({
    required String qDev,
    required String targetBundle,
    bool targetBundleFromShell = false,
  }) {
    final String qTarget = targetBundleFromShell
        ? '"\$DF_TARGET_BUNDLE"'
        : _shellSingleQuoted(targetBundle);
    return '''
DF_PLANNED_BUNDLE=$qTarget
DF_LAUNCH_BUNDLE="\${DF_INSTALLED_BUNDLE:-\$DF_PLANNED_BUNDLE}"
if [ "\$DF_LAUNCH_BUNDLE" != "\$DF_PLANNED_BUNDLE" ]; then
  echo "WARN: launching \$DF_LAUNCH_BUNDLE (devicectl reported it, differs from planned \$DF_PLANNED_BUNDLE)"
fi
_df_phone_locked_log() {
  /usr/bin/grep -qE 'could not be, unlocked|was not, or could not be, unlocked|BSErrorCodeDescription = Locked|FBSOpenApplicationErrorDomain error 7' "\$1"
}
_df_bundle_running_now() {
  local _bundle="\$1"
  local _tmp
  _tmp="\$(mktemp -t df_procs.XXXXXX)"
  if xcrun devicectl device info processes --device $qDev > "\$_tmp" 2>/dev/null; then
    if /usr/bin/grep -Fq "\$_bundle" "\$_tmp"; then
      rm -f "\$_tmp"
      return 0
    fi
  fi
  rm -f "\$_tmp"
  if xcrun devicectl device process list --device $qDev > "\$_tmp" 2>/dev/null; then
    if /usr/bin/grep -Fq "\$_bundle" "\$_tmp"; then
      rm -f "\$_tmp"
      return 0
    fi
  fi
  rm -f "\$_tmp"
  return 1
}
DF_LAUNCH_LOG="\$(mktemp -t df_launch.XXXXXX)"
DF_LAUNCH_OK=0
DF_LAUNCH_WAS_LOCKED=0
DF_LAUNCH_ATTEMPT=0
DF_LAUNCH_MAX=18
while [ "\$DF_LAUNCH_ATTEMPT" -lt "\$DF_LAUNCH_MAX" ]; do
  if _df_devicectl_launch_bounded $qDev "\$DF_LAUNCH_BUNDLE" "\$DF_LAUNCH_LOG"; then
    DF_LAUNCH_OK=1
    break
  fi
  if _df_phone_locked_log "\$DF_LAUNCH_LOG"; then
    DF_LAUNCH_WAS_LOCKED=1
    DF_LAUNCH_ATTEMPT=\$((DF_LAUNCH_ATTEMPT + 1))
    echo "▌ Delete Fix · iPhone이 잠겨 있어요 — 화면을 켜고 잠금을 해제하면 5초마다 자동 실행을 다시 시도합니다 (\$DF_LAUNCH_ATTEMPT/\$DF_LAUNCH_MAX)"
    sleep 5
    continue
  fi
  break
done
if [ "\$DF_LAUNCH_OK" -eq 1 ]; then
  echo "OK: app launched on device"
  sleep 2
  if _df_bundle_running_now "\$DF_LAUNCH_BUNDLE"; then
    echo "OK: app process is running on device"
  else
    echo "WARN: launch command succeeded but process is not running now"
    echo "▌ Delete Fix self-heal · 앱이 실행 직후 종료된 것으로 보여 1회 자동 재실행을 시도합니다."
    if _df_devicectl_launch_bounded $qDev "\$DF_LAUNCH_BUNDLE" "\$DF_LAUNCH_LOG"; then
      sleep 2
      if _df_bundle_running_now "\$DF_LAUNCH_BUNDLE"; then
        echo "OK: app running after one retry launch"
      else
        echo "WARN: app still exits immediately after launch retry"
        echo "▌ Delete Fix · 설치/실행 호출은 성공했지만 앱 프로세스가 즉시 종료됩니다."
        echo "▌ Delete Fix · iPhone에서 앱을 직접 열어도 바로 꺼지면 앱 내부 런타임/권한 이슈입니다."
        echo "▌ Delete Fix · Xcode Devices and Simulators > Open Console / View Device Logs에서 즉시 종료 로그를 확인하세요."
      fi
    fi
  fi
  echo ""
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "▌ Delete Fix 확인 안내"
  echo "▌ 설치 번들 ID: \${DF_LAUNCH_BUNDLE:-?}"
  if [ "\${DF_INSTALL_LS_ID:-}" = "unknown" ]; then
    echo "▌ launchServicesIdentifier 가 unknown 이어도 설치 자체는 정상일 수 있습니다."
  fi
  echo "▌ 홈 화면 / App Library에서 앱을 직접 한 번 열어 동작을 확인하세요."
  echo "▌ 자동 실행 직후 바로 꺼지면 앱 내부 런타임/권한 오류일 수 있습니다."
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  rm -f "\$DF_LAUNCH_LOG"
elif [ "\$DF_LAUNCH_WAS_LOCKED" -eq 1 ]; then
  rm -f "\$DF_LAUNCH_LOG"
  echo ""
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "▌ Delete Fix · 설치는 완료 · 자동 실행만 폰 잠금으로 실패"
  echo "▌ iPhone 잠금을 해제한 뒤 홈 화면에서 앱을 탭하거나,"
  echo "▌ Delete Fix iPhone 탭에서 같은 프로젝트 「실행」을 누르세요."
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  true
else
  rm -f "\$DF_LAUNCH_LOG"
  echo ""
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "▌ Delete Fix · **설치는 완료** · 자동 실행만 실패했어요"
  echo "▌ iPhone 홈 화면에서 앱을 탭하거나 Delete Fix iPhone 탭 → 「실행」"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  true
fi''';
  }

  static Future<String> _buildNativeXcode({
    required String projectRoot,
    required String coreDeviceUuid,
    required String bundleIdentifier,
    required NativeXcodeLayout layout,
    String? productNameHint,
  }) async {
    final StringBuffer b = StringBuffer();
    for (final String line in TerminalScriptHeader.commentLines(
      scriptKind: 'iPhone native Xcode build (manual)',
      extraLine:
          'Delete Fix: xcodebuild 실패 시 중단 · .app 자동 탐색 · devicectl 번들 파싱.',
    )) {
      b.writeln(line);
    }
    b.writeln('# CoreDevice UUID: $coreDeviceUuid');
    b.writeln('# Bundle ID (planned): $bundleIdentifier');
    b.writeln('');

    final List<String> schemes = await listXcodeSchemes(
      workingDirectory: projectRoot,
      layout: layout,
    );
    final String? scheme = pickSchemeName(
      schemes,
      productHint: productNameHint,
    );
    if (scheme == null || scheme.isEmpty) {
      b.writeln('# xcodebuild -list 에서 scheme 를 찾지 못했어요.');
      return b.toString();
    }

    final IosTerminalBuildBundle bundle =
        await NativeIosTerminalOrchestrator.prepare(
          projectRoot: projectRoot,
          coreDeviceUuid: coreDeviceUuid,
          bundleIdentifier: bundleIdentifier,
          productNameHint: productNameHint,
        );
    b.write(bundle.bashBody);
    return b.toString();
  }
}
