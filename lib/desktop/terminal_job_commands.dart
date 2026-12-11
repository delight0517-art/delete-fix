import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'android_manual_terminal_recipe.dart';
import 'android_project.dart';
import 'app_navigator.dart';
import 'ios_terminal_recipe_service.dart';
import 'job_retry.dart';
import 'jobs.dart';
import 'mac_manual_terminal_recipe.dart';
import 'models.dart';
import 'native_terminal_build_destination.dart';
import 'terminal_script_header.dart';

/// Copy-paste Terminal recipes for jobs and project cards.
abstract final class TerminalJobCommands {
  TerminalJobCommands._();

  static Future<String?> recipeForJob(Job job) async {
    final String? root = job.canonicalProjectRoot;
    if (root == null || root.isEmpty) return null;

    final String title = job.title.toLowerCase();
    final JobRetrySpec? spec = job.retrySpec;

    if (title.contains('android') || spec?.kind == JobRetryKind.androidApkExport) {
      if (spec?.deviceId != null && spec!.deviceId!.isNotEmpty &&
          (title.contains('폰') || title.contains('설치'))) {
        final String? appId = await readAndroidApplicationId(root);
        return AndroidManualTerminalRecipe.buildDeviceInstallRecipe(
          projectRoot: root,
          adbSerial: spec.deviceId!,
          applicationId: appId,
        );
      }
      return AndroidManualTerminalRecipe.buildForClipboard(projectRoot: root);
    }

    if (title.contains('mac') || title.contains('macos')) {
      return MacManualTerminalRecipe.build(
        project: FlutterProject(
          rootPath: root,
          packageName: job.subtitle,
          iosBundleIds: const <String>[],
          macosBundleIds: const <String>[],
          recentMacAppPath: null,
          lastModified: DateTime.now(),
          productName: job.subtitle,
        ),
        destination: NativeTerminalBuildDestination.macHost,
      );
    }

    if (spec?.deviceId != null &&
        (spec!.bundleId != null || title.contains('terminal') || title.contains('iphone'))) {
      final String bundle = spec.bundleId ?? '';
      if (bundle.isEmpty) return null;
      final IosTerminalRecipeResult built =
          await IosTerminalRecipeService.build(
        projectRoot: root,
        coreDeviceUuid: spec.deviceId!,
        bundleIdentifier: bundle,
        deviceNameHint: spec.deviceDisplayName,
        productNameHint: spec.productNameGuess ?? job.subtitle,
      );
      return built.recipe;
    }

    if (title.contains('iphone') || title.contains('ios') || title.contains('설치')) {
      return null;
    }

    return AndroidManualTerminalRecipe.buildForClipboard(projectRoot: root);
  }

  /// Historically only copied the recipe to the clipboard. Now also
  /// **launches** it in Terminal.app via a temp script + osascript, and
  /// keeps the clipboard copy as a fallback. Callers don't need to change.
  static Future<void> copyForJob(Job job) async {
    final String? text = await recipeForJob(job);
    if (text == null || text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));

    // Persist to a job-keyed shell script and ask Terminal.app to exec it.
    final bool launched = await _launchRecipeInTerminal(
      recipe: text,
      scriptName: 'job_${job.id}',
      scriptKind: 'Job: ${job.title} (${job.subtitle})',
    );

    final BuildContext? ctx = DeleteFixNavigator.rootKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    ScaffoldMessenger.of(ctx).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          launched
              ? '▌ Terminal에서 작업을 실행했어요. (클립보드에도 같은 명령을 복사해 뒀어요.)'
              : '⚠ Terminal 자동 실행 실패 — 클립보드의 명령을 직접 붙여 넣어 주세요.',
        ),
      ),
    );
  }

  /// Write [recipe] to a per-name `.sh` script and open Terminal.app to
  /// exec it. Returns true on a successful Terminal.app launch.
  static Future<bool> _launchRecipeInTerminal({
    required String recipe,
    required String scriptName,
    required String scriptKind,
  }) async {
    try {
      final String home = Platform.environment['HOME'] ?? '/tmp';
      final String cache = '$home/Library/Caches/dev.rogan.deletefix';
      final Directory dir = Directory(cache);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final String safeName =
          scriptName.replaceAll(RegExp(r'[^\w.-]'), '_').toLowerCase();
      final String scriptPath = '$cache/$safeName.sh';

      // Strip any leading zsh-comments-enable line — the script runs in
      // bash where `#` is already a comment.
      final String body = recipe
          .split('\n')
          .where((String line) => !line.trimLeft().startsWith('[[ -n'))
          .join('\n');

      final String script = '''${TerminalScriptHeader.bashPreamble(
        scriptKind: scriptKind,
      )}set -uo pipefail
$body
echo ""
echo "✓ 스크립트 종료 (exit \$?)"
read -r -p "Enter 키로 Terminal 창을 닫을 수 있어요…" _
''';
      await File(scriptPath).writeAsString(script);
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
    } catch (_) {
      return false;
    }
  }

  static String _shellQuote(String path) =>
      "'${path.replaceAll("'", "'\\''")}'";

  static void ensureCopyTerminalAction(Job job) {
    if (job.canonicalProjectRoot == null) return;
    if (job.failureActions.any((JobAction a) => a.tag == 'copy_terminal_cmd')) {
      return;
    }
    job.setFailureActions(<JobAction>[
      JobAction(
        label: 'Terminal에서 실행',
        tag: 'copy_terminal_cmd',
        run: () => copyForJob(job),
      ),
      ...job.failureActions,
    ]);
  }
}
