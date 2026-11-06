import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'agent_diagnostic_bundle.dart';
import 'android_aab_locator.dart';
import 'android_aab_validator.dart';
import 'android_apk_autopilot.dart';
import 'android_build_memory_gate.dart';
import 'android_export_prefs.dart';
import 'android_folder_actions.dart';
import 'android_gradle_flavors.dart';
import 'android_project.dart';
import 'build_artifact_paths.dart';
import 'build_routing_prefs.dart';
import 'deploy_track_store.dart';
import 'external_terminal_android_aab.dart';
import 'external_terminal_android_aab_queue.dart';
import 'external_terminal_runner.dart';
import 'failure_patterns.dart';
import 'job_auto_retry.dart';
import 'job_retry.dart';
import 'jobs.dart';
import 'project_display_name.dart';
import 'terminal_job_commands.dart';

Future<String> androidPlayStoreExportDirectory() =>
    BuildArtifactPaths.androidPlayStoreExportDirectory();

class AndroidAabExportResult {
  const AndroidAabExportResult({
    required this.success,
    required this.message,
    this.aabPath,
    this.usedTerminal = false,
    this.validation,
  });

  final bool success;
  final String message;
  final String? aabPath;
  final bool usedTerminal;
  final AndroidAabValidationResult? validation;
}

Future<AndroidAabExportResult> checkAndroidAabExportAllowed(
  String projectRoot,
) async {
  final AndroidProjectCheck check = await inspectAndroidProject(projectRoot);
  if (!check.canBuildApk) {
    return AndroidAabExportResult(
      success: false,
      message: '${check.headlineKo}\n${check.detailKo}',
    );
  }
  return AndroidAabExportResult(success: true, message: check.detailKo);
}

Future<AndroidAabExportResult> buildAndExportAndroidAabForPlayStore({
  required String projectRoot,
  Job? attachJob,
  String? exportAabPathOverride,
  List<String> extraFlutterArgs = const <String>[],
}) async {
  final AndroidProjectCheck check = await inspectAndroidProject(projectRoot);
  if (!check.canBuildApk) {
    return AndroidAabExportResult(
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
        title: '$appTitle · Play Store AAB',
        subtitle: 'Android',
      );
  job.bindProjectRoot(projectRoot);
  TerminalJobCommands.ensureCopyTerminalAction(job);

  job.setRetrySpec(
    JobRetrySpec(
      kind: JobRetryKind.androidAabExport,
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
        '▌ **Terminal 전용 정책** — Gradle/AAB 빌드는 Terminal에서만 실행합니다.',
      );
    } else {
      job.appendLine('▌ Mac RAM이 낮음 — **Terminal**에서 AAB를 빌드합니다.');
      unawaited(showAndroidRoutedToTerminalSnack());
    }
    return _buildViaTerminal(
      job,
      projectRoot,
      exportAabPath: exportAabPathOverride,
      extraFlutterArgs: extraFlutterArgs,
    );
  }

  job.appendLine('▌ ${check.detailKo}');
  return _buildInApp(
    job,
    projectRoot,
    exportAabPathOverride: exportAabPathOverride,
    extraFlutterArgs: extraFlutterArgs,
  );
}

Future<AndroidAabExportResult> _buildViaTerminal(
  Job job,
  String projectRoot, {
  String? exportAabPath,
  List<String> extraFlutterArgs = const <String>[],
}) async {
  final String destPath =
      exportAabPath ?? await _plannedExportPath(projectRoot);
  for (final String line in BuildArtifactPaths.summaryLines(
    projectRoot: projectRoot,
    kind: 'Android AAB (Terminal · Play Store)',
    exportAabPath: destPath,
  )) {
    job.appendLine(line);
  }

  Future<AndroidAabExportResult> runOnce(List<String> extraFlags) async {
    job.setExternalTerminalMonitor(active: true, phase: 'Terminal에서 AAB 빌드 중…');

    final ExternalTerminalJob? ext =
        await ExternalTerminalAndroidAabQueue.acquireLaunchSlot(
          job: job,
          projectRoot: projectRoot,
          exportAabPath: destPath,
          extraFlutterArgs: <String>[...extraFlutterArgs, ...extraFlags],
        );

    if (ext == null) {
      job.setExternalTerminalMonitor(active: false);
      job.appendLine('✗ Terminal 창을 열지 못했어요.');
      return const AndroidAabExportResult(
        success: false,
        message: 'Terminal을 열지 못했어요.',
        usedTerminal: true,
      );
    }

    job.appendLine('▌ Terminal 로그를 읽는 중…');
    final bool succeeded = await ExternalTerminalAndroidAabQueue.watchUntilDone(
      job: job,
      ext: ext,
      exportAabPath: destPath,
      projectRoot: projectRoot,
    );
    job.setExternalTerminalMonitor(active: false);

    if (job.wasCancelled) {
      return const AndroidAabExportResult(
        success: false,
        message: '사용자가 취소했어요.',
        usedTerminal: true,
      );
    }

    if (succeeded && await File(destPath).exists()) {
      final AndroidAabValidationResult validation =
          await AndroidAabValidator.validate(destPath);
      job.appendLine('▌ ${validation.summaryKo}');
      if (!validation.ok) {
        _attachCursorDiagnosisActions(job, projectRoot);
        job.finishFailed();
        return AndroidAabExportResult(
          success: false,
          message: validation.summaryKo,
          aabPath: destPath,
          usedTerminal: true,
          validation: validation,
        );
      }

      JobAutoRetry.clearLedgerFor(
        JobRetrySpec(
          kind: JobRetryKind.androidAabExport,
          projectRoot: projectRoot,
        ),
      );
      job.appendLine('✓ Play Store AAB 준비 완료 (Terminal)');
      job.appendLine('▌ 파일: $destPath');
      _attachSuccessActions(job, destPath, projectRoot);
      await AndroidFolderActions.revealAab(destPath);
      job.finishSuccess();
      return AndroidAabExportResult(
        success: true,
        message: 'AAB 준비됨 (Terminal)',
        aabPath: destPath,
        usedTerminal: true,
        validation: validation,
      );
    }

    _appendAabFailureGuidance(job, job.log.join('\n'));
    _attachCursorDiagnosisActions(job, projectRoot);
    job.appendLine('✗ Terminal AAB 빌드 실패 — 로그를 확인하세요.');
    job.finishFailed();
    return const AndroidAabExportResult(
      success: false,
      message: 'Terminal AAB 빌드 실패',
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
    job.appendLine('▌ 자동 복구 후 Terminal AAB 빌드 1회 재시도…');
    result = await runOnce(AndroidApkAutopilot.suggestedBuildFlags(failLog));
    if (result.success) return result;
  }

  _appendAabFailureGuidance(job, job.log.join('\n'));
  _attachCursorDiagnosisActions(job, projectRoot);
  job.finishFailed();
  return AndroidAabExportResult(
    success: false,
    message: 'Terminal AAB 빌드 실패',
    usedTerminal: true,
  );
}

Future<AndroidAabExportResult> _buildInApp(
  Job job,
  String projectRoot, {
  String? exportAabPathOverride,
  List<String> extraFlutterArgs = const <String>[],
}) async {
  final String destPreview =
      exportAabPathOverride ?? await _plannedExportPath(projectRoot);

  job.setFailureActions(<JobAction>[
    JobAction(
      label: '프로젝트 폴더 열기',
      tag: 'android_aab_export_root',
      run: () async {
        await Process.run('open', <String>[projectRoot]);
      },
    ),
    JobAction(
      label: 'Terminal에서 AAB 빌드',
      tag: 'android_aab_terminal_fallback',
      run: () async {
        await buildAndExportAndroidAabForPlayStore(projectRoot: projectRoot);
      },
    ),
    JobAction(
      label: 'Cursor 진단 복사',
      tag: 'android_aab_cursor_bundle',
      run: () async {
        final String bundle =
            await AgentDiagnosticBundle.buildClipboardBundle();
        await Clipboard.setData(ClipboardData(text: bundle));
      },
    ),
  ]);

  try {
    for (final String line in BuildArtifactPaths.summaryLines(
      projectRoot: projectRoot,
      kind: 'Android AAB (앱 안 · Play Store)',
      exportAabPath: destPreview,
    )) {
      job.appendLine(line);
    }
    job.appendLine(
      '▌ `flutter build appbundle --release` — Play Console 업로드용 AAB.',
    );

    final String flutterPath = await _resolveFlutterBin(job);

    Future<AndroidAabExportResult> attempt(List<String> extraFlags) async {
      final List<String> args = <String>[
        'build',
        'appbundle',
        '--release',
        ...extraFlutterArgs,
        ...extraFlags,
      ];
      final int code = await job.run(
        flutterPath,
        args,
        workingDirectory: projectRoot,
      );

      final String? builtAab = await findBuiltReleaseAab(projectRoot);
      if (builtAab != null && code != 0) {
        job.appendLine(
          '▌ Flutter exit $code 이지만 **AAB 파일은 생성됨** '
          '(${builtAab.split('/').last}) — 계속 진행합니다.',
        );
      }

      if (code != 0 && builtAab == null) {
        final String joined = job.log.join('\n');
        if (failureLogLooksLikeAndroidSdkMissing(joined)) {
          job.appendLine(
            '▌ Android SDK / 라이선스: Android Studio → SDK Manager 또는 '
            '`flutter doctor --android-licenses`',
          );
        }
        job.appendLine('✗ flutter build appbundle 실패 (exit $code)');
        return AndroidAabExportResult(
          success: false,
          message: 'flutter build appbundle 실패 (exit $code)',
        );
      }

      if (builtAab == null) {
        job.appendLine('✗ 빌드 후 AAB 파일을 찾지 못했어요.');
        return const AndroidAabExportResult(
          success: false,
          message: 'AAB 파일 없음',
        );
      }

      final String destPath = await _copyToExportFolder(
        projectRoot: projectRoot,
        builtAab: builtAab,
        destOverride: exportAabPathOverride,
      );

      final AndroidAabValidationResult validation =
          await AndroidAabValidator.validate(destPath);
      job.appendLine('▌ ${validation.summaryKo}');
      if (!validation.ok) {
        _attachCursorDiagnosisActions(job, projectRoot);
        job.finishFailed();
        return AndroidAabExportResult(
          success: false,
          message: validation.summaryKo,
          aabPath: destPath,
          validation: validation,
        );
      }

      await DeployTrackStore.instance.recordDeploy(
        projectRoot: projectRoot,
        platform: DeployPlatform.android,
        localVersionLabel: await deployLocalVersionLabel(projectRoot),
        sourceModifiedAt: await deploySourceModifiedAt(projectRoot),
        success: true,
        routeLabel: 'in_app_aab',
      );

      job.appendLine('✓ Play Store AAB 준비 완료');
      job.appendLine('▌ 파일: $destPath');
      _attachSuccessActions(job, destPath, projectRoot);
      await AndroidFolderActions.revealAab(destPath);
      JobAutoRetry.clearLedgerFor(
        JobRetrySpec(
          kind: JobRetryKind.androidAabExport,
          projectRoot: projectRoot,
        ),
      );
      job.finishSuccess();
      return AndroidAabExportResult(
        success: true,
        message: 'AAB 준비됨',
        aabPath: destPath,
        validation: validation,
      );
    }

    final List<String> flavorArgs =
        await AndroidGradleFlavorProbe.flutterBuildAppbundleExtraArgs(
          projectRoot,
        );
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
      job.appendLine('▌ 자동 복구 후 AAB 빌드 1회 재시도…');
      result = await attempt(AndroidApkAutopilot.suggestedBuildFlags(failLog));
      if (result.success) return result;
    }

    _appendAabFailureGuidance(job, job.log.join('\n'));
    _attachCursorDiagnosisActions(job, projectRoot);
    job.finishFailed();
    return result;
  } catch (e) {
    job.appendLine('✗ 예외: $e');
    _attachCursorDiagnosisActions(job, projectRoot);
    job.finishFailed();
    return AndroidAabExportResult(success: false, message: '$e');
  }
}

Future<String> _plannedExportPath(String projectRoot) async {
  final Directory exportDir = Directory(
    await androidPlayStoreExportDirectory(),
  );
  if (!await exportDir.exists()) {
    await exportDir.create(recursive: true);
  }
  final String? version = await readPubspecVersionLabel(projectRoot);
  return BuildArtifactPaths.androidPlayStoreExportAabPath(
    projectRoot,
    versionLabel: version,
  );
}

Future<String> _copyToExportFolder({
  required String projectRoot,
  required String builtAab,
  String? destOverride,
}) async {
  final String destPath = destOverride ?? await _plannedExportPath(projectRoot);
  if (!builtAab.endsWith('.aab')) {
    throw StateError('AAB 빌드에서 APK 산출물이 감지됐어요: $builtAab');
  }
  if (!destPath.endsWith('.aab')) {
    throw StateError('Play Store AAB 저장 경로는 .aab 로 끝나야 해요: $destPath');
  }
  await File(builtAab).copy(destPath);
  await AndroidExportPrefs.instance.rememberAabExport(
    projectRoot: projectRoot,
    aabPath: destPath,
  );
  return destPath;
}

void _attachSuccessActions(Job job, String destPath, String projectRoot) {
  job.appendLine('▌ Play Console → 프로덕션(또는 내부 테스트) → **새 버전** → 이 `.aab` 업로드.');
  job.setFailureActions(<JobAction>[
    JobAction(
      label: 'Finder에서 AAB 보기',
      tag: 'android_aab_reveal',
      run: () async {
        await AndroidFolderActions.revealAab(destPath);
      },
    ),
    JobAction(
      label: 'Play Store 폴더 열기',
      tag: 'android_aab_export_dir',
      run: () async {
        await AndroidFolderActions.openPlayStoreExportFolder();
      },
    ),
    JobAction(
      label: 'AAB 경로 복사',
      tag: 'android_aab_copy_path',
      run: () async {
        await Clipboard.setData(ClipboardData(text: destPath));
      },
    ),
    JobAction(
      label: 'Gradle 빌드 폴더',
      tag: 'android_aab_gradle_dir',
      run: () async {
        await AndroidFolderActions.openProjectBuildOutputs(projectRoot);
      },
    ),
    JobAction(
      label: 'Play 업로드 안내',
      tag: 'android_aab_play_help',
      run: () async {
        await Process.run('open', <String>['https://play.google.com/console']);
      },
    ),
  ]);
}

void _attachCursorDiagnosisActions(Job job, String projectRoot) {
  job.appendLine(
    '▌ Cursor 자가 진단: 작업 서랍 → **Cursor 진단 복사** 또는 '
    '`~/Library/Logs/Delete Fix/agent_live_context.md`',
  );
  final List<JobAction> existing = job.failureActions;
  if (existing.any((JobAction a) => a.tag == 'android_aab_cursor_bundle')) {
    return;
  }
  job.setFailureActions(<JobAction>[
    ...existing,
    JobAction(
      label: 'Cursor 진단 복사',
      tag: 'android_aab_cursor_bundle',
      run: () async {
        final String bundle =
            await AgentDiagnosticBundle.buildClipboardBundle();
        await Clipboard.setData(ClipboardData(text: bundle));
      },
    ),
    JobAction(
      label: 'Terminal에서 AAB 재시도',
      tag: 'android_aab_retry_terminal',
      run: () async {
        await buildAndExportAndroidAabForPlayStore(projectRoot: projectRoot);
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

void _appendAabFailureGuidance(Job job, String logText) {
  if (failureLogLooksLikeAndroidAabGradleNotProduced(logText) ||
      failureLogLooksLikeAndroidApkGradleNotProduced(logText)) {
    job.appendLine('▌ **Gradle가 AAB를 만들지 못했어요** — pub get / clean 후 다시 시도하세요.');
    job.appendLine(
      '▌ 확인: `flutter doctor`, Android 서명·minSdk, Play Console 앱 ID.',
    );
    job.appendLine(
      '▌ 터미널: `flutter build appbundle -v` 로 빨간 오류를 고친 뒤 '
      '**다시 시도**를 누르세요.',
    );
  }
  if (failureLogLooksLikeAndroidSdkMissing(logText)) {
    job.appendLine(
      '▌ Android SDK 없음 — Android Studio SDK Manager 또는 '
      '`flutter doctor --android-licenses`',
    );
  }
}

/// Clipboard one-liner for manual Terminal AAB build.
Future<String> buildPlayStoreAabTerminalClipboard({
  required String projectRoot,
  required String exportAabPath,
  List<String> extraFlutterArgs = const <String>[],
}) async {
  return ExternalTerminalAndroidAab.execLineFor(
    BuildArtifactPaths.androidExportFileStem(projectRoot),
  );
}
