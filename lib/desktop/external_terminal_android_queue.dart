import 'dart:async';

import 'package:flutter/material.dart';

import 'build_routing_prefs.dart';
import 'build_artifact_paths.dart';
import 'terminal_ram_gate.dart';
import 'android_export_prefs.dart';
import 'android_jvm_align_patch.dart';
import 'failure_patterns.dart';
import 'deploy_track_store.dart';
import 'external_terminal_android_apk.dart';
import 'external_terminal_log_mirror.dart';
import 'external_terminal_runner.dart';
import 'jobs.dart';
import 'project_display_name.dart';

class _AndroidApkQueued {
  _AndroidApkQueued({required this.req, required this.completer});

  final AndroidApkTerminalRequest req;
  final Completer<ExternalTerminalJob?> completer;
}

enum AndroidTerminalJobKind { kakaoExport, deviceInstall }

class AndroidApkTerminalRequest {
  AndroidApkTerminalRequest({
    required this.jobId,
    required this.projectRoot,
    required this.exportApkPath,
    this.kind = AndroidTerminalJobKind.kakaoExport,
    this.adbSerial,
    this.applicationId,
    this.deviceNameHint,
    this.alsoExportKakao = true,
    this.extraFlutterArgs = const <String>[],
    this.deployBatchQueue = false,
  });

  final String jobId;
  final String projectRoot;
  final String exportApkPath;
  final AndroidTerminalJobKind kind;
  final String? adbSerial;
  final String? applicationId;
  final String? deviceNameHint;
  final bool alsoExportKakao;
  final List<String> extraFlutterArgs;
  final bool deployBatchQueue;

  String get projectLabel => projectRoot.split('/').last;
  String get terminalScriptLabel =>
      BuildArtifactPaths.androidExportFileStem(projectRoot);

  Future<String> displayTitle() =>
      ProjectDisplayName.resolveForAndroid(projectRoot);
}

/// One Terminal Android job at a time; opens Terminal immediately (RAM sample only).
class ExternalTerminalAndroidApkQueue extends ChangeNotifier {
  ExternalTerminalAndroidApkQueue._();
  static final ExternalTerminalAndroidApkQueue instance =
      ExternalTerminalAndroidApkQueue._();

  final List<_AndroidApkQueued> _pending = <_AndroidApkQueued>[];
  AndroidApkTerminalRequest? _active;
  bool _pumping = false;

  int get pendingCount => _pending.length;
  bool get isBusy => _active != null || _pumping;

  Job? _job(String id) {
    for (final Job j in JobController.instance.jobs) {
      if (j.id == id) return j;
    }
    return null;
  }

  static Future<ExternalTerminalJob?> acquireLaunchSlot({
    required Job job,
    required String projectRoot,
    required String exportApkPath,
    List<String> extraFlutterArgs = const <String>[],
    bool deployBatchQueue = false,
  }) async {
    return _enqueue(
      job: job,
      req: AndroidApkTerminalRequest(
        jobId: job.id,
        projectRoot: projectRoot,
        exportApkPath: exportApkPath,
        extraFlutterArgs: extraFlutterArgs,
        deployBatchQueue: deployBatchQueue,
      ),
    );
  }

  static Future<bool> enqueueDeviceInstall({
    required Job job,
    required String projectRoot,
    required String adbSerial,
    required String exportApkPath,
    String? applicationId,
    bool alsoExportKakao = true,
    String? deviceNameHint,
    bool deployBatchQueue = false,
  }) async {
    final ExternalTerminalJob? ext = await _enqueue(
      job: job,
      req: AndroidApkTerminalRequest(
        jobId: job.id,
        projectRoot: projectRoot,
        exportApkPath: exportApkPath,
        kind: AndroidTerminalJobKind.deviceInstall,
        adbSerial: adbSerial,
        applicationId: applicationId,
        deviceNameHint: deviceNameHint,
        alsoExportKakao: alsoExportKakao,
        deployBatchQueue: deployBatchQueue,
      ),
    );
    return ext != null;
  }

  static Future<ExternalTerminalJob?> _enqueue({
    required Job job,
    required AndroidApkTerminalRequest req,
  }) async {
    final String appTitle = await req.displayTitle();
    if (!req.deployBatchQueue) {
      job.appendLine(
        '▌ Android Terminal 즉시 실행 — $appTitle · '
        '${req.adbSerial ?? "adb"}',
      );
      return instance._startJob(req);
    }

    final bool serialPref = await BuildRoutingPrefs.getSerialTerminalInstalls();
    if (!serialPref) {
      job.appendLine('▌ Android Terminal 즉시 실행 — 설치 대기열 설정이 꺼져 있어요.');
      return instance._startJob(req);
    }

    final Completer<ExternalTerminalJob?> completer =
        Completer<ExternalTerminalJob?>();
    final bool mustWait = instance.isBusy || instance.pendingCount > 0;
    if (mustWait) {
      final int pos = instance.pendingCount + 1;
      job.setInstallQueueWait(true);
      job.appendLine(
        '▌ Android Terminal **대기열** ($pos번째) — 앞 작업이 끝나면 자동 시작 '
        '(⏸ 대기, 오류 아님).',
      );
    } else {
      job.appendLine('▌ Android Terminal 대기열 — $appTitle · 곧 시작…');
    }
    instance._pending.add(_AndroidApkQueued(req: req, completer: completer));
    instance.notifyListeners();
    unawaited(instance._pump());
    return completer.future;
  }

  void onJobCancelled(String jobId) {
    for (int i = _pending.length - 1; i >= 0; i--) {
      if (_pending[i].req.jobId == jobId) {
        if (!_pending[i].completer.isCompleted) {
          _pending[i].completer.complete(null);
        }
        _pending.removeAt(i);
      }
    }
    notifyListeners();
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_pending.isNotEmpty) {
        final _AndroidApkQueued item = _pending.removeAt(0);
        final Job? job = _job(item.req.jobId);
        if (job == null || job.wasCancelled) {
          if (!item.completer.isCompleted) item.completer.complete(null);
          continue;
        }
        job.setInstallQueueWait(false);
        _active = item.req;
        notifyListeners();
        final ExternalTerminalJob? ext = await _startJob(item.req);
        if (ext != null &&
            item.req.kind == AndroidTerminalJobKind.deviceInstall) {
          final bool ok = await watchUntilDone(job: job, ext: ext);
          if (!job.wasCancelled) {
            if (ok) {
              await AndroidExportPrefs.instance.rememberExport(
                projectRoot: item.req.projectRoot,
                apkPath: item.req.exportApkPath,
              );
              await DeployTrackStore.instance.recordDeploy(
                projectRoot: item.req.projectRoot,
                platform: DeployPlatform.android,
                localVersionLabel: await deployLocalVersionLabel(
                  item.req.projectRoot,
                ),
                success: true,
                routeLabel: 'terminal_device',
              );
              job.appendLine('✓ Terminal APK 빌드·폰 설치 완료');
              job.finishSuccess();
            } else {
              final String joined = job.log.join('\n');
              if (failureLogLooksLikeAndroidJvmTargetMismatch(joined)) {
                await AndroidJvmAlignPatch.applyIfNeeded(
                  projectRoot: item.req.projectRoot,
                  log: job.appendLine,
                );
                job.appendLine(
                  '▌ **JVM 1.8 vs Kotlin 21** — 위 패치 후 '
                  '「Android 폰 설치」를 다시 실행하세요.',
                );
              }
              job.appendLine('✗ Terminal APK 빌드·폰 설치 실패');
              job.finishFailed();
            }
          }
        }
        if (!item.completer.isCompleted) item.completer.complete(ext);
        _active = null;
        notifyListeners();
      }
    } finally {
      _pumping = false;
    }
  }

  Future<ExternalTerminalJob?> _startJob(AndroidApkTerminalRequest req) async {
    final Job? job = _job(req.jobId);
    if (job == null || job.wasCancelled) return null;

    final bool ramOk = await TerminalRamGate.ensureSafeToLaunchTerminal(
      job,
      deployBatchQueue: req.deployBatchQueue,
    );
    if (!ramOk || job.wasCancelled) {
      return null;
    }

    final bool lightHandoff =
        await TerminalRamGate.shouldUseLightTerminalHandoff(
          projectRoot: req.projectRoot,
        );

    job.setExternalTerminalMonitor(
      active: true,
      phase: req.kind == AndroidTerminalJobKind.deviceInstall
          ? 'Terminal APK 빌드·폰 설치…'
          : 'Terminal APK 빌드 시작…',
    );

    if (lightHandoff) {
      job.appendLine(
        '▌ **RAM 절약 모드** — Terminal 로그는 거의 읽지 않습니다. '
        'Terminal 창을 확인하세요.',
      );
    }

    final String execLine = ExternalTerminalAndroidApk.execLineFor(
      req.terminalScriptLabel,
    );
    job.appendLine('▌ 터미널 한 줄 실행: $execLine');
    job.appendLine('▌ 작업 서랍 → **터미널 명령 복사** 로 같은 명령을 복사할 수 있어요.');

    return ExternalTerminalAndroidApk.launch(
      projectRoot: req.projectRoot,
      exportApkPath: req.exportApkPath,
      extraFlutterArgs: req.extraFlutterArgs,
      adbSerial: req.adbSerial,
      applicationId: req.applicationId,
      deviceNameHint: req.deviceNameHint,
      installToConnectedDevice:
          req.kind == AndroidTerminalJobKind.deviceInstall,
      alsoExportKakao: req.alsoExportKakao,
      log: lightHandoff ? null : job.appendLine,
    );
  }

  static Future<bool> watchUntilDone({
    required Job job,
    required ExternalTerminalJob ext,
  }) async {
    final bool lightHandoff =
        await TerminalRamGate.shouldUseLightTerminalHandoff(
          projectRoot: job.canonicalProjectRoot,
        );

    if (lightHandoff) {
      await for (final ExternalTerminalTick tick in ext.watch(
        interval: const Duration(seconds: 5),
        timeout: const Duration(minutes: 45),
      )) {
        if (job.wasCancelled) return false;
        ExternalTerminalLogMirror.mirrorLines(
          job,
          tick.newLogLines,
          lightHandoff: true,
        );
        if (!tick.isDone) continue;
        return tick.succeeded;
      }
      return false;
    }

    await for (final ExternalTerminalTick tick in ext.watch(
      interval: const Duration(milliseconds: 1500),
    )) {
      if (job.wasCancelled) return false;
      ExternalTerminalLogMirror.mirrorLines(job, tick.newLogLines);
      if (!tick.isDone) continue;
      return tick.succeeded;
    }
    return false;
  }
}
