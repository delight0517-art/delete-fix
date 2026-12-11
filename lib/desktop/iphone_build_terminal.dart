import 'dart:async';
import 'dart:io';

import 'generated_terminal_script_validator.dart';
import 'ios_terminal_recipe_service.dart';
import 'ios_xcode_signing_autofix.dart';
import 'native_ios_build_speed_self_heal.dart';
import 'terminal_autofix_wrapper.dart';
import 'terminal_build_watchdog.dart';
import 'terminal_script_header.dart';

/// Launch iPhone build+install recipes directly in Terminal.app instead of
/// only copying them to the clipboard.
///
/// Mirrors [MacBuildTerminal.launch] but for the iOS install recipes from
/// [IosManualTerminalRecipe]: writes a self-contained script to
/// `~/Library/Caches/dev.rogan.deletefix/iphone_build_<name>[_sibling].sh`,
/// chmod +x, then `osascript` opens Terminal and execs the script.
///
/// Why launch instead of copy:
///   · Users were pasting recipes into zsh and getting noise / partial runs.
///   · Launching avoids the comment-paste problem entirely (bash inside the
///     spawned Terminal session treats `#` correctly).
///   · The script is on disk, so the same `df-deploy`-style retry/diagnose
///     patterns can be added later without changing the call site.
abstract final class IphoneBuildTerminal {
  IphoneBuildTerminal._();

  /// Build the script for [project] (Flutter or native iOS), write it to
  /// disk, then ask Terminal to exec it. Returns a [IphoneBuildLaunchResult]
  /// the caller can use to decide whether to fall back to clipboard.
  static Future<IphoneBuildLaunchResult> launch({
    required String projectRoot,
    required String coreDeviceUuid,
    required String bundleIdentifier,
    String? deviceNameHint,
    String? productNameHint,
    String? siblingSuffixNote,
  }) async {
    final IosXcodeSigningEnsureResult signing =
        await IosXcodeSigningAutofix.ensure(
      projectRoot: projectRoot,
      bundleIdentifierHint: bundleIdentifier,
      productNameHint: productNameHint,
    );
    final String effectiveBundleId = signing.effectiveBundleId.isNotEmpty
        ? signing.effectiveBundleId
        : bundleIdentifier;

    final IosTerminalRecipeResult built = await IosTerminalRecipeService.build(
      projectRoot: projectRoot,
      coreDeviceUuid: coreDeviceUuid,
      bundleIdentifier: effectiveBundleId,
      deviceNameHint: deviceNameHint,
      productNameHint: productNameHint,
      siblingSuffixNote: siblingSuffixNote,
    );

    return launchWithRecipe(
      projectRoot: projectRoot,
      recipe: built.recipe,
      siblingSuffixNote: siblingSuffixNote,
    );
  }

  /// Writes [recipe] to `~/Library/Caches/dev.rogan.deletefix/` and opens
  /// Terminal.app. Used after [IosTerminalRecipeService.build].
  static Future<IphoneBuildLaunchResult> launchWithRecipe({
    required String projectRoot,
    required String recipe,
    String? siblingSuffixNote,
  }) async {
    final String folder = projectRoot.split('/').last;
    final String safeName =
        folder.replaceAll(RegExp(r'[^\w.-]'), '_').toLowerCase();
    final String suffix =
        (siblingSuffixNote != null && siblingSuffixNote.isNotEmpty)
            ? '_sibling'
            : '';
    final String home = Platform.environment['HOME'] ?? '/tmp';
    final String cache = '$home/Library/Caches/dev.rogan.deletefix';
    final Directory dir = Directory(cache);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final String scriptPath = '$cache/iphone_build_$safeName$suffix.sh';
    await TerminalBuildWatchdog.healStaleScriptOnDisk(scriptPath);

    final NativeIosBuildSpeedPreflight speedPreflight =
        await NativeIosBuildSpeedSelfHeal.analyze(
      projectRoot: projectRoot,
      cachedScriptPath: scriptPath,
    );

    // Strip the clipboard-only `#` header lines from the recipe — the
    // script runs in bash where comments are fine, but the recipe was
    // built with a leading zsh-comments-enable line that's harmless in
    // bash. Keep the actual commands.
    final String body = recipe
        .split('\n')
        .where((String line) {
          final String t = line.trimLeft();
          // Drop the zsh-only `[[ -n $ZSH_VERSION ]] ...` line — bash
          // doesn't need it and it just adds noise to the run.
          if (t.startsWith('[[ -n')) return false;
          return true;
        })
        .join('\n');

    // Build the iPhone install recipe with Delete Fix's terminal autofix
    // wrapper so Swift API drift / Info.plist collisions self-heal even when
    // the user runs the script directly (outside the Delete Fix GUI).
    final String logPath = '$cache/term_iphone_$safeName$suffix.log';
    final String script = GeneratedTerminalScriptValidator.healBeforeTerminalWrite(
      TerminalAutofixWrapper.compose(
        preamble: TerminalScriptHeader.bashPreamble(
          scriptKind: 'iPhone build & install (Terminal)',
          extraComment: siblingSuffixNote == null
              ? null
              : '별도 앱: $siblingSuffixNote',
        ),
        setOptions: 'set -uo pipefail',
        // The recipe uses `set -euo pipefail` semantics internally; running
        // each command under `set -e` inside the wrapper function preserves
        // that behaviour while letting PIPESTATUS report the real failure.
        bodyRunsWithSetE: true,
        body: body.trimRight(),
        projectRoot: projectRoot,
        logPath: logPath,
        scriptKindKo: 'iPhone 빌드·설치 스크립트',
      ),
    );
    await File(scriptPath).writeAsString(script);

    final List<String> integrityIssues =
        GeneratedTerminalScriptValidator.describeIssues(script);
    if (integrityIssues.isNotEmpty) {
      final String healed =
          GeneratedTerminalScriptValidator.healBeforeTerminalWrite(script);
      await File(scriptPath).writeAsString(healed);
    }

    // Self-heal: validate the generated bash with `bash -n` before we hand it
    // to Terminal. A generator-side typo (e.g. an orphan `|| ...` that landed
    // on its own line because an interpolated body had a trailing newline)
    // would otherwise blow up mid-build with a cryptic "syntax error near
    // unexpected token" — *after* a partial install. If validation fails,
    // overwrite the script with a diagnostic body so the user sees what's
    // wrong and what to do next, rather than running half a build.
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
echo "▶ Delete Fix · 생성된 빌드 스크립트에 bash 문법 오류가 있어요."
echo ""
echo "검증 실패 위치: $scriptPath"
echo ""
echo "── bash -n 출력 ─────────────────────────────────────────"
cat <<'DELETEFIX_SYNTAX_EOF'
$stderr
DELETEFIX_SYNTAX_EOF
echo "─────────────────────────────────────────────────────────"
echo ""
echo "Delete Fix 앱에서 「Terminal에서 빌드」를 다시 눌러 재생성해 주세요."
echo "문제가 반복되면 로그를 그대로 캡쳐해 보내 주세요 — 생성기 버그입니다."
read -r -p "Enter 키로 닫기…" _ || true
exit 1
''';
      await File(scriptPath).writeAsString(diagnostic);
    }
    await Process.run('chmod', <String>['+x', scriptPath]);

    try {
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
      if (r.exitCode == 0) {
        return IphoneBuildLaunchResult(
          launched: true,
          scriptPath: scriptPath,
          recipeForClipboard: recipe,
          speedStatusLinesKo:
              NativeIosBuildSpeedSelfHeal.statusLinesKo(speedPreflight),
        );
      }
      final String stderr = r.stderr.toString().trim();
      return IphoneBuildLaunchResult(
        launched: false,
        scriptPath: scriptPath,
        recipeForClipboard: recipe,
        error: stderr.isEmpty ? 'osascript exit ${r.exitCode}' : stderr,
        speedStatusLinesKo:
            NativeIosBuildSpeedSelfHeal.statusLinesKo(speedPreflight),
      );
    } catch (e) {
      return IphoneBuildLaunchResult(
        launched: false,
        scriptPath: scriptPath,
        recipeForClipboard: recipe,
        error: '$e',
        speedStatusLinesKo:
            NativeIosBuildSpeedSelfHeal.statusLinesKo(speedPreflight),
      );
    }
  }

  static String _shellQuote(String path) =>
      "'${path.replaceAll("'", "'\\''")}'";
}

class IphoneBuildLaunchResult {
  const IphoneBuildLaunchResult({
    required this.launched,
    required this.scriptPath,
    required this.recipeForClipboard,
    this.error,
    this.speedStatusLinesKo = const <String>[],
  });

  /// True iff Terminal.app accepted the script and started it.
  final bool launched;

  /// On-disk path of the generated script. Re-running this is idempotent —
  /// `df-deploy`-style: invoke `bash <path>` from anywhere.
  final String scriptPath;

  /// Full recipe text (comments + commands) for clipboard fallback when
  /// Terminal.app refused to launch (rare, but happens with restrictive
  /// Automation permissions).
  final String recipeForClipboard;

  /// osascript stderr / exception message when [launched] is false.
  final String? error;

  /// Native Xcode speed self-heal status (empty for Flutter-only projects).
  final List<String> speedStatusLinesKo;
}
