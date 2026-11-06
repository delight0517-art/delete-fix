import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'android_apk_autopilot.dart';
import 'deploy_track_store.dart';
import 'android_folder_actions.dart';
import 'android_build_memory_gate.dart';
import 'android_export_prefs.dart';
import 'android_apk_locator.dart';
import 'android_gradle_flavors.dart';
import 'android_manual_terminal_recipe.dart';
import 'android_project.dart';
import 'build_artifact_paths.dart';
import 'build_routing_prefs.dart';
import 'external_terminal_android_queue.dart';
import 'external_terminal_runner.dart';
import 'failure_patterns.dart';
import 'job_auto_retry.dart';
import 'job_retry.dart';
import 'jobs.dart';
import 'project_display_name.dart';
import 'terminal_job_commands.dart';

/// Desktop folder for APKs meant to be dragged into KakaoTalk.
Future<String> androidKakaoExportDirectory() =>
    BuildArtifactPaths.androidKakaoExportDirectory();

class AndroidApkExportResult {
  const AndroidApkExportResult({
    required this.success,
    required this.message,
    this.apkPath,
    this.usedTerminal = false,
  });

  final bool success;
  final String message;
  final String? apkPath;
  final bool usedTerminal;
}

/// Pre-flight check (UI can call before starting a job).
Future<AndroidApkExportResult> checkAndroidApkExportAllowed(
  String projectRoot,
) async {
  final AndroidProjectCheck check = await inspectAndroidProject(projectRoot);
  if (!check.canBuildApk) {
    return AndroidApkExportResult(
      success: false,
      message: '${check.headlineKo}\n${check.detailKo}',
    );
  }
  return AndroidApkExportResult(success: true, message: check.detailKo);
}

/// Builds APK and copies to [androidKakaoExportDirectory].
Future<AndroidApkExportResult> buildAndExportAndroidApkForKakao({
  required String projectRoot,
  Job? attachJob,
  String? exportApkPathOverride,
}) async {
  final AndroidProjectCheck check = await inspectAndroidProject(projectRoot);
  if (!check.canBuildApk) {
    return AndroidApkExportResult(
      success: false,
      message: '${check.headlineKo}\n${check.detailKo}',
    );
  }

  final String appTitle = await ProjectDisplayName.resolveForAndroid(
    projectRoot,
  );
  final Job job =
      attachJob ??
      JobController.instance.add(
        title: '$appTitle · APK (카톡용)',
        subtitle: 'Android',
      );
  job.bindProjectRoot(projectRoot);
  TerminalJobCommands.ensureCopyTerminalAction(job);

  job.setRetrySpec(
    JobRetrySpec(
      kind: JobRetryKind.androidApkExport,
      projectRoot: projectRoot,
      bundleId: await readAndroidApplicationId(projectRoot),
    ),
  );

  final AndroidApkBuildRoute route = await resolveAndroidApkBuildRoute(
    projectRoot,
  );
  final bool terminalOnly = await BuildRoutingPrefs.getTerminalOnlyBuilds();

  if (route == AndroidApkBuildRoute.terminal || terminalOnly) {
    if (terminalOnly) {
      job.appendLine(
        '▌ **Terminal 전용 정책** — Gradle/APK 빌드는 Delete Fix 밖(Terminal)에서만 실행합니다.',
      );
    }
    job.appendLine(
      '▌ Mac RAM이 낮거나 메모리 절약 모드 — **Terminal**에서 APK를 빌드합니다 '
      '(Delete Fix가 Gradle 때문에 꺼지는 것을 막아요).',
    );
    unawaited(showAndroidRoutedToTerminalSnack());
    final AndroidApkExportResult r = await _buildViaTerminal(
      job,
      projectRoot,
      exportApkPath: exportApkPathOverride,
    );
    return r;
  }

  job.appendLine('▌ ${check.detailKo}');
  return _buildInApp(job, projectRoot);
}

Future<AndroidApkExportResult> _buildViaTerminal(
  Job job,
  String projectRoot, {
  String? exportApkPath,
}) async {
  final String destPath =
      exportApkPath ?? await _plannedExportPath(projectRoot);
  for (final String line in BuildArtifactPaths.summaryLines(
    projectRoot: projectRoot,
    kind: 'Android APK (Terminal)',
    exportApkPath: destPath,
  )) {
    job.appendLine(line);
  }

  Future<AndroidApkExportResult> runOnce(List<String> extraFlags) async {
    job.setExternalTerminalMonitor(active: true, phase: 'Terminal에서 APK 빌드 중…');

    final ExternalTerminalJob? ext =
        await ExternalTerminalAndroidApkQueue.acquireLaunchSlot(
          job: job,
          projectRoot: projectRoot,
          exportApkPath: destPath,
          extraFlutterArgs: extraFlags,
        );

    if (ext == null) {
      job.setExternalTerminalMonitor(active: false);
      job.appendLine('✗ Terminal 창을 열지 못했어요.');
      return const AndroidApkExportResult(
        success: false,
        message: 'Terminal을 열지 못했어요.',
        usedTerminal: true,
      );
    }

    job.appendLine('▌ Terminal 로그를 읽는 중…');
    final bool succeeded = await ExternalTerminalAndroidApkQueue.watchUntilDone(
      job: job,
      ext: ext,
    );
    job.setExternalTerminalMonitor(active: false);

    if (job.wasCancelled) {
      return const AndroidApkExportResult(
        success: false,
        message: '사용자가 취소했어요.',
        usedTerminal: true,
      );
    }

    if (succeeded && await File(destPath).exists()) {
      await AndroidExportPrefs.instance.rememberExport(
        projectRoot: projectRoot,
        apkPath: destPath,
      );
      await DeployTrackStore.instance.recordDeploy(
        projectRoot: projectRoot,
        platform: DeployPlatform.android,
        localVersionLabel: await deployLocalVersionLabel(projectRoot),
        sourceModifiedAt: await deploySourceModifiedAt(projectRoot),
        success: true,
        routeLabel: 'terminal',
      );
      JobAutoRetry.clearLedgerFor(
        JobRetrySpec(
          kind: JobRetryKind.androidApkExport,
          projectRoot: projectRoot,
        ),
      );
      job.appendLine('✓ APK 준비 완료 (Terminal)');
      job.appendLine('▌ 파일: $destPath');
      _attachSuccessActions(job, destPath, projectRoot);
      await AndroidFolderActions.revealApk(destPath);
      job.appendLine('▌ Finder에서 APK 파일을 열었어요 — 카카오톡으로 끌어다 보내세요.');
      job.finishSuccess();
      return AndroidApkExportResult(
        success: true,
        message: 'APK 준비됨 (Terminal)',
        apkPath: destPath,
        usedTerminal: true,
      );
    }

    return AndroidApkExportResult(
      success: false,
      message: 'Terminal APK 빌드 실패',
      usedTerminal: true,
    );
  }

  var result = await runOnce(const <String>[]);
  if (result.success) return result;

  final String failLog = job.log.join('\n');
  if (await _maybeRunAndroidApkAutopilot(
    job: job,
    projectRoot: projectRoot,
    logText: failLog,
  )) {
    job.appendLine('▌ 자동 복구 후 Terminal APK 빌드 1회 재시도…');
    result = await runOnce(AndroidApkAutopilot.suggestedBuildFlags(failLog));
    if (result.success) return result;
  }

  _appendAndroidApkFailureGuidance(job, job.log.join('\n'));
  job.appendLine('✗ Terminal APK 빌드 실패 — Terminal 창 로그를 확인하세요.');
  job.finishFailed();
  return AndroidApkExportResult(
    success: false,
    message: 'Terminal APK 빌드 실패',
    usedTerminal: true,
  );
}

Future<AndroidApkExportResult> _buildInApp(Job job, String projectRoot) async {
  final String destPreview = await _plannedExportPath(projectRoot);

  job.setFailureActions(<JobAction>[
    JobAction(
      label: '프로젝트 폴더 열기',
      tag: 'android_export_root',
      run: () async {
        await Process.run('open', <String>[projectRoot]);
      },
    ),
    JobAction(
      label: 'Terminal에서 APK 빌드',
      tag: 'android_export_terminal_fallback',
      run: () async {
        await buildAndExportAndroidApkForKakao(projectRoot: projectRoot);
      },
    ),
    JobAction(
      label: 'Terminal에서 실행 (클립보드 백업)',
      tag: 'android_export_copy_terminal',
      run: () async {
        // Always copy to clipboard as a fallback paste source first.
        final String text = await AndroidManualTerminalRecipe.buildForClipboard(
          projectRoot: projectRoot,
          exportApkPath: destPreview,
        );
        await Clipboard.setData(ClipboardData(text: text));
        // Then launch the proper "build + export" Android flow which
        // writes a Terminal script and opens Terminal.app to exec it.
        await buildAndExportAndroidApkForKakao(projectRoot: projectRoot);
      },
    ),
  ]);

  try {
    for (final String line in BuildArtifactPaths.summaryLines(
      projectRoot: projectRoot,
      kind: 'Android APK (앱 안)',
      exportApkPath: destPreview,
    )) {
      job.appendLine(line);
    }
    job.appendLine(
      '▌ `flutter build apk --release` — 카카오톡용 APK (앱 안 빌드). '
      'RAM이 부족하면 자동으로 Terminal로 넘깁니다.',
    );

    final String flutterPath = await _resolveFlutterBin(job);

    Future<AndroidApkExportResult> attempt(List<String> extraFlags) async {
      final List<String> args = <String>[
        'build',
        'apk',
        '--release',
        ...extraFlags,
      ];
      final int code = await job.run(
        flutterPath,
        args,
        workingDirectory: projectRoot,
      );

      final String? builtApk = await findBuiltReleaseApk(projectRoot);
      if (builtApk != null && code != 0) {
        job.appendLine(
          '▌ Flutter exit $code 이지만 **APK 파일은 생성됨** '
          '(flavor 이름: ${builtApk.split('/').last}) — 계속 진행합니다.',
        );
      }

      if (code != 0 && builtApk == null) {
        final String joined = job.log.join('\n');
        if (failureLogLooksLikeAndroidSdkMissing(joined)) {
          job.appendLine(
            '▌ Android SDK / 라이선스: Android Studio → SDK Manager 또는 '
            '`flutter doctor --android-licenses`',
          );
        }
        job.appendLine('✗ flutter build apk 실패 (exit $code)');
        return AndroidApkExportResult(
          success: false,
          message: 'flutter build apk 실패 (exit $code)',
        );
      }

      if (builtApk == null) {
        job.appendLine('✗ 빌드 후 APK 파일을 찾지 못했어요.');
        return const AndroidApkExportResult(
          success: false,
          message: 'APK 파일 없음',
        );
      }

      final String destPath = await _copyToExportFolder(
        projectRoot: projectRoot,
        builtApk: builtApk,
      );
      await AndroidExportPrefs.instance.rememberExport(
        projectRoot: projectRoot,
        apkPath: destPath,
      );
      await DeployTrackStore.instance.recordDeploy(
        projectRoot: projectRoot,
        platform: DeployPlatform.android,
        localVersionLabel: await deployLocalVersionLabel(projectRoot),
        sourceModifiedAt: await deploySourceModifiedAt(projectRoot),
        success: true,
        routeLabel: 'in_app',
      );

      job.appendLine('✓ APK 준비 완료');
      job.appendLine('▌ 파일: $destPath');
      _attachSuccessActions(job, destPath, projectRoot);
      await AndroidFolderActions.revealApk(destPath);
      job.appendLine('▌ Finder에서 APK 파일을 열었어요 — 카카오톡으로 끌어다 보내세요.');
      JobAutoRetry.clearLedgerFor(
        JobRetrySpec(
          kind: JobRetryKind.androidApkExport,
          projectRoot: projectRoot,
        ),
      );
      job.finishSuccess();
      return AndroidApkExportResult(
        success: true,
        message: 'APK 준비됨',
        apkPath: destPath,
      );
    }

    final List<String> flavorArgs =
        await AndroidGradleFlavorProbe.flutterBuildApkExtraArgs(projectRoot);
    if (flavorArgs.isNotEmpty) {
      job.appendLine(
        '▌ ${AndroidGradleFlavorProbe.koFlavorHint(await AndroidGradleFlavorProbe.listProductFlavors(projectRoot), flavorArgs)}',
      );
    }

    var result = await attempt(flavorArgs);
    if (result.success) return result;

    final String failLog = job.log.join('\n');
    if (await _maybeRunAndroidApkAutopilot(
      job: job,
      projectRoot: projectRoot,
      logText: failLog,
    )) {
      job.appendLine('▌ 자동 복구 후 APK 빌드 1회 재시도…');
      result = await attempt(AndroidApkAutopilot.suggestedBuildFlags(failLog));
      if (result.success) return result;
    }

    _appendAndroidApkFailureGuidance(job, job.log.join('\n'));
    job.finishFailed();
    return result;
  } catch (e) {
    job.appendLine('✗ 예외: $e');
    job.finishFailed();
    return AndroidApkExportResult(success: false, message: '$e');
  }
}

Future<String> _plannedExportPath(String projectRoot) async {
  final Directory exportDir = Directory(await androidKakaoExportDirectory());
  if (!await exportDir.exists()) {
    await exportDir.create(recursive: true);
  }
  final String? version = await readPubspecVersionLabel(projectRoot);
  return BuildArtifactPaths.androidKakaoExportApkPath(
    projectRoot,
    versionLabel: version,
  );
}

Future<String> _copyToExportFolder({
  required String projectRoot,
  required String builtApk,
}) async {
  final String destPath = await _plannedExportPath(projectRoot);
  await File(builtApk).copy(destPath);
  await AndroidExportPrefs.instance.rememberExport(
    projectRoot: projectRoot,
    apkPath: destPath,
  );
  return destPath;
}

void _attachSuccessActions(Job job, String destPath, String projectRoot) {
  job.appendLine(
    '▌ Mac: Finder에서 이 **.apk** 파일을 카카오톡 채팅에 끌어다 놓으면 됩니다. '
    '보내는 방법은 Android 탭 → **카톡으로 보내는 방법**.',
  );
  job.setFailureActions(<JobAction>[
    JobAction(
      label: 'Finder에서 APK 보기',
      tag: 'android_export_reveal',
      run: () async {
        await AndroidFolderActions.revealApk(destPath);
      },
    ),
    JobAction(
      label: '보내기 폴더 열기',
      tag: 'android_export_kakao_dir',
      run: () async {
        await AndroidFolderActions.openKakaoExportFolder();
      },
    ),
    JobAction(
      label: 'Gradle 빌드 폴더',
      tag: 'android_export_gradle_dir',
      run: () async {
        await AndroidFolderActions.openProjectBuildOutputs(projectRoot);
      },
    ),
    JobAction(
      label: 'APK 경로 복사',
      tag: 'android_export_copy_path',
      run: () async {
        await Clipboard.setData(ClipboardData(text: destPath));
      },
    ),
    JobAction(
      label: '프로젝트 폴더 열기',
      tag: 'android_export_root2',
      run: () async {
        await Process.run('open', <String>[projectRoot]);
      },
    ),
  ]);
}

Future<String> _resolveFlutterBin(Job job) async {
  final ProcessResult which = await Process.run('which', <String>['flutter']);
  if (which.exitCode == 0) {
    final String p = which.stdout.toString().trim();
    if (p.isNotEmpty) return p;
  }
  const List<String> candidates = <String>[
    '/opt/homebrew/bin/flutter',
    '/usr/local/bin/flutter',
  ];
  for (final String p in candidates) {
    if (await File(p).exists()) return p;
  }
  job.appendLine('✗ PATH에서 flutter 를 찾지 못했어요.');
  throw StateError('flutter not found');
}

Future<bool> _maybeRunAndroidApkAutopilot({
  required Job job,
  required String projectRoot,
  required String logText,
}) async {
  if (!await BuildRoutingPrefs.getAndroidApkAutopilot()) return false;
  if (!AndroidApkAutopilot.isEligible(logText)) return false;
  return AndroidApkAutopilot.attemptRecovery(
    projectRoot: projectRoot,
    logText: logText,
    log: job.appendLine,
  );
}

void _appendAndroidApkFailureGuidance(Job job, String logText) {
  if (failureLogLooksLikeAndroidApkGradleNotProduced(logText)) {
    job.appendLine(
      '▌ **Gradle가 APK를 만들지 못했어요** — pub get / clean / Gradle clean '
      '자동 복구를 이미 시도했을 수 있어요 (프로젝트당 1회).',
    );
    job.appendLine(
      '▌ 확인: Android Studio → SDK Manager, '
      '`flutter doctor`, 프로젝트 `android/` 서명·minSdk.',
    );
    job.appendLine(
      '▌ 터미널에서: `cd` 프로젝트 → `flutter build apk -v` 로 '
      '빨간 오류 줄을 본 뒤 고치고 **다시 시도**를 누르세요.',
    );
    job.appendLine('▌ 무한 자동 재시도는 하지 않습니다 — 서명·SDK 오류는 수동 수정이 필요해요.');
  }
}
