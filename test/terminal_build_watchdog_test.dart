import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/project_build_fast_path.dart';
import 'package:app_delete_assistant/desktop/native_ios_terminal_orchestrator.dart';
import 'package:app_delete_assistant/desktop/native_apple_build.dart';
import 'package:app_delete_assistant/desktop/external_terminal_runner.dart';
import 'package:app_delete_assistant/desktop/terminal_autofix_wrapper.dart';
import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/terminal_build_watchdog.dart';
import 'package:app_delete_assistant/desktop/terminal_preamble_self_heal.dart';
import 'package:app_delete_assistant/desktop/terminal_script_header.dart';

void main() {
  test('bash helper block does not use /bin/wait', () {
    final String block = TerminalBuildWatchdog.bashHelperBlock();
    expect(block, isNot(contains('/bin/wait')));
    expect(block, contains(r'wait "$_pid"'));
  });

  test('sanitizeKnownShellMistakes rewrites /bin/wait', () {
    const String bad = r'  /bin/wait "$_pid"' '\n';
    expect(
      TerminalBuildWatchdog.sanitizeKnownShellMistakes(bad),
      r'  wait "$_pid"' '\n',
    );
  });

  test('sanitizeKnownShellMistakes rewrites quoted DF_TARGET_BUNDLE default', () {
    const String bad =
        r'''DF_TARGET_BUNDLE="${DF_TARGET_BUNDLE:-'com.isle.app.isle.dev.dfbeta22'}"''' '\n';
    expect(
      TerminalBuildWatchdog.sanitizeKnownShellMistakes(bad),
      r'''DF_TARGET_BUNDLE=${DF_TARGET_BUNDLE:-'com.isle.app.isle.dev.dfbeta22'}''' '\n',
    );
  });

  test('sanitize upgrades legacy post-build verify block (quote false fail)', () {
    const String legacy = r'''
# === Delete Fix · post-build bundle-ID verification ===
DF_APP='/tmp/Runner.app'
DF_TARGET_BUNDLE="${DF_TARGET_BUNDLE:-'com.rogan.prompt_launcher'}"
if [ "$DF_BUILT_BUNDLE" != "$DF_TARGET_BUNDLE" ]; then
  echo "FAIL: built bundle ($DF_BUILT_BUNDLE) != target ($DF_TARGET_BUNDLE)"
  echo "HINT: Flutter ignored the pbxproj patch. Likely causes:"
  echo "   · Xcode workspace has overriding xcconfig (Debug/Release.xcconfig)"
  echo "   · Build configuration uses \$(PRODUCT_BUNDLE_IDENTIFIER) from a different .xcconfig"
  echo "Aborting install/launch so the old sibling can't be launched by mistake."
  exit 1
fi
echo "OK: built bundle matches target"
''';
    final String fixed = TerminalBuildWatchdog.sanitizeKnownShellMistakes(legacy);
    expect(fixed, contains('target 번들 ID 쉘 따옴표 아티팩트 제거'));
    expect(fixed, contains('_df_cmp_target'));
    expect(fixed, isNot(contains(r'DF_TARGET_BUNDLE="${DF_TARGET_BUNDLE:-')));
  });

  test('sanitize fixes codesign pipefail abort before devicectl install', () {
    const String legacy = r'''
_df_codesign_identity_for_app() {
  local _app="$1"
  [ -d "$_app" ] || return 1
  /usr/bin/codesign -dvvv "$_app" 2>&1 | /usr/bin/awk -F'= ' '/^Authority=/{print $2; exit}'
}
_df_resign_embedded_frameworks() {
  local _app="$1"
  [ -d "$_app" ] || return 1
  local _id
  _id="$(_df_codesign_identity_for_app "$_app")"
  if [ -z "$_id" ]; then
    echo "▌ Delete Fix self-heal: Runner 서명 identity를 찾지 못해 Frameworks resign 생략"
    return 1
  fi
  return 0
}
_df_preserve_backup
_df_resign_embedded_frameworks "${DF_APP:-}"
_df_run_install
''';
    final String fixed = TerminalBuildWatchdog.sanitizeKnownShellMistakes(legacy);
    expect(fixed, contains(r'_out="$(/usr/bin/codesign'));
    expect(fixed, contains('devicectl device install app →'));
    expect(fixed, isNot(contains(r'codesign -dvvv "$_app" 2>&1 | /usr/bin/awk')));
  });

  test('sanitize redirects devicectl info apps stdout for build probe', () {
    const String legacy = r'''
_df_installed_build_version() {
  _tmp="$(mktemp -t df_apps.XXXXXX.json)"
  xcrun devicectl device info apps --device "$DF_DEVICE_ID" --json-output "$_tmp" 2>/dev/null
}
''';
    final String fixed = TerminalBuildWatchdog.sanitizeKnownShellMistakes(legacy);
    expect(fixed, contains('>/dev/null 2>/dev/null'));
  });

  test('sanitize fixes orphan fi before signature install recovery', () {
    const String legacy = r'''
  _df_preserve_restore
fi
  _df_ios_signature_install_recovery '/opt/homebrew/bin/flutter'
  _df_resign_embedded_frameworks "${DF_APP:-}"
  : > "$DF_INSTALL_LOG"
  _df_run_install
  DF_INSTALL_EXIT=$?
fi
DF_INSTALLED_BUNDLE="$(echo ok)"
''';
    final String fixed = TerminalBuildWatchdog.sanitizeKnownShellMistakes(legacy);
    expect(
      fixed,
      contains('_df_install_log_looks_like_invalid_signature; then'),
    );
    expect(fixed, isNot(contains('\nfi\n  _df_ios_signature_install_recovery')));
  });

  test('failureLogLooksLikeInstallSkippedAfterPreserveBackup', () {
    expect(
      failureLogLooksLikeInstallSkippedAfterPreserveBackup('''
OK: built bundle matches target
▌ --- 설치 B: devicectl ---
▌ Delete Fix · 앱 데이터 백업 시도 (com.rogan.prompt_launcher)
▌   (백업 불가: 앱 미설치이거나 개발 서명이 아님 — 신규 설치로 진행)
'''),
      isTrue,
    );
  });

  test('sanitize upgrades unbounded preserve app data copy', () {
    const String legacy = r'''
_df_preserve_backup() {
  echo "▌ Delete Fix · 앱 데이터 백업 시도 ($DF_PRESERVE_BUNDLE)"
  if xcrun devicectl device copy from --device "$DF_PRESERVE_DEV" \
       --domain-type appDataContainer --domain-identifier "$DF_PRESERVE_BUNDLE" \
       --source . --destination "$DF_PRESERVE_DIR" >/dev/null 2>&1; then
    echo ok
  else
    echo "▌   (백업 불가: 앱 미설치이거나 개발 서명이 아님 — 신규 설치로 진행)"
  fi
}
''';
    final String fixed = TerminalBuildWatchdog.sanitizeKnownShellMistakes(legacy);
    expect(fixed, contains('_df_preserve_run_bounded'));
    expect(fixed, contains('_df_preserve_run_bounded "앱 데이터 백업"'));
    expect(fixed, isNot(contains('if xcrun devicectl device copy from')));
  });

  test('failureLogLooksLikeBinWaitAfterBuildSucceeded', () {
    expect(
      failureLogLooksLikeBinWaitAfterBuildSucceeded('''
** BUILD SUCCEEDED **
/Users/x/Library/Caches/dev.rogan.deletefix/iphone_build_a.sh: line 722: /bin/wait: No such file or directory
'''),
      isTrue,
    );
    expect(
      failureLogLooksLikeBinWaitAfterBuildSucceeded('BUILD FAILED'),
      isFalse,
    );
  });

  test('bash helper block passes bash -n', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_watchdog_');
    final File script = File('${tmp.path}/watchdog_helpers.sh');
    await script.writeAsString('''#!/bin/bash
set -uo pipefail
${TerminalBuildWatchdog.bashHelperBlock()}
echo ok
''');
    final ProcessResult r = await Process.run('bash', <String>['-n', script.path]);
    expect(r.exitCode, 0, reason: r.stderr.toString());
  });

  test('sanitize fixes fast-path pub getfi / fifi glue', () {
    const String bad = r'''
else
'/opt/homebrew/bin/flutter' pub getfi
if [ -f ios/Podfile ]; then
  true
fifi
''';
    final String fixed = TerminalBuildWatchdog.sanitizeKnownShellMistakes(bad);
    expect(fixed, contains("' pub get\nfi"));
    expect(fixed, isNot(contains('pub getfi')));
    expect(fixed, contains('fi\nfi'));
    expect(fixed, isNot(contains('fifi')));
  });

  test('wrapPubGetLine keeps fi on its own line', () {
    final String block = ProjectBuildFastPath.wrapPubGetLine(
      "'/opt/homebrew/bin/flutter' pub get",
    );
    expect(block, isNot(contains('pub getfi')));
    expect(block, contains("' pub get\nfi"));
  });

  test('bash preamble uses unified preamble self-heal hub', () {
    final String preamble = TerminalScriptHeader.bashPreamble(
      scriptKind: 'test',
    );
    expect(preamble, contains('DELETEFIX_PREAMBLE_HEAL_PASS'));
    expect(preamble, contains(TerminalPreambleSelfHeal.healedMarker));
    expect(preamble, contains('preamble 패치 (단일 패스)'));
    expect(preamble, contains('_df_body_file'));
    expect(preamble, contains('chr(10)'));
    final int healEnd = preamble.indexOf('# === end preamble self-heal ===');
    final int echoStart = preamble.indexOf('▶');
    expect(healEnd, greaterThan(-1));
    expect(echoStart, greaterThan(healEnd));
    // Dirty-body heal may re-exec; stamp-only path must not.
    expect(preamble.split(r'exec bash "$0"').length, greaterThan(1));
    expect(preamble, isNot(contains('DELETEFIX_PREAMBLE_STAMP\n        exec bash')));
  });

  test('scriptNeedsPreambleHeal ignores self-heal hub strings', () {
    final String preamble = TerminalScriptHeader.bashPreamble(
      scriptKind: 'test',
    );
    expect(
      TerminalPreambleSelfHeal.scriptNeedsPreambleHeal(preamble),
      isFalse,
    );
    expect(
      TerminalPreambleSelfHeal.hasHealedMarkerLine(preamble),
      isTrue,
    );
    final String sanitized =
        TerminalPreambleSelfHeal.applyGeneratorSanitize(preamble);
    expect(
      TerminalPreambleSelfHeal.hasHealedMarkerLine(sanitized),
      isTrue,
    );
  });

  test('preamble python heredoc is valid syntax', () {
    final String preamble = TerminalScriptHeader.bashPreamble(
      scriptKind: 'test',
    );
    final RegExp py = RegExp(
      r"<<'DELETEFIX_PREAMBLE_PY'\n(.*?)DELETEFIX_PREAMBLE_PY",
      dotAll: true,
    );
    final String? block = py.firstMatch(preamble)?.group(1);
    expect(block, isNotNull);
    final File f = File(
      '${Directory.systemTemp.path}/df_preamble_py_test_${DateTime.now().microsecondsSinceEpoch}.py',
    );
    f.writeAsStringSync(block!);
    final ProcessResult r = Process.runSync('python3', <String>['-m', 'py_compile', f.path]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    f.deleteSync();
  });

  test('applyGeneratorSanitize does not break preamble grep patterns', () {
    final String preamble = TerminalScriptHeader.bashPreamble(
      scriptKind: 'test',
    );
    final String out = TerminalPreambleSelfHeal.applyGeneratorSanitize(
      '#!/bin/bash\n$preamble\necho ok\n',
    );
    expect(out, isNot(contains("pub get\nfi\"")));
    expect(out, contains('_df_pub_getfi_rx'));
    expect(
      TerminalPreambleSelfHeal.hasHealedMarkerLine(out),
      isTrue,
    );
  });

  test('stripObsoletePreambleBlocks removes DF_TARGET legacy block', () {
    const String legacy = r'''#!/bin/bash
if /usr/bin/grep -qE "DF_TARGET_BUNDLE=\"\$\{DF_TARGET_BUNDLE:-" "$0" 2>/dev/null; then
  echo patch
  exec bash "$0" "$@"
fi
echo ok
''';
    final String stripped =
        TerminalPreambleSelfHeal.stripObsoletePreambleBlocks(legacy);
    expect(stripped, isNot(contains(r'exec bash "$0"')));
    expect(stripped, contains('echo ok'));
  });

  test('stripObsoletePreambleBlocks removes legacy fast-path if blocks', () {
    const String legacy = r'''#!/bin/bash
if ! command -v wait >/dev/null 2>&1 && grep -qE "wait\b" "$0" 2>/dev/null; then
  echo wait
  exec bash "$0" "$@"
fi
if ! /usr/bin/grep -q "^# DELETEFIX_FASTPATH_FI_HEALED=1" "$0" 2>/dev/null; then
  if /usr/bin/grep -qF "flutter' pub get
fi" "$0" 2>/dev/null; then
    exit 1
  fi
fi
echo body
''';
    final String stripped =
        TerminalPreambleSelfHeal.stripObsoletePreambleBlocks(legacy);
    expect(stripped, isNot(contains('DELETEFIX_FASTPATH_FI_HEALED')));
    expect(stripped, contains('echo body'));
  });

  test('applyGeneratorSanitize does not false-positive on valid pub get + fi', () {
    const String ok = r'''
'/opt/homebrew/bin/flutter' pub get
fi
''';
    final String out = TerminalPreambleSelfHeal.applyGeneratorSanitize(ok);
    expect(out, contains("' pub get\nfi"));
    expect(out, isNot(contains('pub getfi')));
  });

  test('sanitize fixes broken preamble python multiline re.sub', () {
    const String bad = r'''
t = re.sub(r"' pub get
fi\b", "' pub get\nfi", t)
'/opt/homebrew/bin/flutter' pub getfi
''';
    final String fixed = TerminalBuildWatchdog.sanitizeKnownShellMistakes(bad);
    expect(fixed, contains('chr(10)'));
    expect(fixed, contains("'/opt/homebrew/bin/flutter' pub get\nfi"));
  });

  test('sanitize injects progress helpers when install route calls _df_progress_emit', () {
    const String stale = r'''
_df_run_devicectl_install_with_stall_guard() {
  _df_progress_emit 82 "iPhone 설치 시작" "devicectl"
}
''';
    final String fixed = TerminalBuildWatchdog.sanitizeKnownShellMistakes(stale);
    expect(fixed, contains('_df_progress_emit()'));
    expect(
      fixed.indexOf('_df_progress_emit()'),
      lessThan(fixed.indexOf('_df_run_devicectl_install_with_stall_guard')),
    );
  });

  test('sanitizeKnownShellMistakes bumps tight DELETEFIX_INSTALL_TIMEOUT', () {
    const String stale = r'''
export DELETEFIX_INSTALL_TIMEOUT=90
_df_install_route_execute() { true; }
''';
    final String fixed = TerminalBuildWatchdog.sanitizeKnownShellMistakes(stale);
    expect(fixed, contains('export DELETEFIX_INSTALL_TIMEOUT=300'));
    expect(fixed, isNot(contains('export DELETEFIX_INSTALL_TIMEOUT=90')));
  });

  test('sanitize redirects devicectl list json stdout and sanitizes UDID', () {
    const String stale = r'''
_df_ios_udid_for_coredevice() {
  if ! xcrun devicectl list devices --json-output "$_out" 2>/dev/null; then
    return 1
  fi
  if [ "$_py_rc" -eq 0 ] && [ -n "$_udid" ]; then
    printf '%s' "$_udid"
    return 0
  fi
}
''';
    final String fixed = TerminalBuildWatchdog.sanitizeKnownShellMistakes(stale);
    expect(
      fixed,
      contains(
        'xcrun devicectl list devices --json-output "\$_out" >/dev/null 2>/dev/null',
      ),
    );
    expect(fixed, contains('_df_sanitize_ios_hardware_udid'));
  });

  test('sanitize hardens _df_progress_within_phase max guard', () {
    const String stale = r'''
_df_progress_within_phase() {
  _span=$((_end - _start))
  [ "$_max" -le 0 ] && _max=1
  _pct=$((_start + (_elapsed * _span) / _max))
}
''';
    final String fixed = TerminalBuildWatchdog.sanitizeKnownShellMistakes(stale);
    expect(fixed, contains(r'_max="${_max:-1}"'));
    expect(fixed, contains("case \"\$_max\" in"));
  });

  test('sanitize removes parallelizeTargets YES (Unknown build action)', () {
    const String stale = r'''
_DF_XC_SPEED="-parallelizeTargets YES COMPILER_INDEX_STORE_ENABLE=NO -jobs 8"
''';
    final String fixed =
        TerminalBuildWatchdog.sanitizeKnownShellMistakes(stale);
    expect(fixed, contains('-parallelizeTargets COMPILER_INDEX_STORE_ENABLE'));
    expect(fixed, isNot(contains('-parallelizeTargets YES')));
  });

  test('native ios body includes peer wait and build.db retry', () {
    final String body = NativeIosTerminalOrchestrator.composeBashBodyForTest(
      projectRoot: '/tmp/MyApp',
      layout: NativeXcodeLayout(projectPath: '/tmp/MyApp/MyApp.xcodeproj'),
      scheme: 'MyApp',
      derivedDataPath: '/tmp/MyApp/build/DeleteFixNativeDerivedData',
      coreDeviceUuid: 'DEVICE-UUID',
      bundleIdentifier: 'com.example.myapp',
    );
    expect(body, contains('df_run_with_build_watchdog'));
    expect(body, contains('_df_run_xcodebuild_release'));
    expect(body, contains('export _DF_DD_RUN'));
    expect(body, contains('DELETEFIX_OUTER_WATCHDOG'));
    expect(body, contains('_df_watchdog_print_heartbeat'));
    expect(body, isNot(contains(r'2>&1 | tee "$_DF_MC_BUILD_LOG"')));
    expect(body, contains('_df_wait_peer_xcodebuild'));
    expect(body, contains('build.db 잠금'));
    expect(body, contains('설치 제한'));
  });

  test('terminal autofix wrapper embeds watchdog', () {
    final String script = TerminalAutofixWrapper.compose(
      preamble: TerminalScriptHeader.bashPreamble(
        scriptKind: 'test',
      ),
      setOptions: 'set -uo pipefail',
      body: 'echo build',
      projectRoot: '/tmp/p',
      logPath: '/tmp/log',
      scriptKindKo: 'test',
    );
    expect(script, contains('deletefix_report_swift_scope_error'));
    expect(script, contains('deletefix_run_build'));
  });

  test('generated wrapper stops after a missing Xcode account error', () async {
    final Directory temp = await Directory.systemTemp.createTemp(
      'deletefix-terminal-account-guard-',
    );
    try {
      final String attemptsPath = '${temp.path}/attempts.txt';
      final String logPath = '${temp.path}/terminal.log';
      final String sentinelPath = '${temp.path}/result';
      final String scriptPath = '${temp.path}/terminal.sh';
      final String script = TerminalAutofixWrapper.compose(
        preamble: TerminalScriptHeader.bashPreamble(scriptKind: 'test'),
        setOptions: 'set -uo pipefail',
        body: '''
echo 'Error (Xcode): No Accounts: Add a new account in Accounts settings.'
echo attempt >> "$attemptsPath"
exit 72
''',
        projectRoot: temp.path,
        logPath: logPath,
        scriptKindKo: 'test',
        sentinelPath: sentinelPath,
      );
      await File(scriptPath).writeAsString(script);

      final ProcessResult result = await Process.run(
        '/bin/bash',
        <String>[scriptPath],
      );

      expect(result.exitCode, 72);
      expect(await File(attemptsPath).readAsLines(), <String>['attempt']);
      expect(await File(sentinelPath).readAsString(), 'failed\n');
      expect(result.stdout, contains('같은 빌드를 자동 반복하지 않습니다'));
    } finally {
      await temp.delete(recursive: true);
    }
  });

  test(
    'cancelling generated wrapper stops its child process and records cancellation',
    () async {
      final Directory temp = await Directory.systemTemp.createTemp(
        'deletefix-terminal-cancel-',
      );
      Process? process;
      bool processExited = false;
      try {
        final String logPath = '${temp.path}/terminal.log';
        final String sentinelPath = '${temp.path}/result';
        final String cancelPath = '${temp.path}/cancel';
        final String pidFilePath = '${temp.path}/root.pid';
        final String scriptPath = '${temp.path}/terminal.sh';
        final String startedPath = '${temp.path}/child-started';
        final String script = TerminalAutofixWrapper.compose(
          preamble: TerminalScriptHeader.bashPreamble(scriptKind: 'test'),
          setOptions: 'set -uo pipefail',
          body: '''
  touch "$startedPath"
  /bin/sleep 4
  ''',
          projectRoot: temp.path,
          logPath: logPath,
          scriptKindKo: 'test',
          sentinelPath: sentinelPath,
          cancelPath: cancelPath,
          pidFilePath: pidFilePath,
        );
        await File(scriptPath).writeAsString(script);

        process = await Process.start('/bin/bash', <String>[scriptPath]);
        final DateTime deadline = DateTime.now().add(const Duration(seconds: 3));
        while (!await File(startedPath).exists() &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(await File(startedPath).exists(), isTrue);

        final ExternalTerminalJob job = ExternalTerminalJob(
          projectName: 'fixture',
          scriptPath: scriptPath,
          sentinelPath: sentinelPath,
          cancelPath: cancelPath,
          pidFilePath: pidFilePath,
          logPath: logPath,
        );
        final Stopwatch elapsed = Stopwatch()..start();
        await job.requestCancel();
        final int exitCode = await process.exitCode.timeout(
          const Duration(seconds: 6),
        );
        processExited = true;
        elapsed.stop();

        expect(exitCode, isNot(0));
        expect(elapsed.elapsed, lessThan(const Duration(seconds: 3)));
        expect(await File(sentinelPath).readAsString(), 'cancelled\n');
      } finally {
        if (process != null && !processExited) {
          // The four-second fixture child ends naturally if cancellation fails.
          await process.exitCode.timeout(const Duration(seconds: 6));
        }
        await temp.delete(recursive: true);
      }
    },
  );
}
