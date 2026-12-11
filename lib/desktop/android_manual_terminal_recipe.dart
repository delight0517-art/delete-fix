import 'android_device_install_sop.dart';
import 'android_gradle_flavors.dart';
import 'android_terminal_prep_service.dart';
import 'android_terminal_shell.dart';
import 'build_artifact_paths.dart';
import 'external_terminal_android_apk.dart';
import 'project_display_name.dart';
import 'terminal_script_header.dart';

/// Copy-paste shell commands for Android APK when Terminal or manual fix is needed.
///
/// **Use [AndroidTerminalPrepService.prepare] via [build] / [buildDeviceInstallRecipe]**
/// so Gradle JVM / afterEvaluate fixes run before commands leave the app.
abstract final class AndroidManualTerminalRecipe {
  AndroidManualTerminalRecipe._();

  /// One line — safe to paste into zsh (opens Delete Fix generated script).
  static String buildExecOnly(String projectFolderName) =>
      ExternalTerminalAndroidApk.execLineFor(projectFolderName);

  /// Full recipe + optional Delete Fix script one-liner.
  static Future<String> build({
    required String projectRoot,
    String? exportApkPath,
    List<String> extraFlutterArgs = const <String>[],
    bool includeDeleteFixScriptLine = true,
    bool commandsOnly = false,
    void Function(String line)? onStatus,
  }) async {
    await AndroidTerminalPrepService.prepare(
      projectRoot: projectRoot,
      onStatus: onStatus,
    );
    final String root = projectRoot.trim();
    final String flutter = await AndroidTerminalShell.resolveFlutterBin();
    final String fq = AndroidTerminalShell.singleQuoted(flutter);
    final String export =
        exportApkPath ??
        await BuildArtifactPaths.androidKakaoExportApkPath(root);
    final String appTitle = await ProjectDisplayName.resolveForAndroid(root);
    final List<String> autoFlavor =
        await AndroidGradleFlavorProbe.flutterBuildApkExtraArgs(root);
    final List<String> mergedFlavor = <String>[
      ...autoFlavor,
      ...extraFlutterArgs,
    ];
    final String extra = mergedFlavor.isEmpty
        ? ''
        : ' ${mergedFlavor.map(AndroidTerminalShell.singleQuoted).join(' ')}';

    final String scriptStem = BuildArtifactPaths.androidExportFileStem(root);
    final String scriptPath = ExternalTerminalAndroidApk.scriptPathFor(
      scriptStem,
    );
    final String logPath = ExternalTerminalAndroidApk.logPathFor(scriptStem);

    if (commandsOnly) {
      return _commandsBlock(flutterQuoted: fq, extraFlutterArgs: extra);
    }

    final StringBuffer b = StringBuffer();
    if (!commandsOnly) {
      // Enable `#` comments in zsh (no-op in bash) so paste doesn't spam
      // `zsh: command not found: #` for the header.
      b.writeln(TerminalScriptHeader.zshCommentsEnableLine);
      for (final String line in TerminalScriptHeader.commentLines(
        scriptKind: '$appTitle · Android APK (manual recipe)',
        extraLine: '붙여넣기: exec 한 줄 권장. 경로에 (괄호)가 있으면 EXPORT_APK 변수 유지.',
      )) {
        b.writeln(line);
      }
      b.writeln('#');
      b.writeln('# 빌드 산출물: ${BuildArtifactPaths.flutterProjectBuildDir(root)}');
      b.writeln('# 카톡용 APK: $export');
      b.writeln('# Delete Fix 로그: $logPath');
      b.writeln('');
    }
    if (includeDeleteFixScriptLine) {
      b.writeln('# --- 권장: Delete Fix 스크립트 한 줄 ---');
      b.writeln('exec bash ${AndroidTerminalShell.singleQuoted(scriptPath)}');
      b.writeln('');
      b.writeln('# --- 수동 (EXPORT_APK 변수 필수) ---');
    }

    b.writeln(
      AndroidTerminalShell.exportPathVars(
        projectRoot: root,
        exportApkPath: export,
      ),
    );
    b.writeln('');
    b.writeln(r'cd "$PROJECT_ROOT"');
    b.writeln(
      r'export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"',
    );
    b.writeln('$fq pub get');
    b.writeln(
      AndroidTerminalShell.flutterBuildApkGuardBlock(
        flutterQuoted: fq,
        extraFlutterArgs: extra,
      ),
    );
    b.writeln('');
    b.writeln(AndroidTerminalShell.findReleaseApkBlock);
    b.writeln(AndroidTerminalShell.rejectStaleApkAfterFailedBuildBlock);
    b.writeln(AndroidTerminalShell.copyApkToExportBlock());
    b.writeln('');
    b.writeln('# JVM 1.8 vs Kotlin 21: Delete Fix Android 탭 자동 복구 참고');
    b.writeln('$fq doctor');
    return b.toString();
  }

  static String _commandsBlock({
    required String flutterQuoted,
    required String extraFlutterArgs,
  }) {
    return '''
cd "\$PROJECT_ROOT"
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:\$PATH"
$flutterQuoted pub get
${AndroidTerminalShell.flutterBuildApkGuardBlock(flutterQuoted: flutterQuoted, extraFlutterArgs: extraFlutterArgs)}
${AndroidTerminalShell.findReleaseApkBlock}
${AndroidTerminalShell.rejectStaleApkAfterFailedBuildBlock}
${AndroidTerminalShell.copyApkToExportBlock()}
$flutterQuoted doctor
'''
        .trim();
  }

  /// Clipboard text: exec line + short comment (no fragile manual block).
  /// Build + adb install on connected phone (manual paste).
  static Future<String> buildDeviceInstallRecipe({
    required String projectRoot,
    required String adbSerial,
    String? exportApkPath,
    String? applicationId,
    String? deviceNameHint,
    bool alsoExportKakao = true,
    void Function(String line)? onStatus,
  }) async {
    await AndroidTerminalPrepService.prepare(
      projectRoot: projectRoot,
      onStatus: onStatus,
    );
    final String root = projectRoot.trim();
    final String folder = root.split('/').last;
    final String flutter = await AndroidTerminalShell.resolveFlutterBin();
    final String fq = AndroidTerminalShell.singleQuoted(flutter);
    final String export =
        exportApkPath ??
        await BuildArtifactPaths.androidKakaoExportApkPath(root);
    final String appTitle = await ProjectDisplayName.resolveForAndroid(root);
    final List<String> flavorArgs =
        await AndroidGradleFlavorProbe.flutterBuildApkExtraArgs(root);
    final String flavorExtra = flavorArgs.isEmpty
        ? ''
        : ' ${flavorArgs.map(AndroidTerminalShell.singleQuoted).join(' ')}';
    final List<String> flavorNames =
        await AndroidGradleFlavorProbe.listProductFlavors(root);
    final String flavorKo = AndroidGradleFlavorProbe.koFlavorHint(
      flavorNames,
      flavorArgs,
    );
    final String scriptStem = BuildArtifactPaths.androidExportFileStem(root);

    final StringBuffer b = StringBuffer();
    b.writeln(TerminalScriptHeader.zshCommentsEnableLine);
    for (final String line in TerminalScriptHeader.commentLines(
      scriptKind: '$appTitle · Android build + adb install (manual)',
      extraLine: 'adb serial: $adbSerial',
    )) {
      b.writeln(line);
    }
    b.writeln('#');
    b.writeln(
      '# Inline block (always uses LATEST Delete Fix verification code).',
    );
    b.writeln(
      '# Cached one-line equivalent (may be stale, manual debug only):',
    );
    b.writeln(
      '#   exec bash ${AndroidTerminalShell.singleQuoted(ExternalTerminalAndroidApk.scriptPathFor(scriptStem))}',
    );
    b.writeln('');
    b.writeln(
      AndroidTerminalShell.exportPathVars(
        projectRoot: root,
        exportApkPath: export,
        adbSerial: adbSerial,
        applicationId: applicationId,
      ),
    );
    b.writeln(r'cd "$PROJECT_ROOT"');
    b.writeln(
      r'export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"',
    );
    b.writeln(
      AndroidDeviceInstallSop.terminalPreambleBlock(
        flutterInvoke: fq,
        deviceNameHint: deviceNameHint ?? adbSerial,
        projectSlug: folder,
      ),
    );
    if (flavorArgs.isNotEmpty) {
      b.writeln('# $flavorKo');
    }
    b.writeln(
      AndroidTerminalShell.flutterBuildApkGuardBlock(
        flutterQuoted: fq,
        extraFlutterArgs: flavorExtra,
      ),
    );
    b.writeln('');
    b.writeln(AndroidTerminalShell.findReleaseApkBlock);
    b.writeln(AndroidTerminalShell.rejectStaleApkAfterFailedBuildBlock);
    b.writeln('');
    b.writeln(r'if [ ! -f "$APK" ]; then');
    b.writeln(r'  echo "FAIL: release APK not found at $APK"');
    b.writeln(r'  exit 1');
    b.writeln(r'fi');
    b.writeln('');
    b.writeln(AndroidDeviceInstallSop.installBlock());
    if (alsoExportKakao) {
      b.writeln('');
      b.writeln(AndroidTerminalShell.copyApkToExportBlock());
    }
    return b.toString();
  }

  static Future<String> buildForClipboard({
    required String projectRoot,
    String? exportApkPath,
    bool deviceInstall = false,
    String? adbSerial,
    String? applicationId,
  }) async {
    if (deviceInstall && adbSerial != null && adbSerial.isNotEmpty) {
      return buildDeviceInstallRecipe(
        projectRoot: projectRoot,
        adbSerial: adbSerial,
        exportApkPath: exportApkPath,
        applicationId: applicationId,
      );
    }
    final String root = projectRoot.trim();
    final String exec = buildExecOnly(
      BuildArtifactPaths.androidExportFileStem(root),
    );
    final String export =
        exportApkPath ??
        await BuildArtifactPaths.androidKakaoExportApkPath(root);
    final String appTitle = await ProjectDisplayName.resolveForAndroid(root);
    final String header = TerminalScriptHeader.commentLines(
      scriptKind: '$appTitle · Android APK (clipboard exec line)',
      extraLine: '이 한 줄만 Terminal에 붙여넣으세요 (zsh 안전)',
    ).join('\n');
    return '''
$header
$exec

# 수동 빌드는 작업 서랍 「터미널 명령 복사 (전체)」 또는 Android 탭 참고
# 카톡용 APK 경로: $export
'''
        .trim();
  }
}
