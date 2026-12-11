import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'apple_xcodebuild_policy.dart';
import 'mac_manual_terminal_recipe.dart';
import 'native_terminal_build_destination.dart';
import 'project_build_health.dart';
import 'models.dart';
import 'native_apple_build.dart';
import 'swift_ios_sdk_api_patches.dart';
import 'generated_terminal_script_validator.dart';
import 'terminal_autofix_wrapper.dart';
import 'terminal_script_header.dart';
import 'xcode_info_plist_collision_fix.dart';

/// Open Terminal.app or copy commands for **target project** Mac builds.
abstract final class MacBuildTerminal {
  MacBuildTerminal._();

  /// Historically copy-to-clipboard only. Now it **launches** the script in
  /// Terminal.app (same path as [launchWithSnack]) and keeps the recipe in
  /// the clipboard as a backup. Callers don't need to migrate — the old
  /// "copy" semantic is now "launch + clipboard backup".
  static Future<void> copyRecipe({
    required FlutterProject project,
    required BuildContext context,
  }) async {
    // Always copy to clipboard first as a fallback the user can paste if
    // Terminal.app refuses to launch (rare; happens with Automation
    // permission denials).
    final String text = await MacManualTerminalRecipe.build(
      project: project,
      destination: NativeTerminalBuildDestination.macHost,
    );
    await Clipboard.setData(ClipboardData(text: text));
    // Then route through the normal launch path.
    return launchWithSnack(context: context, project: project);
  }

  static Future<bool> launch({required FlutterProject project}) async {
    final String recipe = await MacManualTerminalRecipe.build(
      project: project,
      destination: NativeTerminalBuildDestination.macHost,
    );
    final String name = project.folderName.replaceAll(RegExp(r'[^\w.-]'), '_');
    final String home = Platform.environment['HOME'] ?? '/tmp';
    final String cache = '$home/Library/Caches/dev.rogan.deletefix';
    final Directory dir = Directory(cache);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final String scriptPath = '$cache/mac_build_$name.sh';
    final String body = recipe
        .split('\n')
        .where((String line) => !line.trimLeft().startsWith('#'))
        .join('\n');
    var script = _composeScript(
      projectRoot: project.rootPath,
      cacheDir: cache,
      name: name,
      body: body,
    );
    script = GeneratedTerminalScriptValidator.healBeforeTerminalWrite(script);
    await File(scriptPath).writeAsString(script);

    final List<String> integrityIssues =
        GeneratedTerminalScriptValidator.describeIssues(script);
    if (integrityIssues.isNotEmpty) {
      script = GeneratedTerminalScriptValidator.healBeforeTerminalWrite(script);
      await File(scriptPath).writeAsString(script);
    }

    final ProcessResult syntax = await Process.run(
      'bash',
      <String>['-n', scriptPath],
    );
    if (syntax.exitCode != 0) {
      final String stderr =
          (syntax.stderr is String ? syntax.stderr as String : '').trim();
      final String diagnostic = '''#!/bin/bash
# Delete Fix · generated-script self-check failed (bash -n)
set +e
echo "▶ Delete Fix · 생성된 Mac 빌드 스크립트에 bash 문법 오류가 있어요."
echo ""
echo "검증 실패 위치: $scriptPath"
echo ""
echo "── bash -n 출력 ─────────────────────────────────────────"
cat <<'DELETEFIX_SYNTAX_EOF'
$stderr
DELETEFIX_SYNTAX_EOF
echo "─────────────────────────────────────────────────────────"
echo ""
echo "Delete Fix 앱 → Mac 탭 → 「Terminal에서 빌드」로 스크립트를 다시 생성하세요."
read -r -p "Enter 키로 닫기…" _ || true
exit 1
''';
      await File(scriptPath).writeAsString(diagnostic);
    }

    await Process.run('chmod', <String>['+x', scriptPath]);
    final ProcessResult r = await Process.run(
      'osascript',
      <String>[
        '-e',
        'tell application "Terminal"\n'
            '  do script "exec bash ${_shellQuote(scriptPath)}"\n'
            '  activate\n'
            'end tell',
      ],
    );
    return r.exitCode == 0;
  }

  static Future<void> launchWithSnack({
    required BuildContext context,
    required FlutterProject project,
  }) async {
    String? preflightKo;
    String? iosOnlyMacTabNote;
    if (isNativeAppleBuildableKind(project.kind)) {
      final NativeXcodeLayout? layout = await resolveNativeXcodeLayout(
        project.rootPath,
        destination: NativeTerminalBuildDestination.macHost,
      );
      if (layout != null) {
        final AppleXcodebuildPlan plan =
            await AppleXcodebuildPolicy.planForNativeProject(
          projectRoot: project.rootPath,
          layout: layout,
          destination: NativeTerminalBuildDestination.macHost,
        );
        final bool siblingMacProj =
            await findMacOnlyNativeXcodeProject(project.rootPath) != null;
        if (plan.platform.macDestinationLikelyWrong && !siblingMacProj) {
          iosOnlyMacTabNote =
              'iOS 전용 — iPhone에 설치합니다 (Mac `.app` 실행 불가). USB 폰 연결 권장.';
        } else if (siblingMacProj && layout.projectPath != null) {
          final String macProjName = layout.projectPath!
              .split('/')
              .last
              .replaceAll('.xcodeproj', '');
          preflightKo =
              'Mac 타깃: $macProjName.xcodeproj (iOS 워크스페이스와 별도)';
        }
        if (plan.preflightSeverity != AppleXcodebuildPreflightSeverity.ok) {
          final String signingKo = plan.signing.koSummaryOneLine();
          preflightKo = preflightKo == null
              ? signingKo
              : '$preflightKo · $signingKo';
        }
      }
    }
    // Self-healing gate: when the Mac tab is firing on an iOS-only project,
    // confirm with the user BEFORE Terminal opens. Users have repeatedly
    // read the resulting iPhone install as "downloaded a Mac app to my
    // iPhone" — a confirmation dialog kills that confusion class outright.
    if (iosOnlyMacTabNote != null) {
      if (!context.mounted) return;
      final bool? proceed = await showDialog<bool>(
        context: context,
        builder: (BuildContext ctx) => AlertDialog(
          title: const Text('Mac 탭 → iPhone 설치'),
          content: const Text(
            '이 프로젝트는 VPN / Network Extension 으로 **iOS 전용** 입니다.\n\n'
            'Mac 탭을 눌렀지만 macOS .app 으로는 실행되지 않으므로, '
            '빌드한 뒤 **연결된 iPhone 에 설치** 합니다.\n\n'
            '계속 진행할까요?',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('iPhone 에 설치'),
            ),
          ],
        ),
      );
      if (!context.mounted) return;
      if (proceed != true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 3),
            content: Text('취소했어요. iOS 전용 프로젝트라 Mac 빌드는 건너뜁니다.'),
          ),
        );
        return;
      }
    }

    final int healthFixed = await ProjectBuildPreflight.applyBeforeTerminal(
      project: project,
    );
    final bool ok = await launch(project: project);
    if (!context.mounted) return;
    if (ok) {
      final String healthBit = healthFixed > 0
          ? 'Gradle/JVM 자동 수리 $healthFixed건 적용 · '
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: Duration(
            seconds: (preflightKo != null || iosOnlyMacTabNote != null) ? 8 : 4,
          ),
          backgroundColor: (preflightKo != null || iosOnlyMacTabNote != null)
              ? Colors.orange.shade800
              : null,
          content: Text(
            iosOnlyMacTabNote != null
                ? '${healthBit}Terminal 빌드 시작 · $iosOnlyMacTabNote'
                : preflightKo != null
                    ? '${healthBit}Terminal 빌드 시작 · $preflightKo\n'
                        'Terminal 창 상단 안내·Xcode Team 서명을 확인하세요.'
                    : '${healthBit}Terminal에서 「${project.folderName}」 빌드를 시작했어요.',
          ),
        ),
      );
    } else {
      await copyRecipe(project: project, context: context);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 5),
          backgroundColor: Colors.orange,
          content: Text(
            'Terminal을 열지 못해 명령을 클립보드에 복사했어요.',
          ),
        ),
      );
    }
  }

  /// Wraps [body] (the xcodebuild commands) with Delete Fix's terminal-side
  /// auto-fix runner. The wrapped script:
  ///   1. Tees all build output into a per-project log file.
  ///   2. Runs the original build commands in a subshell.
  ///   3. On non-zero exit, invokes an embedded Python autofix that reads the
  ///      log + project root, applies any known remediation (currently the
  ///      Info.plist sync-group collision), and re-runs the build once.
  ///
  /// The Python source is the constant
  /// [XcodeInfoPlistCollisionFix.pythonAutofixSource] — Delete Fix app code
  /// shipped into the generated script. To teach the terminal flow about a
  /// new failure pattern, extend that module (or sibling modules) rather than
  /// editing this template.
  static String _composeScript({
    required String projectRoot,
    required String cacheDir,
    required String name,
    required String body,
  }) {
    final String qRoot = _shellQuote(projectRoot);
    final String logPath = '$cacheDir/term_build_$name.log';
    final String qLog = _shellQuote(logPath);

    // We can't run [body] inline (it uses `set -euo pipefail`-friendly chained
    // commands), so we encapsulate it in a function and call it once, then —
    // if it fails — feed the log to the autofix and call it again. The script
    // ultimately exits with the LAST attempt's status.
    return '''${TerminalScriptHeader.bashPreamble(
      scriptKind: 'Mac release build (Terminal)',
    )}set -uo pipefail

DELETEFIX_PROJECT_ROOT=$qRoot
DELETEFIX_LOG=$qLog
DELETEFIX_AUTOFIX_INFOPLIST="\$(mktemp -t delete_fix_infoplist.XXXXXX.py)"
DELETEFIX_AUTOFIX_SWIFTAPI="\$(mktemp -t delete_fix_swiftapi.XXXXXX.py)"
trap 'rm -f "\$DELETEFIX_AUTOFIX_INFOPLIST" "\$DELETEFIX_AUTOFIX_SWIFTAPI"' EXIT
cat > "\$DELETEFIX_AUTOFIX_INFOPLIST" <<'DELETEFIX_PYEOF_INFOPLIST'
${XcodeInfoPlistCollisionFix.pythonAutofixSource}
DELETEFIX_PYEOF_INFOPLIST
cat > "\$DELETEFIX_AUTOFIX_SWIFTAPI" <<'DELETEFIX_PYEOF_SWIFTAPI'
${SwiftIosSdkApiPatches.pythonAutofixSource}
DELETEFIX_PYEOF_SWIFTAPI

# Wipe previous log so the autofix only sees this run's output.
: > "\$DELETEFIX_LOG"

deletefix_run_build() {
  set -e
$body
}

deletefix_try_autofix() {
  # Returns 0 if ANY embedded autofix applied a remediation (caller should
  # retry), non-zero if none matched. Each script self-skips on exit-code 2
  # when its specific pattern is absent — adding new patterns is just a
  # matter of dropping another `pythonAutofixSource` heredoc above.
  if ! command -v python3 >/dev/null 2>&1; then
    echo "▌ Delete Fix · 자동 수리 건너뜀 (python3 없음)"
    return 1
  fi
  local any_ok=1
  if python3 "\$DELETEFIX_AUTOFIX_INFOPLIST" "\$DELETEFIX_PROJECT_ROOT" "\$DELETEFIX_LOG"; then
    any_ok=0
  fi
  if python3 "\$DELETEFIX_AUTOFIX_SWIFTAPI" "\$DELETEFIX_PROJECT_ROOT" "\$DELETEFIX_LOG"; then
    any_ok=0
  fi
  return \$any_ok
}
${TerminalAutofixWrapper.dartCompileErrorReportSnippet}
# First attempt — tee output to both the user's Terminal and the log.
deletefix_run_build 2>&1 | _df_tee_ts_pipe "\$DELETEFIX_LOG"
DELETEFIX_STATUS=\${PIPESTATUS[0]}

if [[ \$DELETEFIX_STATUS -ne 0 ]]; then
  echo ""
  echo "▌ ─── Delete Fix · 빌드 실패 자동 진단 (exit \$DELETEFIX_STATUS) ───"
  if deletefix_try_autofix; then
    echo "▌ ↻ Delete Fix · 자동 수리 적용 — 빌드를 한 번 더 시도합니다"
    echo ""
    deletefix_run_build 2>&1 | _df_tee_ts_pipe -a "\$DELETEFIX_LOG"
    DELETEFIX_STATUS=\${PIPESTATUS[0]}
  elif deletefix_report_dart_error; then
    : # Dart 코드 에러 — 위에 안내함. 자동 수리/재시도하지 않습니다.
    echo "▌ 로그: \$DELETEFIX_LOG"
  else
    echo "▌ Delete Fix · 자동 수리할 수 있는 패턴을 찾지 못했어요."
    if /usr/bin/grep -q 'Release-iphoneos' "\$DELETEFIX_LOG" 2>/dev/null && \\
       /usr/bin/grep -q 'platform=macOS' "\$DELETEFIX_LOG" 2>/dev/null; then
      echo "▌ iOS 전용 프로젝트인데 Mac destination 으로 빌드됐어요."
      echo "▌ Delete Fix 최신 빌드 → Mac 탭 「Mac 빌드 (Terminal)」 다시 (iPhone 자동 설치)."
    fi
    echo "▌ 로그: \$DELETEFIX_LOG"
  fi
fi

echo ""
echo "✓ Mac 빌드 스크립트 종료 (exit \$DELETEFIX_STATUS)"
read -r -p "Enter 키로 Terminal 창을 닫을 수 있어요…" _
exit \$DELETEFIX_STATUS
''';
  }

  static String _shellQuote(String path) =>
      "'${path.replaceAll("'", "'\\''")}'";
}
