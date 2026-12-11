import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'app_navigator.dart';
import 'build_routing_prefs.dart';
import 'agent_live_context.dart';
import 'developer_problem_guide.dart';
import 'external_terminal_log_mirror.dart';
import 'external_terminal_runner.dart';
import 'failure_patterns.dart';
import 'ios_build_duration_budget.dart';
import 'ios_runner_bundle_patch.dart';
import 'job_retry.dart';
import 'jobs.dart';
import 'last_known_iphone_per_project.dart';
import 'native_apple_build.dart';
import 'silent_log.dart';
import 'build_route_memory.dart';
import 'ios_install_route_memory.dart';
import 'ios_terminal_build_orchestrator.dart';
import 'project_build_fast_path.dart';
import 'terminal_build_log_diagnosis.dart';
import 'terminal_job_commands.dart';
import 'terminal_ram_gate.dart';

/// One Terminal.app build+install pipeline (serialized — never parallel).
class TerminalInstallRequest {
  TerminalInstallRequest({
    required this.jobId,
    required this.projectRoot,
    required this.deviceId,
    required this.bundleId,
    this.deviceNameHint,
    this.siblingBundleSuffix,
    this.productNameHint,
    this.nativeIos = false,
    this.deployBatchQueue = false,
  });

  final String jobId;
  final String projectRoot;
  final String deviceId;
  final String bundleId;
  final String? deviceNameHint;
  final String? siblingBundleSuffix;
  final String? productNameHint;
  final bool nativeIos;
  final bool deployBatchQueue;

  String get projectLabel => projectRoot.split('/').last;
}

/// Runs external Terminal iOS installs **one at a time** with job-drawer queue UI.
class ExternalTerminalInstallQueue extends ChangeNotifier {
  ExternalTerminalInstallQueue._();
  static final ExternalTerminalInstallQueue instance =
      ExternalTerminalInstallQueue._();

  final List<TerminalInstallRequest> _pending = <TerminalInstallRequest>[];
  TerminalInstallRequest? _active;
  bool _pumping = false;

  List<TerminalInstallRequest> get pending => List.unmodifiable(_pending);
  TerminalInstallRequest? get active => _active;
  int get pendingCount => _pending.length;
  bool get isBusy => _active != null || _pumping;

  @visibleForTesting
  static bool shouldStartImmediately({
    required bool deployBatchQueue,
    required bool queueBusy,
    required int pendingCount,
  }) => !deployBatchQueue && !queueBusy && pendingCount == 0;

  static void attachFailureReportFromFullLog(Job job, String fullLog) {
    DeveloperProblemGuide.attachToJob(job, fullLog);
  }

  Job? _job(String id) {
    for (final Job j in JobController.instance.jobs) {
      if (j.id == id) return j;
    }
    return null;
  }

  /// Find an already-queued or running Terminal request that exactly matches
  /// this install (project + device + bundle + sibling suffix). Used by the
  /// enqueue path to dedup double-taps of 재설치.
  TerminalInstallRequest? _findExisting({
    required String projectRoot,
    required String deviceId,
    required String bundleId,
    required String? suffix,
  }) {
    bool sameKey(TerminalInstallRequest r) {
      if (r.projectRoot != projectRoot) return false;
      if (r.deviceId != deviceId) return false;
      if (r.bundleId != bundleId) return false;
      final String? rs = r.siblingBundleSuffix?.trim();
      return (rs ?? '') == (suffix ?? '');
    }

    if (_active != null && sameKey(_active!)) return _active;
    for (final TerminalInstallRequest r in _pending) {
      if (sameKey(r)) return r;
    }
    return null;
  }

  /// Enqueue (or start immediately) a Terminal install pipeline.
  ///
  /// UX policy:
  /// - Direct per-project Terminal button: launch immediately (no waiting UI).
  /// - Batch deploy queue: keep serialized queue semantics.
  static Future<bool> enqueue({
    required String projectRoot,
    required String deviceId,
    required String bundleId,
    String? deviceNameHint,
    String? siblingBundleSuffix,
    String? productNameHint,
    Job? attachJob,
    bool deployBatchQueue = false,
  }) async {
    // Dedup: if the exact same install (project + device + bundle + suffix)
    // is already active or already in the pending list, surface the existing
    // job instead of spawning a duplicate Terminal window. Without this
    // guard, double-tapping 재설치 spins up two Terminal windows racing
    // for the same iPhone (and they both block each other on iOS install).
    final String? normSuffix = siblingBundleSuffix?.trim();
    final TerminalInstallRequest? existing = instance._findExisting(
      projectRoot: projectRoot,
      deviceId: deviceId,
      bundleId: bundleId,
      suffix: normSuffix,
    );
    if (existing != null) {
      final Job? existingJob = instance._job(existing.jobId);
      if (existingJob != null && !existingJob.wasCancelled) {
        if (attachJob != null && attachJob.id != existing.jobId) {
          attachJob.appendLine(
            '▌ 같은 폰·같은 앱의 Terminal 빌드가 **이미 대기/실행 중**이라 '
            '중복 실행하지 않습니다. 위의 작업을 따라가세요.',
          );
          final bool existingSucceeded = await waitForJobFinished(existingJob);
          if (existingSucceeded) {
            attachJob.finishSuccess();
          } else {
            attachJob.finishFailed();
          }
        }
        await SilentLog.info(
          'terminal_queue',
          'dedup_skipped existing_job=${existing.jobId} '
              'project=${projectRoot.split('/').last}',
        );
        return attachJob == null || attachJob.id == existing.jobId
            ? true
            : attachJob.status == JobStatus.success;
      }
    }

    final bool nativeIos =
        !await isFlutterProjectFolder(projectRoot) &&
        discoverNativeXcodeLayout(projectRoot) != null;
    final Job job =
        attachJob ??
        JobController.instance.add(
          title: 'Terminal 빌드·설치',
          subtitle: projectRoot.split('/').last,
        );
    void onJobUpdate() {
      if (job.wasCancelled) {
        job.removeListener(onJobUpdate);
        instance.onJobCancelled(job.id);
      }
    }

    job.addListener(onJobUpdate);
    job.setRetrySpec(
      JobRetrySpec(
        kind: JobRetryKind.terminalInstall,
        projectRoot: projectRoot,
        bundleId: bundleId,
        deviceId: deviceId,
        deviceDisplayName: deviceNameHint,
        siblingBundleSuffix: siblingBundleSuffix,
        busyIosBundleId: bundleId,
        productNameGuess: productNameHint ?? projectRoot.split('/').last,
        nativeIos: nativeIos,
      ),
    );
    final TerminalInstallRequest req = TerminalInstallRequest(
      jobId: job.id,
      projectRoot: projectRoot,
      deviceId: deviceId,
      bundleId: bundleId,
      deviceNameHint: deviceNameHint,
      siblingBundleSuffix: siblingBundleSuffix,
      productNameHint: productNameHint ?? projectRoot.split('/').last,
      nativeIos: nativeIos,
      deployBatchQueue: deployBatchQueue,
    );

    // Remember this device for future fallback — if the in-app probe later
    // says the iPhone is "not connected" but it's actually still plugged
    // in, the Terminal-build command UI will use this record so the
    // user can copy/run the command anyway.
    unawaited(
      LastKnownIphonePerProject.remember(
        projectRoot: projectRoot,
        deviceId: deviceId,
        deviceName: deviceNameHint,
        bundleId: bundleId,
      ),
    );

    // Per-project / multi-select 「Terminal」 buttons may start immediately
    // only when no other iOS Terminal install is active. CoreDevice is a
    // shared host service; concurrent installs for different apps can leave
    // the tunnel stuck at unavailable/ddiServices=false.
    if (shouldStartImmediately(
      deployBatchQueue: deployBatchQueue,
      queueBusy: instance.isBusy,
      pendingCount: instance.pendingCount,
    )) {
      job.appendLine('▌ Terminal 즉시 실행 — 현재 다른 iPhone 설치가 없어 바로 시작합니다.');
      unawaited(instance._runImmediate(req, job));
      instance.notifyListeners();
      return !job.wasCancelled;
    }

    final bool serialPref = await BuildRoutingPrefs.getSerialTerminalInstalls();
    final bool mustWait = instance.isBusy || instance.pendingCount > 0;

    instance._pending.add(req);
    if (mustWait) {
      final int pos = instance.pendingCount;
      job.setInstallQueueWait(true);
      job.appendLine(
        '▌ Terminal **대기열** ($pos번째) — 앞 Terminal 작업이 끝나면 자동 시작.\n'
        '   노란 ⏸ = 대기 (오류·멈춤 아님). 빨간 ✕ = 대기 취소.\n'
        '   iPhone 설치는 CoreDevice 터널 보호를 위해 앱이 달라도 한 번에 하나만 실행합니다.',
      );
    } else {
      job.appendLine(
        serialPref
            ? '▌ Terminal 대기열 — 곧 시작합니다…'
            : '▌ Terminal 대기열 — iPhone 설치는 설정과 관계없이 한 번에 하나만 실행합니다…',
      );
    }
    instance.notifyListeners();
    unawaited(instance._pump());
    return !job.wasCancelled;
  }

  Future<void> _runImmediate(TerminalInstallRequest req, Job job) async {
    if (job.wasCancelled) return;
    _active = req;
    notifyListeners();
    try {
      job.setInstallQueueWait(false);
      job.bindProjectRoot(req.projectRoot);
      TerminalJobCommands.ensureCopyTerminalAction(job);
      await _runWithOptionalSiblingPatch(job, req);
      _stopPendingJobsForMissingXcodeAccount(job);
    } finally {
      if (_active?.jobId == req.jobId) {
        _active = null;
      }
      notifyListeners();
      if (_pending.isNotEmpty) {
        unawaited(_pump());
      }
    }
  }

  void onJobCancelled(String jobId) {
    _pending.removeWhere((TerminalInstallRequest r) => r.jobId == jobId);
    if (_active?.jobId == jobId) {
      // Active Terminal cannot be stopped from here — user closes Terminal window.
    }
    notifyListeners();
  }

  void _stopPendingJobsForMissingXcodeAccount(
    Job failedJob, {
    String? logText,
  }) {
    final String failureLog = logText ?? failedJob.log.join('\n');
    if (!failureLogLooksLikeIosNoXcodeAccount(failureLog) || _pending.isEmpty) {
      return;
    }
    final List<TerminalInstallRequest> blocked =
        List<TerminalInstallRequest>.from(_pending);
    _pending.clear();
    failedJob.appendLine(
      '▌ Xcode 계정이 필요한 오류라 대기 중인 iPhone 설치를 자동 시작하지 않습니다. '
      '계정을 확인한 뒤 각 앱을 다시 선택해 주세요.',
    );
    for (final TerminalInstallRequest request in blocked) {
      final Job? blockedJob = _job(request.jobId);
      if (blockedJob == null || blockedJob.wasCancelled) continue;
      blockedJob.autoRetryAllowed = false;
      blockedJob.setInstallQueueWait(false);
      blockedJob.appendLine(
        '▌ 앞선 설치에서 Xcode 계정 오류가 확인되어 자동 실행을 건너뛰었습니다. '
        'Xcode → Settings → Accounts를 확인한 뒤 수동으로 다시 시도하세요.',
      );
      blockedJob.finishFailed();
    }
    notifyListeners();
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_pending.isNotEmpty) {
        final TerminalInstallRequest req = _pending.removeAt(0);
        final Job? job = _job(req.jobId);
        if (job == null || job.wasCancelled) continue;

        _active = req;
        job.setInstallQueueWait(false);
        notifyListeners();

        job.bindProjectRoot(req.projectRoot);
        TerminalJobCommands.ensureCopyTerminalAction(job);
        final bool ramOk = await TerminalRamGate.ensureSafeToLaunchTerminal(
          job,
          deployBatchQueue: req.deployBatchQueue,
        );
        if (!ramOk || job.wasCancelled) {
          if (!job.wasCancelled) {
            job.finishFailed();
          }
          continue;
        }
        job.appendLine('▌ Terminal에서 빌드·설치 시작 — ${req.projectLabel}');
        await SilentLog.info(
          'terminal_queue',
          'start job=${req.jobId} project=${req.projectLabel}',
        );

        await _runWithOptionalSiblingPatch(job, req);
        _stopPendingJobsForMissingXcodeAccount(job);

        _active = null;
        notifyListeners();
      }
    } finally {
      _active = null;
      _pumping = false;
      notifyListeners();
    }
  }

  Future<void> _runWithOptionalSiblingPatch(
    Job job,
    TerminalInstallRequest req,
  ) async {
    final String? suffix = req.siblingBundleSuffix?.trim();
    final bool useSibling =
        suffix != null &&
        suffix.isNotEmpty &&
        isValidSiblingBundleSuffix(suffix);

    Future<void> runPipeline() async {
      await _runOneTerminalJob(job, req);
    }

    try {
      if (useSibling) {
        if (req.nativeIos) {
          final NativeXcodeLayout? layout = discoverNativeXcodeLayout(
            req.projectRoot,
          );
          final File? pbx = layout == null
              ? null
              : await resolveNativeMainPbxproj(
                  layout: layout,
                  productNameHint: req.productNameHint,
                );
          if (pbx == null) {
            job.appendLine('✗ 별도 앱: project.pbxproj 를 찾지 못했어요.');
            job.finishFailed();
          } else {
            await withPbxprojSiblingBundleId<void>(
              pbxprojFile: pbx,
              baseBundleId: req.bundleId,
              suffixSegment: suffix,
              log: job.appendLine,
              work: (_) async => runPipeline(),
            );
          }
        } else {
          await withFlutterIosSiblingBundleId<void>(
            projectRoot: req.projectRoot,
            baseBundleId: req.bundleId,
            suffixSegment: suffix,
            log: job.appendLine,
            work: (_) async => runPipeline(),
          );
        }
      } else {
        if (suffix != null && suffix.isNotEmpty) {
          job.appendLine('✗ 별도 앱 접미사 형식 오류 — 영문으로 시작, 영문·숫자만(1~24자).');
          job.finishFailed();
        } else {
          await runPipeline();
        }
      }
    } catch (e) {
      if (!job.wasCancelled) {
        job.appendLine('✗ 별도 앱 pbxproj 패치 실패: $e');
        job.finishFailed();
      }
    }
  }

  Future<void> _runOneTerminalJob(Job job, TerminalInstallRequest req) async {
    final bool lightHandoff =
        await TerminalRamGate.shouldUseLightTerminalHandoff(
          projectRoot: req.projectRoot,
        );

    job.setExternalTerminalMonitor(active: true, phase: 'Terminal 창 실행 중…');

    AgentLiveContext.beginJob(
      job,
      terminalLogPath: ExternalTerminalRunner.logPathFor(req.projectLabel),
      projectRoot: req.projectRoot,
    );

    if (lightHandoff) {
      job.appendLine(
        '▌ **RAM 절약 모드** — Terminal 전체 로그는 **Terminal 창**에서 보세요. '
        '오류·빌드 진행 줄만 **작업 창 + 앱 콘솔**에 표시합니다.',
      );
    }

    final ExternalTerminalJob? ext = await ExternalTerminalRunner.launch(
      projectRoot: req.projectRoot,
      coreDeviceUuid: req.deviceId,
      bundleIdentifier: req.bundleId,
      deviceNameHint: req.deviceNameHint,
      productNameHint: req.productNameHint,
      siblingBundleSuffix: req.siblingBundleSuffix,
      skipHeavyDartPrep: lightHandoff,
      log: lightHandoff ? null : job.appendLine,
    );

    if (job.wasCancelled) {
      await ext?.requestCancel();
      job.setExternalTerminalMonitor(active: false);
      return;
    }

    if (ext == null) {
      job.setExternalTerminalMonitor(active: false);
      job.appendLine('✗ Terminal 창을 열지 못했어요.');
      job.finishFailed();
      return;
    }

    AgentLiveContext.updateTerminalLogPath(ext.logPath);

    AgentLiveContext.beginJob(
      job,
      terminalLogPath: ext.logPath,
      projectRoot: req.projectRoot,
    );

    if (!lightHandoff) {
      job.appendLine(
        '▌ Terminal 출력이 **작업 창(│)** 과 **앱 콘솔(Terminal 태그)** 에 '
        '실시간으로 복사됩니다 — Terminal 창을 안 봐도 진행을 볼 수 있어요.',
      );
    }
    job.setExternalTerminalMonitor(
      active: true,
      phase: lightHandoff ? 'Terminal에서 빌드 중 (앱은 대기만)…' : 'Terminal에서 빌드·설치 중…',
    );

    bool succeeded = false;
    final IosBuildDurationBudgetSnapshot budget =
        await IosBuildDurationBudget.resolve(projectRoot: req.projectRoot);
    if (!job.log.any((String l) => l.contains('긴 빌드 예산'))) {
      job.appendLine(budget.terminalBudgetLogLineKo());
    }

    final ExternalTerminalJob terminalJob = ext;
    job.bindExternalTerminalCancelHandler(terminalJob.requestCancel);
    Future<void> mirrorTick(ExternalTerminalTick tick) async {
      if (job.wasCancelled) return;
      ExternalTerminalLogMirror.mirrorLines(
        job,
        tick.newLogLines,
        lightHandoff: lightHandoff,
        terminalLogPath: terminalJob.logPath,
        projectRoot: req.projectRoot,
      );
    }

    try {
      succeeded = await terminalJob.watchUntilDone(
        initialTimeout: budget.terminalAppWaitBudget,
        interval: lightHandoff
            ? const Duration(seconds: 5)
            : const Duration(milliseconds: 1500),
        onTick: (ExternalTerminalTick tick) {
          unawaited(mirrorTick(tick));
        },
        onExtend: job.appendLine,
      );
    } finally {
      job.bindExternalTerminalCancelHandler(null);
    }

    job.setExternalTerminalMonitor(active: false);

    if (job.wasCancelled) return;

    if (!succeeded) {
      final ({bool isDone, bool succeeded}) terminalResult =
          await terminalJob.pollSentinel();
      if (!terminalResult.isDone) {
        try {
          await terminalJob.requestCancel();
          job.appendLine(
            '▌ 앱의 Terminal 대기 시간이 끝나 실행 여부를 확인할 수 없어 '
            '해당 Terminal 스크립트에 정상 종료를 요청했어요.',
          );
        } catch (_) {
          job.appendLine(
            '⚠ Terminal 종료 요청을 기록하지 못했어요. 실행 상태를 확인해야 합니다.',
          );
        }
      }
      final String fullLogEarly = await ext.readFullLog();
      final String joinedEarly = fullLogEarly.isNotEmpty
          ? fullLogEarly
          : job.log.join('\n');
      if (failureLogLooksLikeTerminalAppWaitBudgetExpired(joinedEarly)) {
        job.appendLine(
          '▌ Delete Fix self-heal: 앱 대기 한도에 걸렸지만 Terminal 로그가 '
          '최근에 갱신됐어요 — **Terminal 창**에서 빌드가 계속될 수 있습니다.',
        );
      }
      if (failureLogLooksLikeIosInstallSucceededLaunchLocked(joinedEarly)) {
        succeeded = true;
        job.appendLine(
          '▌ Terminal · 빌드·설치 완료 · 자동 실행만 폰 잠금으로 실패 '
          '(홈에서 앱 탭 또는 Delete Fix 「실행」)',
        );
      }
    }

    if (succeeded) {
      if (ext.buildRouteId != null && ext.startedAt != null) {
        final int wallSec = DateTime.now().difference(ext.startedAt!).inSeconds;
        await BuildRouteMemory.recordOutcome(
          projectRoot: req.projectRoot,
          bundleId: req.bundleId,
          routeId: ext.buildRouteId!,
          succeeded: true,
          wallSec: wallSec,
        );
      }
      final String fullLogForRoute = await ext.readFullLog();
      final String outcomeLog = fullLogForRoute.isNotEmpty
          ? fullLogForRoute
          : job.log.join('\n');
      final bool alreadyInstalled =
          failureLogLooksLikeIosVersionAlreadyInstalled(outcomeLog);
      job.appendLine(
        alreadyInstalled ? '✓ 이미 최신 버전 설치됨!' : '✓ Terminal 빌드·설치 완료',
      );
      await AgentLiveContext.recordTerminalOutcome(
        job: job,
        terminalLogPath: ext.logPath,
        succeeded: true,
        exitCode: 0,
        projectRoot: req.projectRoot,
      );
      await IosInstallRouteMemory.recordFromTerminalLog(
        projectRoot: req.projectRoot,
        bundleId: req.bundleId,
        deviceId: req.deviceId,
        logText: outcomeLog,
      );
      job.appendLine(
        await ProjectBuildFastPath.formatSummaryKo(
          projectRoot: req.projectRoot,
          bundleId: req.bundleId,
        ),
      );
      job.appendLine(
        await BuildRouteMemory.formatSummaryKo(
          projectRoot: req.projectRoot,
          bundleId: req.bundleId,
        ),
      );
      job.finishSuccess();
    } else {
      if (ext.buildRouteId != null && ext.startedAt != null) {
        final int wallSec = DateTime.now().difference(ext.startedAt!).inSeconds;
        await BuildRouteMemory.recordOutcome(
          projectRoot: req.projectRoot,
          bundleId: req.bundleId,
          routeId: ext.buildRouteId!,
          succeeded: false,
          wallSec: wallSec,
          exitCode: 1,
        );
      }
      final String fullLog = await ext.readFullLog();
      final String joined = fullLog.isNotEmpty ? fullLog : job.log.join('\n');
      final TerminalBuildRecoveryAdvice advice =
          IosTerminalBuildOrchestrator.recoveryAdviceForLog(joined);
      final TerminalBuildLogDiagnosis? dx = advice.diagnosis;
      if (dx != null) {
        job.appendLine('▌ **${dx.headlineKo}**');
        job.appendLine('▌ ${dx.detailKo}');
        if (dx.kind == TerminalBuildLogKind.terminalScriptSed) {
          job.appendLine(
            '▌ 자동 수정: Delete Fix 최신 빌드 후 다시 시도 '
            '(더보기 → Delete Fix 자체 최신 빌드).',
          );
        }
      } else {
        job.appendLine('▌ **${advice.headlineKo}**');
        job.appendLine('▌ ${advice.detailKo}');
      }
      if (advice.suggestInAppRebuild) {
        job.appendLine(
          req.nativeIos
              ? '▌ **앱 내 자동 복구** — iPhone 탭에서 같은 프로젝트 '
                    '「폰에 빌드 (Xcode)」를 누르면 앱이 xcodebuild·devicectl 을 '
                    '대신 실행합니다.'
              : '▌ **앱 내 자동 복구 가능** — 작업 로그 「재시도」 또는 iPhone 탭에서 '
                    '같은 프로젝트 **재설치**를 누르면 define flag·Pods·PATH 복구 루프가 '
                    '돌아갑니다 (Terminal보다 자동화가 많음).',
        );
      }
      job.appendLine('▌ Terminal 로그: ${ext.logPath}');
      job.appendLine(
        '▌ Cursor용 라이브 컨텍스트: ${AgentLiveContext.globalMarkdownPath}',
      );
      await AgentLiveContext.recordTerminalOutcome(
        job: job,
        terminalLogPath: ext.logPath,
        succeeded: false,
        exitCode: 1,
        projectRoot: req.projectRoot,
      );
      final String fullLogForRoute = await ext.readFullLog();
      // In RAM-saver mode the job only mirrors a few interesting Terminal
      // lines. Classify the complete on-disk Xcode output before finishFailed
      // persists the failure and builds its user-facing drawer.
      await IosInstallRouteMemory.recordInstallFailureFromLog(
        projectRoot: req.projectRoot,
        bundleId: req.bundleId,
        deviceId: req.deviceId,
        logText: fullLogForRoute.isNotEmpty
            ? fullLogForRoute
            : job.log.join('\n'),
      );

      var recovered = false;
      final String? retryStopReason = iosInstallAutomaticRetryStopReason(
        fullLogForRoute.isNotEmpty ? fullLogForRoute : job.log.join('\n'),
      );
      if (retryStopReason != null) {
        job.appendLine('▌ **대체 설치 경로 중지** — $retryStopReason');
      } else if (failureLogLooksLikeIosNoXcodeAccount(fullLogForRoute)) {
        _stopPendingJobsForMissingXcodeAccount(job, logText: fullLogForRoute);
        job.appendLine(
          '▌ Xcode 계정이 없어 대체 경로를 반복하지 않았습니다. '
          '계정을 확인한 뒤 다시 시도하세요.',
        );
      } else if (ext.routePlan != null) {
        for (final BuildRouteCandidate fallback in ext.routePlan!.fallbacks) {
          if (job.wasCancelled) break;
          if (fallback.id == ext.buildRouteId) continue;
          recovered = await BuildRouteMemory.executeInAppFallback(
            job: job,
            candidate: fallback,
            projectRoot: req.projectRoot,
            bundleId: req.bundleId,
            deviceId: req.deviceId,
          );
          if (recovered) {
            job.appendLine('✓ 빌드 경로 폴백 성공 · ${fallback.labelKo}');
            job.appendLine(
              await BuildRouteMemory.formatSummaryKo(
                projectRoot: req.projectRoot,
                bundleId: req.bundleId,
              ),
            );
            job.finishSuccess();
            break;
          }
        }
      }
      if (!recovered) {
        // Attach the complete Xcode diagnosis before finishFailed persists the
        // job and renders its in-app signing guide.
        attachFailureReportFromFullLog(job, fullLogForRoute);
        job.finishFailed();
      }
    }

    final messenger = DeleteFixNavigator.messengerKey.currentState;
    messenger?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 8),
        content: Text(
          succeeded
              ? '✓ ${req.projectLabel} — Terminal 설치 완료'
              : '✗ ${req.projectLabel} — Terminal 설치 실패',
        ),
      ),
    );
  }
}
