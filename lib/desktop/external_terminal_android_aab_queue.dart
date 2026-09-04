import 'dart:async';

import 'package:flutter/material.dart';

import 'agent_live_context.dart';
import 'android_export_prefs.dart';
import 'build_artifact_paths.dart';
import 'deploy_track_store.dart';
import 'external_terminal_android_aab.dart';
import 'external_terminal_log_mirror.dart';
import 'external_terminal_runner.dart';
import 'jobs.dart';
import 'project_display_name.dart';
import 'terminal_ram_gate.dart';

class AndroidAabTerminalRequest {
  AndroidAabTerminalRequest({
    required this.jobId,
    required this.projectRoot,
    required this.exportAabPath,
    this.extraFlutterArgs = const <String>[],
  });

  final String jobId;
  final String projectRoot;
  final String exportAabPath;
  final List<String> extraFlutterArgs;

  String get projectLabel => projectRoot.split('/').last;
  String get terminalScriptLabel =>
      BuildArtifactPaths.androidExportFileStem(projectRoot);

  Future<String> displayTitle() =>
      ProjectDisplayName.resolveForAndroid(projectRoot);
}

/// One Terminal AAB job at a time.
class ExternalTerminalAndroidAabQueue extends ChangeNotifier {
  ExternalTerminalAndroidAabQueue._();
  static final ExternalTerminalAndroidAabQueue instance =
      ExternalTerminalAndroidAabQueue._();

  AndroidAabTerminalRequest? _active;
  bool _pumping = false;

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
    required String exportAabPath,
    List<String> extraFlutterArgs = const <String>[],
  }) async {
    return instance._startJob(
      AndroidAabTerminalRequest(
        jobId: job.id,
        projectRoot: projectRoot,
        exportAabPath: exportAabPath,
        extraFlutterArgs: extraFlutterArgs,
      ),
    );
  }

  Future<ExternalTerminalJob?> _startJob(AndroidAabTerminalRequest req) async {
    final Job? job = _job(req.jobId);
    if (job == null || job.wasCancelled) return null;

    final bool ramOk = await TerminalRamGate.ensureSafeToLaunchTerminal(job);
    if (!ramOk || job.wasCancelled) return null;

    final bool lightHandoff =
        await TerminalRamGate.shouldUseLightTerminalHandoff(
          projectRoot: req.projectRoot,
        );

    _active = req;
    notifyListeners();
    final String appTitle = await req.displayTitle();

    AgentLiveContext.beginJob(
      job,
      terminalLogPath: ExternalTerminalAndroidAab.logPathFor(
        req.terminalScriptLabel,
      ),
      projectRoot: req.projectRoot,
    );

    job.setExternalTerminalMonitor(
      active: true,
      phase: 'Terminal Play Store AAB 빌드…',
    );

    if (lightHandoff) {
      job.appendLine('▌ **RAM 절약 모드** — Terminal 로그는 거의 읽지 않습니다.');
    }

    final String execLine = ExternalTerminalAndroidAab.execLineFor(
      req.terminalScriptLabel,
    );
    job.appendLine('▌ Play Store AAB Terminal — $appTitle');
    job.appendLine('▌ 터미널 한 줄 실행: $execLine');
    job.appendLine('▌ Cursor 자가 진단: ${AgentLiveContext.globalMarkdownPath}');

    final ExternalTerminalJob? ext = await ExternalTerminalAndroidAab.launch(
      projectRoot: req.projectRoot,
      exportAabPath: req.exportAabPath,
      extraFlutterArgs: req.extraFlutterArgs,
      log: lightHandoff ? null : job.appendLine,
    );

    _active = null;
    notifyListeners();
    return ext;
  }

  static Future<bool> watchUntilDone({
    required Job job,
    required ExternalTerminalJob ext,
    required String exportAabPath,
    required String projectRoot,
  }) async {
    final bool lightHandoff =
        await TerminalRamGate.shouldUseLightTerminalHandoff(
          projectRoot: projectRoot,
        );

    bool succeeded = false;
    if (lightHandoff) {
      await for (final ExternalTerminalTick tick in ext.watch(
        interval: const Duration(seconds: 5),
        timeout: const Duration(minutes: 60),
      )) {
        if (job.wasCancelled) {
          succeeded = false;
          break;
        }
        ExternalTerminalLogMirror.mirrorLines(
          job,
          tick.newLogLines,
          lightHandoff: true,
        );
        if (!tick.isDone) continue;
        succeeded = tick.succeeded;
        break;
      }
    } else {
      await for (final ExternalTerminalTick tick in ext.watch(
        interval: const Duration(milliseconds: 1500),
        timeout: const Duration(minutes: 60),
      )) {
        if (job.wasCancelled) {
          succeeded = false;
          break;
        }
        ExternalTerminalLogMirror.mirrorLines(job, tick.newLogLines);
        if (!tick.isDone) continue;
        succeeded = tick.succeeded;
        break;
      }
    }

    await AgentLiveContext.recordTerminalOutcome(
      job: job,
      terminalLogPath: ext.logPath,
      succeeded: succeeded,
      exitCode: succeeded ? 0 : 1,
      projectRoot: projectRoot,
    );

    if (succeeded) {
      await AndroidExportPrefs.instance.rememberAabExport(
        projectRoot: projectRoot,
        aabPath: exportAabPath,
      );
      await DeployTrackStore.instance.recordDeploy(
        projectRoot: projectRoot,
        platform: DeployPlatform.android,
        localVersionLabel: await deployLocalVersionLabel(projectRoot),
        success: true,
        routeLabel: 'terminal_aab',
      );
    }

    return succeeded;
  }
}
