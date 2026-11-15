import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../ai/ios_install_preferences.dart';
import 'agent_live_context.dart';
import 'app_build_identity.dart';
import 'developer_problem_report.dart';
import 'ios_flutter_debug_bundle_probe.dart';
import 'failure_hints.dart';
import 'failure_log_store.dart';
import 'failure_patterns.dart';
import 'ios_build_live_probe.dart';
import 'ios_build_install_history.dart';
import 'ios_build_speed_optimizer.dart';
import 'ios_build_autopilot.dart';
import 'build_pressure_gate.dart';
import 'ios_build_memory_gate.dart';
import 'ios_install_autopilot.dart';
import 'ios_install_stall_guard.dart';
import 'ios_native_dep_tier.dart';
import 'ios_build_route_coordinator.dart';
import 'ios_heavy_job_guard.dart';
import 'iphone_storage_probe.dart';
import 'ios_rebuild_crash_immunity.dart';
import 'ios_rebuild_pipeline_gate.dart';
import 'job_silence_phase.dart';
import 'flutter_project_version.dart';
import 'deploy_track_store.dart';
import 'ios_device_rebuild_history.dart';
import 'ios_build_serial_gate.dart';
import 'ui_nag_prefs.dart';
import 'ios_runner_bundle_patch.dart';
import 'flutter_ios_space_safe_build_link.dart';
import 'flutter_ios_project_safety.dart';
import 'ios_build_artifact_purge.dart';
import 'ios_build_expectations.dart';
import 'ios_runner_bundle_recovery.dart';
import 'ios_xcode_build_lock_recovery.dart';
import 'ios_xcode_signing_autofix.dart';
import 'mac_disk_space_recovery.dart';
import 'mac_storage_hogs.dart';
import 'mac_storage_hogs_sheet.dart';
import 'ios_cocoapods_auto_repair.dart';
import 'ios_cocoapods_prepare.dart';
import 'ios_flutter_cocoapods_env.dart';
import 'dart_compile_autofix.dart';
import 'delete_fix_desktop_shortcuts.dart';
import 'delete_fix_self_build_env.dart';
import 'delete_fix_self_build_preflight.dart';
import 'delete_fix_self_build_terminal.dart';
import 'error_actions.dart';
import 'app_activity_console.dart';
import 'crash_session_tracker.dart';
import 'job_log_persistence.dart';
import 'job_failed_history.dart';
import 'job_subprocess_diagnostics.dart';
import 'job_tracer.dart';
import 'lag_operation_tracker.dart';
import 'lag_workload_class.dart';
import 'last_known_iphone_per_project.dart';
import 'models.dart';
import 'terminal_only_build_policy.dart';
import 'job_auto_retry.dart';
import 'job_retry.dart';
import 'native_apple_build.dart';
import 'native_terminal_build_destination.dart';
import 'services.dart';

/// Status values shown in the job drawer.
enum JobStatus { running, success, failed, cancelled }

/// Lightweight action descriptor surfaced next to a failed job. We keep this
/// independent of the UI layer so [InstallerPipeline] can attach hints
/// without importing widgets.
class JobAction {
  const JobAction({required this.label, required this.tag, required this.run});
  final String label;
  final String tag;
  final Future<void> Function() run;
}

/// One step in a [FailureGuide] — shown as a numbered card row.
class FailureGuideStep {
  const FailureGuideStep({
    required this.number,
    required this.emoji,
    required this.title,
    required this.body,
    this.actionLabel,
    this.actionTag,
    this.actionRun,
  });

  final int number;
  final String emoji;
  final String title;
  final String body;

  /// If not null, renders a button inside this step.
  final String? actionLabel;
  final String? actionTag;
  final Future<void> Function()? actionRun;
}

/// Visual step-by-step guide shown in the failure panel when the error
/// is user-actionable (e.g. PLA agreement, App Store Connect, etc.).
class FailureGuide {
  const FailureGuide({
    required this.emoji,
    required this.headline,
    required this.subheadline,
    required this.steps,
    this.noteAfter,
  });

  final String emoji;
  final String headline;
  final String subheadline;
  final List<FailureGuideStep> steps;

  /// Optional note rendered below all steps (e.g. "Delete Fix가 자동으로 …").
  final String? noteAfter;
}

/// A long-running shell pipeline (build, install, etc.) whose stdout and
/// stderr we surface live in the UI.
class Job extends ChangeNotifier {
  Job({required this.id, required this.title, required this.subtitle});

  final String id;
  final String title;
  final String subtitle;
  final List<String> log = <String>[];
  final DateTime startedAt = DateTime.now();
  DateTime? finishedAt;
  JobStatus status = JobStatus.running;
  Process? _activeProcess;
  bool _cancelled = false;
  Timer? _silenceHeartbeat;
  bool _silenceProbeInFlight = false;
  Timer? _notifyCoalesce;
  Timer? _sessionLogCoalesce;
  String? _runWorkingDirectory;
  String? _canonicalProjectRoot;
  IosNativeDepTier? _iosNativeDepTier;
  bool _installQueueWait = false;
  bool _externalTerminalActive = false;
  Future<void> Function()? _externalTerminalCancelHandler;
  String _externalTerminalPhase = 'Terminal 준비 중…';
  int _terminalDonePercent = 0;
  int _terminalRemainingPercent = 100;
  String _terminalProgressLabel = '';
  int? _iosProbeLastBytes;
  DateTime? _iosProbeLastAt;
  IosBuildLiveSnapshot? _lastLiveProbe;
  JobSilencePhase _silencePhase = JobSilencePhase.general;
  bool _iosXcodeBuildFinished = false;
  DateTime? _xcodeBuildFinishedAt;
  bool _installStallWarned = false;
  bool _installAutopilotInterrupted = false;
  bool _installAutopilotRetryPending = false;
  JobRetrySpec? _retrySpec;
  int autoRetryCount = 0;
  bool autoRetryAllowed = true;
  String? _lagOperationId;

  /// [IosInstallWatchdog] sent SIGTERM to the active install/deploy child.
  /// Treat exit code `0` after this as inconclusive ([IosInstallProblemSolver]).
  bool _installDeployWatchdogKilledChild = false;

  bool get installDeployWatchdogKilledChild =>
      _installDeployWatchdogKilledChild;

  /// Resolved Flutter/Xcode root for this reinstall (comma-path mirror source).
  String? get canonicalProjectRoot => _canonicalProjectRoot;

  void registerLagOperation(String id) => _lagOperationId = id;

  void syncLagToTracker() {
    final String? lagId = _lagOperationId;
    if (lagId == null) return;
    final String detail = currentPhase ?? externalTerminalPhase;
    LagOperationTracker.instance.update(
      lagId,
      detailKo: detail,
      externalTerminalHandoff: _externalTerminalActive,
      progress: _terminalDonePercent > 0 ? _terminalDonePercent / 100.0 : null,
    );
  }

  void markInstallDeployWatchdogKillFlag() {
    _installDeployWatchdogKilledChild = true;
  }

  void clearInstallDeployWatchdogKillFlag() {
    _installDeployWatchdogKilledChild = false;
  }

  bool get installAutopilotInterrupted => _installAutopilotInterrupted;

  bool get installAutopilotRetryPending => _installAutopilotRetryPending;

  void clearInstallAutopilotRetryPending() {
    _installAutopilotRetryPending = false;
  }

  void resetInstallPhaseClock() {
    _xcodeBuildFinishedAt = DateTime.now();
  }

  /// Active subprocess for install watchdog (null when between attempts).
  Process? get activeChildProcess => _activeProcess;

  void markInstallStallForAutopilotRetry() {
    _installAutopilotInterrupted = true;
    _installAutopilotRetryPending = true;
  }

  void killActiveChildProcess() {
    try {
      _activeProcess?.kill(ProcessSignal.sigterm);
    } catch (_) {}
  }

  /// Latest probe summary for the job drawer (xcodebuild / build/ios growth).
  String? get liveProbeSummary => _liveProbeSummary;
  String? _liveProbeSummary;

  /// True when a recent probe saw flutter, xcodebuild, or growing `build/ios`.
  bool get buildLooksAlive => _lastLiveProbe?.looksAlive ?? false;

  /// Monotonically increasing count of lines we've ever appended. Distinct
  /// from `log.length`, which is capped by the ring buffer. Surfaced in the
  /// UI as "1,234줄" so the user can see the job *is* still doing work even
  /// when the visible log is full of identical-looking warnings.
  int linesSeen = 0;

  /// Wallclock time of the most recent [appendLine]. The UI computes
  /// "마지막 출력 0.3초 전" from this so the user can tell the difference
  /// between "spammy but progressing" and "hung".
  DateTime? lastLineAt;

  /// Last stdout/stderr line from the child [Process] (not our ▌ hints).
  DateTime? lastChildOutputAt;

  /// Count of `warning: Stale file ... is located outside of the allowed
  /// root paths` lines. Xcode emits one per cached header map after a
  /// `flutter clean`; without a counter the UI looks frozen.
  int staleFileWarningCount = 0;

  /// Quick-fix actions presented next to the log when this job ends in
  /// failure. Examples: "Open project in Xcode", "Open signing settings".
  List<JobAction> failureActions = const <JobAction>[];

  void setFailureActions(List<JobAction> actions) {
    failureActions = actions;
    notifyListeners();
  }

  /// Optional visual step-by-step guide shown in the failure panel.
  /// When set, renders as a card with numbered steps above the action buttons.
  FailureGuide? failureGuide;

  /// Structured signing / entitlement problem report (auto vs manual).
  DeveloperProblemReport? developerProblemReport;

  void setDeveloperProblemReport(DeveloperProblemReport report) {
    developerProblemReport = report;
    notifyListeners();
  }

  void setFailureGuide(FailureGuide guide) {
    failureGuide = guide;
    notifyListeners();
  }

  /// When set, failed jobs show a primary **다시 시도** button (no list search).
  JobRetrySpec? get retrySpec => _retrySpec;

  bool get canRetry => _retrySpec != null && JobRetryHub.hasHandler;

  void setRetrySpec(JobRetrySpec spec) {
    _retrySpec = spec;
    notifyListeners();
  }

  /// Links crash reports to the Flutter project folder (not just folder name).
  void bindProjectRoot(String projectRoot) {
    _canonicalProjectRoot = projectRoot;
    unawaited(
      CrashSessionTracker.instance.heartbeat(
        phase: _crashPhaseForJobTitle(title),
        jobTitle: title,
        jobSubtitle: subtitle,
        projectPath: projectRoot,
      ),
    );
  }

  static String _crashPhaseForJobTitle(String title) {
    final String t = title.toLowerCase();
    if (t.contains('android') || t.contains('apk')) {
      if (t.contains('terminal')) return 'android_terminal';
      return 'android_apk';
    }
    if (t.contains('terminal')) return 'ios_terminal';
    if (t.contains('mac') && t.contains('빌드')) return 'mac_build';
    if (t.contains('재설치') ||
        t.contains('iphone') ||
        t.contains('ios') ||
        t.contains('설치')) {
      return 'ios_rebuild';
    }
    return 'job';
  }

  void attachPrimaryRetryAction() {
    final JobRetrySpec? spec = _retrySpec;
    if (spec == null || !JobRetryHub.hasHandler) return;
    if (failureActions.any((JobAction a) => a.tag == 'job_retry_primary')) {
      return;
    }
    final JobAction primary = JobAction(
      label: spec.buttonLabel,
      tag: 'job_retry_primary',
      run: () => JobRetryHub.run(spec),
    );
    failureActions = <JobAction>[primary, ...failureActions];
    notifyListeners();
  }

  bool get isRunning => status == JobStatus.running;
  bool get wasCancelled => _cancelled;

  /// Native compile weight from `pubspec` (Firebase/gRPC …) — drives ETA hints.
  IosNativeDepTier? get iosNativeDepTier => _iosNativeDepTier;

  void setIosNativeDepTier(IosNativeDepTier? tier) {
    if (_iosNativeDepTier == tier) return;
    _iosNativeDepTier = tier;
    notifyListeners();
  }

  /// Waiting for another job's iPhone install / parallel reinstall (not user cancel).
  bool get installQueueWait => _installQueueWait;

  void setInstallQueueWait(bool v) {
    if (_installQueueWait == v) return;
    _installQueueWait = v;
    notifyListeners();
  }

  /// True while an external Terminal.app build is running (not queue-wait).
  bool get externalTerminalActive => _externalTerminalActive;

  /// Short status under the progress bar (from Terminal log tail).
  String get externalTerminalPhase => _externalTerminalPhase;

  int get terminalDonePercent => _terminalDonePercent;
  int get terminalRemainingPercent => _terminalRemainingPercent;
  String get terminalProgressLabel => _terminalProgressLabel;

  void setTerminalProgress({
    required int donePercent,
    required int remainingPercent,
    required String label,
  }) {
    final int done = donePercent.clamp(0, 100);
    final int remain = remainingPercent.clamp(0, 100);
    if (_terminalDonePercent == done &&
        _terminalRemainingPercent == remain &&
        _terminalProgressLabel == label) {
      return;
    }
    _terminalDonePercent = done;
    _terminalRemainingPercent = remain;
    _terminalProgressLabel = label;
    syncLagToTracker();
    notifyListeners();
  }

  void clearTerminalProgress() {
    if (_terminalDonePercent == 0 &&
        _terminalRemainingPercent == 100 &&
        _terminalProgressLabel.isEmpty) {
      return;
    }
    _terminalDonePercent = 0;
    _terminalRemainingPercent = 100;
    _terminalProgressLabel = '';
    notifyListeners();
  }

  void setExternalTerminalMonitor({required bool active, String? phase}) {
    var changed = false;
    if (_externalTerminalActive != active) {
      _externalTerminalActive = active;
      changed = true;
    }
    if (phase != null && phase != _externalTerminalPhase) {
      _externalTerminalPhase = phase;
      changed = true;
    }
    if (changed) {
      if (!active) clearTerminalProgress();
      syncLagToTracker();
      notifyListeners();
    }
  }

  void bindExternalTerminalCancelHandler(Future<void> Function()? handler) {
    _externalTerminalCancelHandler = handler;
  }

  void appendLine(String line, {bool fromChild = false}) {
    final String stored = fromChild
        ? line
        : AppBuildIdentity.instance.stampJobLogLine(line);
    log.add(stored);
    // Cap the in-memory tail. Disk log keeps the full history. 2000 lines
    // of xcodebuild output sitting in the Dart heap (plus every list copy
    // downstream) was a measurable contributor to mid-build jetsam kills.
    if (log.length > 600) log.removeAt(0);
    linesSeen++;
    lastLineAt = DateTime.now();
    if (fromChild) lastChildOutputAt = DateTime.now();
    if (line.contains('Stale file') &&
        line.contains('outside of the allowed root paths')) {
      staleFileWarningCount++;
    }
    if (line.contains('devicectl device install')) {
      _silencePhase = JobSilencePhase.phoneInstall;
    }
    if (fromChild) {
      if (line.contains('Xcode build done') ||
          line.contains('Built build/ios/iphoneos/Runner.app')) {
        _iosXcodeBuildFinished = true;
        _xcodeBuildFinishedAt = DateTime.now();
      }
    }
    JobLogPersistence.appendLines(log);
    AppActivityConsole.instance.logJobOutput(stored, fromChild: fromChild);
    syncLagToTracker();
    _scheduleSessionLogPersist();
    if (fromChild) {
      _scheduleNotifyCoalesced();
    } else {
      notifyListeners();
    }
  }

  void _scheduleNotifyCoalesced() {
    if (_notifyCoalesce?.isActive ?? false) return;
    _notifyCoalesce = Timer(const Duration(milliseconds: 150), () {
      _notifyCoalesce = null;
      if (isRunning) notifyListeners();
    });
  }

  void _scheduleSessionLogPersist() {
    if (_sessionLogCoalesce?.isActive ?? false) return;
    _sessionLogCoalesce = Timer(const Duration(seconds: 4), () {
      _sessionLogCoalesce = null;
      if (!isRunning) return;
      unawaited(
        CrashSessionTracker.instance.jobLogUpdate(List<String>.from(log)),
      );
    });
  }

  /// Scans the recent tail of the log for a known phase marker and returns
  /// a Korean label like `'iOS 의존성 설치 중'`. Returns null when nothing
  /// matches (or the job isn't running anymore).
  String? get currentPhase {
    if (!isRunning) return null;
    // Look only at the recent tail — earlier matches are usually finished
    // phases. Walking backwards means the most recent phase wins.
    final int from = log.length <= 40 ? 0 : log.length - 40;
    for (int i = log.length - 1; i >= from; i--) {
      final String? p = phaseLabelForLogLine(log[i]);
      if (p != null) return p;
    }
    if (_lastLiveProbe != null && buildLooksAlive) {
      final IosBuildLiveSnapshot s = _lastLiveProbe!;
      if (s.xcodebuildCount > 0 || s.compileWorkerCount > 0) {
        return 'Xcode 네이티브 컴파일 중 (실시간 확인)';
      }
      if (s.rootProcessAlive) {
        return 'Flutter 빌드 진행 중 (로그 대기)';
      }
    }
    return null;
  }

  @visibleForTesting
  static String? phaseLabelForLogLine(String line) => _phaseForLine(line);

  static String? _phaseForLine(String line) {
    if (line.contains('Stale file') &&
        line.contains('outside of the allowed root paths')) {
      return '오래된 빌드 캐시 정리 중 (정상)';
    }
    if (line.contains('Resolving dependencies')) return '의존성 해결 중';
    if (line.contains('Running pod install')) return 'CocoaPods 설치 중';
    if (line.contains('for device') &&
        (line.contains('ios-release') || line.contains('(ios'))) {
      return 'iOS 기기 릴리스 빌드 중 (로그가 잠잠할 수 있음)';
    }
    if (line.contains('Automatically signing iOS')) {
      return '코드 서명·프로비저닝 준비 중';
    }
    if (line.contains('Running Xcode build')) {
      return 'Xcode 네이티브 컴파일 중 (로그가 잠잠)';
    }
    if (line.contains('Analyzing dependencies')) return 'CocoaPods 분석 중';
    if (line.contains('Downloading dependencies')) return 'CocoaPods 다운로드 중';
    if (line.contains('Installing ')) return 'CocoaPods 설치 중';
    if (line.contains('Generating Pods project')) return 'Pods 프로젝트 생성 중';
    if (line.contains('Integrating client project')) return 'Pods 통합 중';
    if (line.contains('Compiling Swift') || line.contains('CompileSwift')) {
      return 'Swift 컴파일 중';
    }
    if (line.contains('CompileC ')) return 'C/Obj-C 컴파일 중';
    if (line.contains('Ld ') && line.contains('normal')) return '링크 중';
    if (line.contains('Building macOS application')) return 'macOS 빌드 중';
    if (line.contains('Building iOS application')) return 'iOS 빌드 중';
    if (line.contains('assembleRelease') ||
        line.contains("Gradle task 'assembleRelease'")) {
      return 'Android Gradle 빌드 중';
    }
    if (line.contains('flutter build apk') ||
        line.contains('Building with sound null safety')) {
      return 'Android APK 빌드 중';
    }
    if (line.contains('devicectl device install')) return '폰에 설치 중';
    if (line.contains('devicectl device process launch')) return '앱 실행 중';
    if (line.contains('Acquired usage assertion')) return '폰과 통신 중';
    if (line.contains('flutter build')) return 'Flutter 빌드 시작 중';
    if (line.contains('open -W')) return '앱이 떠 있어요 (종료 대기)';
    return null;
  }

  void _setStatus(JobStatus next) {
    // Cancellation is sticky — once the user has hit Stop, never let a late
    // exit code or a follow-up pipeline step bump status back to failed or
    // success. The user's intent overrides anything else.
    if (status == JobStatus.cancelled && next != JobStatus.cancelled) return;
    status = next;
    finishedAt = DateTime.now();
    _activeProcess = null;
    if (next != JobStatus.running) {
      _notifyCoalesce?.cancel();
      _sessionLogCoalesce?.cancel();
      if (_lagOperationId != null) {
        LagOperationTracker.instance.end(_lagOperationId!);
        _lagOperationId = null;
      }
      unawaited(JobLogPersistence.flushNow(log));
      unawaited(JobLogPersistence.endJob());
      unawaited(
        CrashSessionTracker.instance.jobLogUpdate(List<String>.from(log)),
      );
      unawaited(CrashSessionTracker.instance.jobEnded());
      unawaited(JobTracer.stop(token: id, endNote: 'status=${next.name}'));
    }
    if (next == JobStatus.failed) {
      try {
        FailureHints.onJobFailed(this);
      } catch (e, st) {
        appendLine('▌ (실패 힌트 표시 중 오류 — 앱은 계속 실행됩니다: $e)');
        debugPrint('FailureHints.onJobFailed: $e\n$st');
      }
      unawaited(
        FailureLogStore.instance
            .recordJobFailure(
              jobId: id,
              title: title,
              subtitle: subtitle,
              logLines: List<String>.from(log),
            )
            .catchError((Object e) {
              debugPrint('FailureLogStore.recordJobFailure: $e');
            }),
      );
      if (_retrySpec != null) {
        appendLine(
          '▌ **${_retrySpec!.buttonLabel}** — ${_retrySpec!.retryDescriptionKo}',
        );
        attachPrimaryRetryAction();
        unawaited(
          JobFailedHistoryStore.instance.record(
            id: id,
            title: title,
            subtitle: subtitle,
            failedAt: finishedAt ?? DateTime.now(),
            retrySpec: _retrySpec!,
          ),
        );
        unawaited(JobAutoRetry.scheduleIfEnabled(this));
      }
    }
    notifyListeners();
  }

  void cancel() {
    if (!isRunning) return;
    if (_externalTerminalActive) {
      appendLine('▌ Terminal 작업에 정상 중단을 요청합니다. 이 작업의 빌드 프로세스만 정리합니다.');
      final Future<void> Function()? cancelTerminal =
          _externalTerminalCancelHandler;
      if (cancelTerminal != null) {
        unawaited(
          Future<void>.sync(cancelTerminal).catchError((Object _) {
            appendLine('⚠ Terminal 정상 종료 요청을 기록하지 못했어요. Terminal 창을 확인해 주세요.');
          }),
        );
      }
    }
    _cancelled = true;
    _installQueueWait = false;
    _activeProcess?.kill(ProcessSignal.sigterm);
    _stopSilenceHeartbeat();
    appendLine('▌ 사용자가 작업을 취소함');
    _setStatus(JobStatus.cancelled);
  }

  void markSucceeded() => _setStatus(JobStatus.success);

  void markFailed() => _setStatus(JobStatus.failed);

  void bindActiveChildProcess(Process? process) {
    _activeProcess = process;
  }

  void clearActiveChildProcess() {
    _activeProcess = null;
  }

  void _stopSilenceHeartbeat() {
    _silenceHeartbeat?.cancel();
    _silenceHeartbeat = null;
  }

  Future<int?> _lastSuccessWallSeconds() async {
    final String? root = _canonicalProjectRoot ?? _runWorkingDirectory;
    if (root == null) return null;
    return IosDeviceRebuildHistory.lastSuccessDurationSeconds(root);
  }

  void _startSilenceHeartbeat() {
    _stopSilenceHeartbeat();
    _silenceHeartbeat = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(_tickSilenceHeartbeat());
    });
  }

  Future<void> _tickSilenceHeartbeat() async {
    if (_cancelled || _activeProcess == null || _silenceProbeInFlight) {
      return;
    }
    unawaited(
      CrashSessionTracker.instance.jobLogUpdate(List<String>.from(log)),
    );
    final DateTime? lastOut = lastChildOutputAt;
    if (lastOut != null &&
        DateTime.now().difference(lastOut) < const Duration(seconds: 25)) {
      return;
    }
    _silenceProbeInFlight = true;
    try {
      final Duration elapsed = DateTime.now().difference(startedAt);
      final String clock = '${elapsed.inMinutes}분 ${elapsed.inSeconds % 60}초';

      // Launch must come **before** the install branch: otherwise phoneLaunch
      // is absorbed by the combined condition and users see "설치 중" during
      // `devicectl device process launch` (misleading; log looked like a
      // stuck install right after ✓ 설치 성공).
      if (_iosXcodeBuildFinished &&
          _silencePhase == JobSilencePhase.phoneLaunch) {
        final Duration since = _xcodeBuildFinishedAt != null
            ? DateTime.now().difference(_xcodeBuildFinishedAt!)
            : elapsed;
        appendLine(
          '▌ ⏳ $clock — 폰에서 앱 **실행**(launch) 중… (${since.inMinutes}분 '
          '${since.inSeconds % 60}초 경과). 잠금 화면·신뢰/권한 창이 있으면 '
          '여기서 오래 멈춘 것처럼 보일 수 있어요.',
        );
        return;
      }

      if (_iosXcodeBuildFinished &&
          (_silencePhase == JobSilencePhase.phoneInstall ||
              log.any((String l) => l.contains('devicectl device install')))) {
        final Duration since = _xcodeBuildFinishedAt != null
            ? DateTime.now().difference(_xcodeBuildFinishedAt!)
            : elapsed;
        appendLine(
          '▌ ⏳ $clock — **iPhone에 앱 복사·설치 중** (${since.inMinutes}분 '
          '${since.inSeconds % 60}초 경과). Xcode 빌드는 **이미 끝남** — '
          '보통 **30초~2분**이면 됩니다 (10~20분 아님).',
        );
        if (!_installStallWarned &&
            since.inSeconds >=
                IosInstallStallGuard.stallAutopilotSeconds(
                  lastSuccessWallSeconds: await _lastSuccessWallSeconds(),
                )) {
          _installStallWarned = true;
          appendLine('▌ ⚠ 설치가 직전 성공보다 오래 걸립니다 — USB·잠금·동시 재설치 확인.');
        }
        return;
      }
      if (_iosXcodeBuildFinished) {
        final Duration since = _xcodeBuildFinishedAt != null
            ? DateTime.now().difference(_xcodeBuildFinishedAt!)
            : elapsed;
        appendLine(
          '▌ ⏳ $clock — **iPhone 설치·마무리 중** (${since.inMinutes}분 '
          '${since.inSeconds % 60}초). Mac 컴파일은 **끝남**.',
        );
        return;
      }

      final IosBuildLiveSnapshot snap = await probeIosBuildLiveness(
        rootPid: _activeProcess?.pid,
        projectRoot: _canonicalProjectRoot ?? _runWorkingDirectory,
        previousBuildIosBytes: _iosProbeLastBytes,
        previousBuildIosAt: _iosProbeLastAt,
      );
      _lastLiveProbe = snap;
      if (snap.buildIosBytes != null) {
        _iosProbeLastBytes = snap.buildIosBytes;
        _iosProbeLastAt = DateTime.now();
      }
      _liveProbeSummary = formatIosBuildLiveSnapshot(
        snap,
        rootLabel: _silencePhase == JobSilencePhase.iosCompile
            ? 'flutter/Xcode'
            : '작업',
      );
      notifyListeners();

      final String detail = _liveProbeSummary!;
      String etaBit = '';
      final String? root = _canonicalProjectRoot ?? _runWorkingDirectory;
      if (root != null && snap.looksAlive) {
        final int? lastSec =
            await IosDeviceRebuildHistory.lastSuccessDurationSeconds(root);
        if (lastSec != null && lastSec > 60) {
          final int elapsedSec = elapsed.inSeconds;
          final int remain = lastSec - elapsedSec;
          if (remain > 30) {
            etaBit =
                ' · 직전 성공(${IosDeviceRebuildHistory.formatDurationKo(lastSec)}) 기준 '
                '**약 ${IosDeviceRebuildHistory.formatDurationKo(remain)} 남음**';
          } else if (elapsedSec > lastSec + 120) {
            etaBit =
                ' · 직전 성공(${IosDeviceRebuildHistory.formatDurationKo(lastSec)})보다 '
                '${IosDeviceRebuildHistory.formatDurationKo(elapsedSec - lastSec)} 더 걸리는 중';
          }
        }
      }
      if (_iosXcodeBuildFinished &&
          _silencePhase == JobSilencePhase.iosCompile) {
        appendLine(
          '▌ ⏳ $clock — Xcode 빌드 로그는 끝났고 **패키징·서명** 중일 수 있어요. '
          '$detail$etaBit',
        );
      } else if (snap.looksAlive) {
        final IosNativeDepTier tier =
            _iosNativeDepTier ?? IosNativeDepTier.medium;
        final String incBand = IosNativeDepTierUtil.incrementalXcodeEtaBandKo(
          tier,
        );
        final String cleanBand = IosNativeDepTierUtil.cleanBuildEtaBandKo(tier);
        final bool heavyTier = tier == IosNativeDepTier.heavy;
        final String podHint =
            snap.totalCpuPercent >= 150 &&
                (snap.compileWorkerCount >= 8 || heavyTier)
            ? ' · Firebase/gRPC Pod **C++ 컴파일 중**(CPU ${snap.totalCpuPercent.round()}%)'
            : '';
        appendLine(
          '▌ ⏳ $clock — 조용한 구간이지만 **Mac에서 iOS 컴파일 중**입니다. '
          '$detail$etaBit$podHint · '
          '증분 대략 **$incBand** (pubspec 자동등급) · 전체 클린 **$cleanBand**',
        );
      } else if (lastOut != null &&
          DateTime.now().difference(lastOut) > const Duration(minutes: 3)) {
        appendLine(
          '▌ ⚠ $clock — flutter·Xcode 프로세스와 build/ios 변화가 없습니다. '
          '**멈춘 것 같아요** — 「취소」 후 다시 재설치하거나, 다른 터미널의 '
          'xcodebuild 를 종료해 보세요. ($detail)',
        );
      } else {
        appendLine(
          '▌ ⏳ $clock — 아직 새 로그가 없습니다. $detail · '
          '곧 Xcode 컴파일이 시작되면 출력이 줄어들 수 있어요.',
        );
      }
    } finally {
      _silenceProbeInFlight = false;
    }
  }

  /// Ends a job started for a manual recovery script (no child [Process]).
  void finishSuccess() {
    if (!isRunning) return;
    _stopSilenceHeartbeat();
    _setStatus(JobStatus.success);
  }

  /// Same as [finishSuccess] but marks failed (runs [FailureHints] if matched).
  void finishFailed() {
    if (!isRunning) return;
    _stopSilenceHeartbeat();
    _setStatus(JobStatus.failed);
  }

  /// Runs a process, streams its stdout/stderr into [log], and returns its
  /// exit code. Returns -1 if cancelled.
  /// Exit code when [hardTimeout] kills the child (like GNU `timeout` 124).
  static const int exitTimedOut = 124;

  Future<int> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    JobSilencePhase silencePhase = JobSilencePhase.general,
    Duration? hardTimeout,
  }) async {
    appendLine(
      '▶︎ $executable ${arguments.join(' ')}'
      '${workingDirectory != null ? '\n   (cwd: $workingDirectory)' : ''}',
    );
    if (_cancelled) return -1;
    final Stopwatch sw = Stopwatch()..start();
    int exitCode = -999;

    // Demote heavy build subprocesses to "utility" QoS via taskpolicy.
    // This makes the kernel prefer to jetsam THESE processes before killing
    // the Delete Fix GUI app when memory runs low during a build.
    // flutter, xcodebuild, dart, pod are the big RAM consumers; we target
    // them by name regardless of whether they're on an absolute path.
    final String exeName = executable.split('/').last;
    final bool isHeavyBuildTool = const <String>{
      'flutter',
      'xcodebuild',
      'dart',
      'pod',
    }.contains(exeName);
    final String actualExe = isHeavyBuildTool
        ? '/usr/bin/taskpolicy'
        : executable;
    final List<String> actualArgs = isHeavyBuildTool
        ? <String>['-c', 'utility', executable, ...arguments]
        : arguments;

    final process = await Process.start(
      actualExe,
      actualArgs,
      workingDirectory: workingDirectory,
      environment: environment,
      runInShell: false,
    );
    _activeProcess = process;
    _silencePhase = silencePhase;
    if (workingDirectory != null) {
      _runWorkingDirectory = workingDirectory;
    }
    _startSilenceHeartbeat();
    final outSub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((String line) => appendLine(line, fromChild: true));
    final errSub = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((String line) => appendLine(line, fromChild: true));
    try {
      if (hardTimeout != null) {
        try {
          exitCode = await process.exitCode.timeout(hardTimeout);
        } on TimeoutException {
          process.kill(ProcessSignal.sigterm);
          appendLine(
            '▌ ⚠ 시간 초과 (${hardTimeout.inSeconds}초) — '
            '${executable.split('/').last} 프로세스 중단',
          );
          exitCode = exitTimedOut;
        }
      } else {
        exitCode = await process.exitCode;
      }
    } finally {
      _activeProcess = null;
      _stopSilenceHeartbeat();
      await outSub.cancel();
      await errSub.cancel();
      sw.stop();
      if (!_cancelled && exitCode != -999) {
        final bool phonePhase =
            silencePhase == JobSilencePhase.phoneInstall ||
            silencePhase == JobSilencePhase.phoneLaunch;
        final bool devicectlInstall =
            executable == 'xcrun' &&
            arguments.length >= 2 &&
            arguments[0] == 'devicectl' &&
            arguments.contains('install');
        final bool flutterInstall =
            executable.endsWith('flutter') &&
            arguments.isNotEmpty &&
            arguments.first == 'install';
        if (phonePhase || devicectlInstall || flutterInstall || exitCode != 0) {
          appendLine(
            JobSubprocessDiagnostics.subprocessFooterKo(
              executable: executable,
              arguments: arguments,
              exitCode: exitCode,
              elapsed: sw.elapsed,
            ),
          );
        }
      }
    }
    if (_cancelled) return -1;
    return exitCode;
  }
}

/// Blocks until [job] leaves [Job.isRunning] (success / failed / cancelled).
Future<bool> waitForJobFinished(Job job) async {
  if (!job.isRunning) {
    return job.status == JobStatus.success;
  }
  final Completer<bool> done = Completer<bool>();
  void listener() {
    if (!job.isRunning) {
      job.removeListener(listener);
      if (!done.isCompleted) {
        done.complete(job.status == JobStatus.success);
      }
    }
  }

  job.addListener(listener);
  return done.future;
}

/// Singleton list of [Job]s. UI widgets listen to this for live updates.
class JobController extends ChangeNotifier {
  JobController._();
  static final JobController instance = JobController._();

  final List<Job> _jobs = <Job>[];
  List<Job> get jobs => List.unmodifiable(_jobs);
  bool _restoredRetryableFailures = false;

  Future<void> restoreRetryableFailures() async {
    if (_restoredRetryableFailures) return;
    _restoredRetryableFailures = true;
    final List<JobFailedHistoryEntry> entries = await JobFailedHistoryStore
        .instance
        .load();
    if (entries.isEmpty) return;
    final List<Job> restored = <Job>[];
    for (final JobFailedHistoryEntry entry in entries) {
      if (_jobs.any((Job existing) => existing.id == entry.id)) continue;
      final Job job =
          Job(id: entry.id, title: entry.title, subtitle: entry.subtitle)
            ..status = JobStatus.failed
            ..finishedAt = entry.failedAt
            .._retrySpec = entry.retrySpec;
      for (final FailureRecord failure in FailureLogStore.instance.records) {
        if (failure.id == 'job_${entry.id}') {
          job.log.addAll(failure.body.split('\n'));
          break;
        }
      }
      restored.add(job);
    }
    if (restored.isEmpty) return;
    _jobs.addAll(restored);
    _jobs.sort(
      (Job a, Job b) =>
          (b.finishedAt ?? b.startedAt).compareTo(a.finishedAt ?? a.startedAt),
    );
    notifyListeners();
  }

  void attachRestoredRetryActions() {
    for (final Job job in _jobs) {
      if (job.status == JobStatus.failed) job.attachPrimaryRetryAction();
    }
  }

  /// Whether the panel should auto-open. Cleared whenever the user closes it.
  bool _shouldOpen = false;
  bool get shouldOpen => _shouldOpen;

  /// Cached from [UiNagPrefs] — refresh via [refreshUiNagPrefs].
  static bool jobDrawerAutoExpand = true;

  static Future<void> refreshUiNagPrefs() async {
    jobDrawerAutoExpand = await UiNagPrefs.getJobDrawerAutoExpand();
  }

  void markOpened() {
    _shouldOpen = false;
    notifyListeners();
  }

  /// Number of currently running jobs.
  int get runningCount => _jobs.where((Job j) => j.isRunning).length;

  /// Other running `재설치` jobs (parallel pipelines overload Mac + devicectl).
  int runningIosRebuildCount({String? excludingJobId}) => _jobs
      .where(
        (Job j) => j.isRunning && j.title == '재설치' && j.id != excludingJobId,
      )
      .length;

  int _suspendBackgroundDevicectlDepth = 0;

  /// While true, iPhone tab should skip `devicectl device info apps` refresh.
  bool get suspendBackgroundDevicectl => _suspendBackgroundDevicectlDepth > 0;

  void pushSuspendBackgroundDevicectl() {
    _suspendBackgroundDevicectlDepth++;
    notifyListeners();
  }

  void popSuspendBackgroundDevicectl() {
    if (_suspendBackgroundDevicectlDepth > 0) {
      _suspendBackgroundDevicectlDepth--;
      notifyListeners();
    }
  }

  /// True while a job is using the phone in a way that overlaps badly with
  /// idle UI `devicectl device info apps` / diagnostics (field logs showed
  /// stacked timeouts + jetsam when these raced).
  bool get hasRunningIosCoreDeviceContention => hasRunningIosHeavyContention;

  Job add({required String title, required String subtitle}) {
    final job = Job(
      id: '${DateTime.now().microsecondsSinceEpoch}',
      title: title,
      subtitle: subtitle,
    );
    _jobs.insert(0, job);
    if (jobDrawerAutoExpand) {
      _shouldOpen = true;
    }
    notifyListeners();
    job.addListener(notifyListeners);
    final String phase = _crashPhaseForJobTitle(title);
    final ({LagWorkloadClass workload, String? platform}) lagClass =
        LagOperationTracker.classifyJob(title, subtitle);
    final String lagOpId = LagOperationTracker.instance.begin(
      titleKo: title,
      detailKo: subtitle,
      workloadClass: lagClass.workload,
      platformHint: lagClass.platform,
      projectPath: subtitle.contains('/') ? subtitle : null,
      jobId: job.id,
    );
    job.registerLagOperation(lagOpId);
    unawaited(
      CrashSessionTracker.instance.jobStarted(
        title: title,
        subtitle: subtitle,
        phase: phase,
      ),
    );
    if (_phaseShouldBeTraced(phase)) {
      unawaited(
        JobTracer.start(jobKind: phase, token: job.id, project: subtitle),
      );
    }
    return job;
  }

  static bool _phaseShouldBeTraced(String phase) {
    switch (phase) {
      case 'ios_rebuild':
      case 'ios_build':
      case 'ios_install':
      case 'self_build':
      case 'android_apk':
        return true;
      default:
        return false;
    }
  }

  static String _crashPhaseForJobTitle(String title) {
    final String t = title.toLowerCase();
    if (t.contains('delete fix')) return 'self_build';
    if (t.startsWith('mac ') ||
        (t.contains('mac ') && !t.contains('ios') && !t.contains('iphone'))) {
      return 'mac_build';
    }
    if (t.contains('android') || t.contains('apk')) {
      if (t.contains('terminal')) return 'android_terminal';
      return 'android_apk';
    }
    if (t.contains('terminal')) return 'ios_terminal';
    if (t.contains('재설치')) return 'ios_rebuild';
    if (t.contains('빌드')) return 'ios_build';
    if (t.contains('설치')) return 'ios_install';
    return 'job_running';
  }

  /// Any running job that stacks xcodebuild / devicectl with iPhone reinstall.
  bool get hasRunningIosHeavyContention {
    for (final Job j in _jobs) {
      if (!j.isRunning) continue;
      switch (_crashPhaseForJobTitle(j.title)) {
        case 'ios_rebuild':
        case 'ios_build':
        case 'ios_install':
        case 'ios_terminal':
        case 'android_apk':
        case 'android_terminal':
          return true;
        default:
          break;
      }
    }
    return false;
  }

  void clearFinished() {
    final List<String> clearedRetryableIds = _jobs
        .where((Job job) => !job.isRunning && job.retrySpec != null)
        .map((Job job) => job.id)
        .toList(growable: false);
    _jobs.removeWhere((Job j) => !j.isRunning);
    if (clearedRetryableIds.isNotEmpty) {
      unawaited(JobFailedHistoryStore.instance.removeMany(clearedRetryableIds));
    }
    notifyListeners();
  }
}

/// High-level pipelines that compose multiple [Process.start] calls.
class InstallerPipeline {
  InstallerPipeline({required this.deviceId, this.deviceDisplayName});
  final String deviceId;

  /// Matches Finder / devicectl row name — used to map Flutter `flutter devices` IDs.
  final String? deviceDisplayName;

  /// Installs an existing `.app` bundle (or unzips an `.ipa`) onto the
  /// device. Returns true on success.
  Future<bool> installFromPath(String path, {Job? attachJob}) async {
    String? ipaExtractionRoot;
    final job =
        attachJob ??
        JobController.instance.add(
          title: '설치 중',
          subtitle: path.split('/').last,
        );
    job.setFailureActions(<JobAction>[
      JobAction(
        label: '파일 위치 열기',
        tag: 'job_reveal_source',
        run: () async => Process.run('open', <String>['-R', path]),
      ),
    ]);
    job.setRetrySpec(
      JobRetrySpec(
        kind: JobRetryKind.installFromPath,
        projectRoot: path,
        deviceId: deviceId,
        deviceDisplayName: deviceDisplayName,
        installPath: path,
      ),
    );
    try {
      String appPath = path;
      if (path.toLowerCase().endsWith('.ipa')) {
        job.appendLine('▌ .ipa 풀어서 .app 추출 중…');
        appPath = await _unzipIpa(path, job);
        ipaExtractionRoot = Directory(
          Directory(appPath).parent.path,
        ).parent.path;
      }
      if (!appPath.toLowerCase().endsWith('.app')) {
        job.appendLine('✗ 설치할 .app 번들을 찾지 못했어요: $appPath');
        job._setStatus(JobStatus.failed);
        return false;
      }
      final code = await job.run('xcrun', <String>[
        'devicectl',
        'device',
        'install',
        'app',
        '--device',
        deviceId,
        appPath,
      ]);
      if (code == 0) {
        job.appendLine('✓ 설치 완료');
        final bool readyToUse = await _warnIfDebugBuildAndNoteInstalled(
          job: job,
          appPath: appPath,
          deviceLabel: deviceDisplayName ?? deviceId,
        );
        if (!readyToUse) {
          job.appendLine(
            '✗ Debug 앱의 자동 Release 복구가 끝나지 않아 설치를 완료로 표시하지 않았습니다. '
            '수동 “Release로 복구” 작업을 사용할 수 있어요.',
          );
          job._setStatus(JobStatus.failed);
          return false;
        }
        job._setStatus(JobStatus.success);
        return true;
      } else {
        job.appendLine('✗ 설치 실패 (exit $code)');
        job._setStatus(JobStatus.failed);
        return false;
      }
    } catch (e) {
      job.appendLine('✗ 예외: $e');
      job._setStatus(JobStatus.failed);
      return false;
    } finally {
      final String? tempPath = ipaExtractionRoot;
      if (tempPath != null &&
          tempPath.startsWith(
            '${Directory.systemTemp.path}${Platform.pathSeparator}deletefix_ipa_',
          )) {
        try {
          await Directory(tempPath).delete(recursive: true);
        } on FileSystemException {
          // The next startup's 14-day cleanup is the fallback.
        }
      }
    }
  }

  /// Runs right after a successful `devicectl device install` of a
  /// **dragged-in** `.app`/`.ipa` (not one Delete Fix just built itself —
  /// those are always release, see `scripts/build_release.sh`). Catches the
  /// "installed a debug build, app won't open at all" class of incident
  /// *before* the user taps the icon and hits a silent crash, and records
  /// the installed app's identity/build mode for Claude/Cursor to read from
  /// `agent_live_context.md`.
  Future<bool> _warnIfDebugBuildAndNoteInstalled({
    required Job job,
    required String appPath,
    String? deviceLabel,
  }) async {
    final FlutterAppBuildMode mode =
        await IosFlutterDebugBundleProbe.detectBuildMode(appPath);
    final ({String? bundleId, String? version}) identity =
        await IosFlutterDebugBundleProbe.readIdentity(appPath);

    AgentLiveContext.noteInstalledApp(
      bundleId: identity.bundleId,
      bundleVersion: identity.version,
      buildMode: switch (mode) {
        FlutterAppBuildMode.debug => 'debug',
        FlutterAppBuildMode.profileOrRelease => 'release',
        FlutterAppBuildMode.unknown => 'unknown',
      },
      deviceLabel: deviceLabel,
    );

    if (mode != FlutterAppBuildMode.debug) return true;
    job.appendLine('');
    job.appendLine('▌ ⚠ ─── Delete Fix 사전 경고 · Debug 빌드 ───');
    job.appendLine(
      '▌ 방금 설치한 ${identity.bundleId ?? "이 앱"}은 **debug 빌드**예요. '
      '홈 화면에서 단독 실행하면 Xcode/Flutter 디버거가 없어 '
      'FlutterEngine 초기화가 거부되고 스플래시 직후 죽습니다.',
    );
    job.appendLine(
      '▌ Delete Fix가 저장된 동일 앱 프로젝트와 번들 ID를 확인한 뒤 '
      'Release 재빌드·재설치를 자동으로 시도합니다.',
    );
    job.appendLine('▌ Debug 앱 설치 확인 — 안전 검사 후 자동 복구를 시작합니다.');
    final bool repaired = await repairStandaloneDebugFlutter(
      job: job,
      projectRoot: job.canonicalProjectRoot,
      bundleId: identity.bundleId,
      attachJob: job,
    );
    if (repaired) {
      job.appendLine('✓ Debug 빌드 자동 복구와 Release 재설치를 완료했습니다.');
      return true;
    } else {
      offerStandaloneDebugFlutterRepair(
        job: job,
        projectRoot: job.canonicalProjectRoot,
        bundleId: identity.bundleId,
      );
      job.appendLine('▌ 자동 복구가 시작되지 않아 수동 복구 작업을 남겼습니다.');
      return false;
    }
  }

  /// Adds an explicit, identity-checked Release repair action to a diagnostic
  /// job when the corresponding Flutter iOS source is known.
  void offerStandaloneDebugFlutterRepair({
    required Job job,
    required String? projectRoot,
    required String? bundleId,
  }) {
    job.setFailureGuide(
      FailureGuide(
        emoji: '🛠️',
        headline: 'Debug 앱을 단독 실행 가능한 빌드로 복구',
        subheadline: '같은 앱의 Flutter 소스 프로젝트를 선택해 Release로 재빌드합니다.',
        steps: <FailureGuideStep>[
          FailureGuideStep(
            number: 1,
            emoji: '📱',
            title: '앱 ID와 소스 일치 확인',
            body: '재빌드 전에 선택한 프로젝트의 iOS 번들 ID가 설치한 앱과 같은지 확인합니다.',
          ),
          FailureGuideStep(
            number: 2,
            emoji: '🔧',
            title: 'Release로 다시 빌드하고 설치',
            body: '기존 Debug 앱을 같은 번들 ID의 Release 빌드로 교체합니다.',
            actionLabel: 'Release로 복구',
            actionTag: 'repair_standalone_debug_flutter',
            actionRun: () async {
              await repairStandaloneDebugFlutter(
                job: job,
                projectRoot: projectRoot,
                bundleId: bundleId,
              );
            },
          ),
        ],
        noteAfter:
            '앱 데이터는 iOS 설치 동작에 따라 유지될 수 있습니다. 번들 ID가 다른 앱은 자동으로 덮어쓰지 않습니다.',
      ),
    );
  }

  /// Repairs a confirmed standalone Flutter Debug launch failure using only
  /// a uniquely resolved source project whose Runner bundle ID matches the
  /// installed app. This can be called automatically after the specific
  /// engine refusal log is observed.
  Future<bool> repairStandaloneDebugFlutter({
    required Job job,
    required String? projectRoot,
    required String? bundleId,
    Job? attachJob,
  }) async {
    final String? rememberedRoot = bundleId == null
        ? null
        : await IosInstallPreferences.uniqueProjectRootForBundleId(bundleId);
    String? root = await _matchingFlutterIosProjectRoot(
      projectRoot: projectRoot,
      expectedBundleId: bundleId,
    );
    if (root == null && rememberedRoot != projectRoot) {
      root = await _matchingFlutterIosProjectRoot(
        projectRoot: rememberedRoot,
        expectedBundleId: bundleId,
      );
    }
    if (root == null || bundleId == null) {
      job.appendLine(
        '✗ 자동 복구를 시작하지 않았어요. 저장된 앱-프로젝트 연결이 없거나 '
        '여러 프로젝트가 같은 앱 ID를 사용합니다. iPhone 탭에서 이 앱과 '
        '같은 번들 ID의 Flutter iOS 프로젝트를 선택한 뒤 다시 복구할 수 있어요.',
      );
      return false;
    }
    job.appendLine('▌ 같은 앱 소스 확인 완료: $root');
    return rebuildAndInstall(
      projectRoot: root,
      bundleId: bundleId,
      launchAfter: true,
      attachJob: attachJob,
    );
  }

  /// Resolves only an explicitly linked Flutter source whose Runner bundle ID
  /// matches the installed app. Never guesses among projects or sibling IDs.
  Future<String?> _matchingFlutterIosProjectRoot({
    required String? projectRoot,
    required String? expectedBundleId,
  }) async {
    final String rawRoot = projectRoot?.trim() ?? '';
    final String expected = expectedBundleId?.trim() ?? '';
    if (rawRoot.isEmpty || expected.isEmpty) return null;
    final String? root = await resolveFlutterIosProjectRootForBuild(rawRoot);
    if (root == null ||
        !await File('$root/pubspec.yaml').exists() ||
        !await File('$root/ios/Runner.xcodeproj/project.pbxproj').exists()) {
      return null;
    }
    final String? actual = await readFlutterIosRunnerBundleId(root);
    return actual == expected ? root : null;
  }

  /// Builds a Flutter project for iOS in release mode and installs it.
  /// Optionally launches the app afterwards.
  ///
  /// When [siblingBundleSuffix] is set (letters/digits, e.g. `dfbeta`), the
  /// Runner `PRODUCT_BUNDLE_IDENTIFIER` is temporarily patched to
  /// `[bundleId].[suffix]` for this build only so a **second** app can be
  /// installed without overwriting the store build. The project file is
  /// restored after the job body finishes.
  Future<bool> rebuildAndInstall({
    required String projectRoot,
    required String bundleId,
    bool launchAfter = true,
    Job? attachJob,
    String? siblingBundleSuffix,
    bool wirelessDeploy = false,
    bool batchDeployQueue = false,
  }) async {
    final String gateRoot = projectRoot.trim();

    final Job job =
        attachJob ??
        JobController.instance.add(
          title: '재설치',
          subtitle: projectRoot.split('/').last,
        );

    // Remember (project → device + bundle) so a future install attempt can
    // fall back to this device id if the connectivity probe says "no phone"
    // when there really is one.
    if (deviceId.isNotEmpty) {
      unawaited(
        LastKnownIphonePerProject.remember(
          projectRoot: gateRoot,
          deviceId: deviceId,
          bundleId: bundleId,
        ),
      );
    }

    String rootDir = gateRoot;
    final String? resolved = await resolveFlutterIosProjectRootForBuild(
      rootDir,
    );
    if (resolved == null) {
      job.appendLine('✗ Flutter iOS 빌드에 쓸 **소스 프로젝트 폴더**를 확정하지 못했어요.');
      job.appendLine(
        '▌ 경로가 `.app` 번들(복사본·앱 껍데기)을 가리키면 `pubspec.yaml` 만 있어도 '
        '`.dart_tool/package_config.json` 이 없어서 빌드가 깨집니다.',
      );
      job.appendLine(
        '▌ **같은 폴더 안**에 `ios/`·`.dart_tool` 이 있는 실제 소스 루트를 쓰거나, '
        'iPhone 탭에서 올바른 프로젝트를 고른 뒤 다시 「재설치」하세요.',
      );
      FailureHints.attachFlutterIosWrongAppBundleRoot(job, badRoot: rootDir);
      job._setStatus(JobStatus.failed);
      return false;
    }
    if (resolved != rootDir) {
      job.appendLine('▌ 프로젝트 루트 보정: `$rootDir` → `$resolved`');
      rootDir = resolved;
    }
    job._canonicalProjectRoot = rootDir;
    job.setRetrySpec(
      JobRetrySpec(
        kind: JobRetryKind.iosReinstall,
        projectRoot: rootDir,
        bundleId: bundleId,
        deviceId: deviceId,
        deviceDisplayName: deviceDisplayName,
        wirelessDeploy: wirelessDeploy,
        siblingBundleSuffix: siblingBundleSuffix,
        busyIosBundleId: bundleId,
      ),
    );

    final BuildPressureVerdict ramVerdict = await BuildPressureGate.assess(
      projectRoot: rootDir,
    );
    if (ramVerdict.blocksProceed) {
      job.appendLine(
        '✗ RAM 부족 — 빌드가 차단 (여유 '
        '${ramVerdict.snap.freeRamMb?.toStringAsFixed(0) ?? "?"} MB · 스왑 '
        '${ramVerdict.snap.swapUsedMb?.toStringAsFixed(0) ?? "?"} MB). '
        'Delete Fix는 빌드·Terminal을 **시작하지 않습니다** (강제 종료 방지).',
      );
      job.appendLine(
        '▌ Chrome·다른 Xcode/flutter 빌드를 닫고, 여유 RAM이 **1 GB 이상**일 때 '
        '다시 시도하세요.',
      );
      job._setStatus(JobStatus.failed);
      return false;
    }

    final IosBuildRouteDecision routeDecision =
        await IosBuildRouteCoordinator.requestBeforeInAppBuild(
          projectRoot: rootDir,
          bundleId: bundleId,
          deviceId: deviceId,
          deviceNameHint: deviceDisplayName,
          siblingBundleSuffix: siblingBundleSuffix,
          wirelessDeploy: wirelessDeploy,
          batchDeployQueue: batchDeployQueue,
          attachJob: job,
        );
    if (routeDecision == IosBuildRouteDecision.cancelled) {
      job.appendLine('✗ 빌드 방식 선택에서 취소되었습니다.');
      job._setStatus(JobStatus.cancelled);
      return false;
    }
    if (routeDecision == IosBuildRouteDecision.routedToTerminal) {
      job.appendLine(
        '▌ **Terminal** 대기열로 빌드·설치합니다. '
        '작업 서랍에서 노란 ⏸(대기) 또는 진행 로그를 확인하세요.',
      );
      return await waitForJobFinished(job);
    }

    final IosXcodeSigningEnsureResult signingEnsure =
        await IosXcodeSigningAutofix.ensure(
          projectRoot: rootDir,
          bundleIdentifierHint: bundleId,
          productNameHint: rootDir.split('/').last,
          log: job.appendLine,
        );
    if (!signingEnsure.ready) {
      job.appendLine(
        '✗ Xcode **서명·번들 ID** 자동 점검이 완료되지 않았어요. '
        '위 로그의 Xcode Team 안내를 따른 뒤 다시 「재설치」하세요.',
      );
      job._setStatus(JobStatus.failed);
      return false;
    }

    final IosRebuildImmunityPlan immunity =
        await IosRebuildCrashImmunity.planPreflight(rootDir);
    immunity.logTo(job.appendLine);
    await IosRebuildCrashImmunity.applyPlanEffects(immunity);
    if (immunity.blockStart) {
      job.appendLine('✗ ${immunity.blockReasonKo}');
      job._setStatus(JobStatus.failed);
      return false;
    }

    final IosHeavyJobBlock? heavyBlock =
        await IosHeavyJobGuard.blockCommaPathRebuildIfContended(
          projectRoot: rootDir,
          exceptJobId: job.id,
        );
    if (heavyBlock != null) {
      job.appendLine('✗ ${heavyBlock.reasonKo}');
      job._setStatus(JobStatus.failed);
      return false;
    }

    final bool quietCoreDevice = immunity.quietCoreDevice || immunity.commaPath;
    if (quietCoreDevice) {
      JobController.instance.pushSuspendBackgroundDevicectl();
    }

    FlutterIosSpaceSafeBuildSession? preMirror;
    if (immunity.commaPath || immunity.forceMirror) {
      job.appendLine(
        '▌ 쉼표 경로 — **미러 복사를 먼저** 끝낸 뒤 Xcode·설치를 시작합니다 '
        '(Delete Fix가 rsync 중에 꺼지는 경우를 줄입니다).',
      );
      preMirror = await FlutterIosSpaceSafeBuildLink.prepareSession(
        projectRoot: rootDir,
        log: job.appendLine,
        force: true,
        skipRsyncIfFresh: await FlutterIosSpaceSafeBuildLink.mirrorLooksFresh(
          rootDir,
        ),
      );
      if (preMirror != null) {
        job.appendLine('▌ ✓ 미러 준비 완료 — 이제 빌드 파이프라인을 시작합니다.');
      }
    }

    final int parallelRebuilds = JobController.instance.runningIosRebuildCount(
      excludingJobId: job.id,
    );
    if (parallelRebuilds > 0) {
      job.appendLine(
        '▌ ⚠ 다른 재설치 **$parallelRebuilds개**가 동시에 돌고 있어요. '
        '8~10분 넘게 걸리면 **한 프로젝트씩** 재설치하는 편이 빠르고 '
        '폰 설치(devicectl)가 덜 멈춥니다.',
      );
    }

    try {
      return await IosRebuildPipelineGate.run(() async {
        unawaited(
          JobLogPersistence.beginJob(
            jobId: job.id,
            title: job.title,
            subtitle: job.subtitle,
            phase: 'ios_rebuild',
            projectPath: rootDir,
            deviceId: deviceId,
            bundleId: bundleId,
          ),
        );
        unawaited(
          CrashSessionTracker.instance.heartbeat(
            phase: 'ios_rebuild',
            jobTitle: job.title,
            jobSubtitle: job.subtitle,
            projectPath: rootDir,
            deviceId: deviceId,
            bundleId: bundleId,
          ),
        );

        await ensureFlutterIosRunnerBundleIdClean(
          projectRoot: rootDir,
          expectedBaseBundleId: bundleId,
          log: job.appendLine,
        );
        String effectiveBundleId = bundleId;
        final String? bundleFromPbx = await readFlutterIosRunnerBundleId(
          rootDir,
        );
        if (bundleFromPbx != null && bundleFromPbx.isNotEmpty) {
          if (bundleFromPbx != effectiveBundleId) {
            job.appendLine(
              '▌ 번들 ID 동기화 (project.pbxproj): '
              '`$effectiveBundleId` → `$bundleFromPbx`',
            );
          }
          effectiveBundleId = bundleFromPbx;
        }

        job.setFailureActions(<JobAction>[
          JobAction(
            label: '전체 iOS 클린 빌드 (20분+)',
            tag: 'job_ios_full_clean_rebuild',
            run: () async {
              IosFullCleanDeviceRebuild.start(
                deviceId: deviceId,
                projectRoot: rootDir,
                bundleId: bundleId,
                launchAfter: launchAfter,
              );
            },
          ),
          JobAction(
            label: '에디터에서 프로젝트 열기',
            tag: 'job_open_editor',
            run: () => _openInEditor(rootDir),
          ),
          JobAction(
            label: 'Xcode에서 Signing 열기',
            tag: 'job_open_xcode',
            run: () => _openRunnerInXcode(rootDir),
          ),
        ]);

        String? activeSiblingSuffix = siblingBundleSuffix?.trim();

        Future<bool> runOnce(String launchBundleId) async {
          try {
            final String flutterPath = await _resolveFlutter(job);
            FlutterIosSpaceSafeBuildSession? spaceSession = preMirror;
            if (spaceSession == null) {
              final bool mirrorMayBeFresh =
                  await FlutterIosSpaceSafeBuildLink.mirrorLooksFresh(rootDir);
              spaceSession = await FlutterIosSpaceSafeBuildLink.prepareSession(
                projectRoot: rootDir,
                log: job.appendLine,
                skipRsyncIfFresh: mirrorMayBeFresh,
              );
            }
            String flutterBuildRoot = spaceSession?.safeBuildRoot ?? rootDir;
            final IosNativeDepTier depTier =
                await IosNativeDepTierUtil.classify(flutterBuildRoot);
            job.setIosNativeDepTier(depTier);
            final IosBuildSpeedPlan speedPlan =
                await IosBuildSpeedOptimizer.plan(
                  canonicalProjectRoot: rootDir,
                  flutterBuildRoot: flutterBuildRoot,
                  nativeDepTier: depTier,
                  log: job.appendLine,
                );
            Map<String, String> iosJobEnv = await _flutterJobEnvironment(
              job,
              spaceSession: spaceSession,
              logPathAugmentation: spaceSession == null,
            );
            if (spaceSession != null) {
              await _syncSpaceSafeIosFlutterConfigs(
                job,
                flutterPath,
                spaceSession,
              );
              iosJobEnv = await _flutterJobEnvironment(
                job,
                spaceSession: spaceSession,
              );
            }
            final FlutterIosCocoaPodsPrepareResult podsForFlutter =
                await FlutterIosCocoaPodsEnv.ensureFlutterWillSeeCocoaPods(
                  baseEnv: iosJobEnv,
                  log: job.appendLine,
                  iosProjectRootForRepair: flutterBuildRoot,
                );
            iosJobEnv = podsForFlutter.environment;
            var useBashWrapperForFlutterBuild =
                podsForFlutter.needsBashWrapperForFlutter;
            if (!await IosCocoaPodsPrepare.ensurePodsInstalled(
              log: job.appendLine,
              run: job.run,
              projectRoot: flutterBuildRoot,
              env: iosJobEnv,
            )) {
              final bool podRecovered =
                  await IosCocoaPodsPrepare.retryAfterDiskCleanupIfNeeded(
                    log: job.appendLine,
                    run: job.run,
                    projectRoot: flutterBuildRoot,
                    env: iosJobEnv,
                    recentLogText: job.log.join('\n'),
                  );
              if (!podRecovered) {
                if (failureLogLikelyShowsDiskPressureFailure(
                  job.log.join('\n'),
                )) {
                  await MacDiskSpaceRecovery.appendStorageContextReport(
                    job.appendLine,
                    deviceId: deviceId,
                  );
                }
                job.appendLine('✗ CocoaPods 준비 실패');
                job._setStatus(JobStatus.failed);
                return false;
              }
            }
            await IosCocoaPodsAutoRepair.patchFlutterIosPodsXcconfig(
              flutterBuildRoot,
              log: job.appendLine,
            );
            if (spaceSession != null) {
              await FlutterIosSpaceSafeBuildLink.patchUnsafePathsUnderIosTree(
                spaceSession,
                log: job.appendLine,
              );
            }
            if (!speedPlan.skipArtifactPurge) {
              await purgeIosBuildArtifactsForFreshDeviceInstall(
                job,
                flutterBuildRoot,
              );
            } else {
              job.appendLine(
                '▌ 속도 최적화: `build/ios` 정리 **건너뜀** — 직전 성공 캐시를 그대로 씁니다.',
              );
            }
            await logIosDeviceBuildExpectations(
              job.appendLine,
              projectRoot: rootDir,
              nativeTier: depTier,
            );
            final FlutterVersionAlignResult versionAlign =
                await ensureFlutterReleaseVersionsAligned(
                  projectRoot: flutterBuildRoot,
                  platform: FlutterVersionPlatform.ios,
                  log: job.appendLine,
                );
            if (versionAlign.buildNumberRegressed) {
              job._setStatus(JobStatus.failed);
              return false;
            }
            bool installedOk = false;
            bool buildDbLockRetried = false;
            Future<int> runIosReleaseBuild() async {
              if (spaceSession != null) {
                await FlutterIosSpaceSafeBuildLink.forceFlutterIosGeneratedPaths(
                  spaceSession,
                  log: job.appendLine,
                );
              }
              return _runFlutterIosReleaseBuild(
                job: job,
                flutterBin: flutterPath,
                buildArgs: flutterIosReleaseBuildArgs(
                  versionAlign.flags,
                  skipPubDuringBuild: spaceSession != null,
                ),
                workingDirectory: flutterBuildRoot,
                environment: iosJobEnv,
                forceBashWrapper: useBashWrapperForFlutterBuild,
              );
            }

            for (int installAttempt = 0; installAttempt < 2; installAttempt++) {
              if (installAttempt > 0) {
                if (!await isSafeFlutterProjectRootForDestructiveIosCommands(
                  flutterBuildRoot,
                )) {
                  job.appendLine(
                    '▌ 자동 복구(`flutter clean`·`build/ios` 삭제)를 **건너뜁니다**: '
                    '프로젝트 루트가 안전하게 확인되지 않아 소스 폴더를 보호합니다.',
                  );
                  job.appendLine('✗ 설치 실패 (서명 오류 자동 재시도 없음)');
                  job._setStatus(JobStatus.failed);
                  return false;
                }
                job.appendLine(
                  '▌ ─── 자동 복구: 설치 서명 오류 → flutter clean + '
                  '**전체** build/ios 삭제 후 재빌드·재설치 (10~20분 가능) ───',
                );
                final Map<String, String> cleanEnv =
                    await _flutterJobEnvironment(
                      job,
                      spaceSession: spaceSession,
                    );
                await job.run(
                  flutterPath,
                  <String>['clean'],
                  workingDirectory: flutterBuildRoot,
                  environment: cleanEnv,
                );
                await purgeIosBuildArtifactsForFreshDeviceInstall(
                  job,
                  flutterBuildRoot,
                  mode: IosBuildArtifactPurgeMode.full,
                );
              }
              job.appendLine(
                spaceSession != null
                    ? '▌ flutter build ios --release --no-pub (경로 고정 — pub get은 이미 실행됨)'
                    : '▌ flutter build ios --release',
              );
              if (installAttempt == 0) {
                job.appendLine(
                  '▌ Xcode 동시 빌드 방지: Delete Fix는 이 Mac에서 iOS 릴리스 빌드를 '
                  '한 번에 하나만 실행합니다. 다른 재설치가 돌고 있으면 순서대로 대기합니다.',
                );
              }
              final int buildCode = await runIosReleaseBuild();
              if (buildCode != 0) {
                final String logJoined = job.log.join('\n');
                bool recovered = false;
                if (failureLogLooksLikeImproperlyFormattedDefineFlag(
                  logJoined,
                )) {
                  job.appendLine(
                    '▌ ─── 자동 복구: define flag → pub get + '
                    'Generated.xcconfig 경로 패치 후 재빌드 ───',
                  );
                  spaceSession ??=
                      await FlutterIosSpaceSafeBuildLink.prepareSession(
                        projectRoot: rootDir,
                        log: job.appendLine,
                        force: true,
                      );
                  if (spaceSession != null) {
                    flutterBuildRoot = spaceSession.safeBuildRoot;
                    await _syncSpaceSafeIosFlutterConfigs(
                      job,
                      flutterPath,
                      spaceSession,
                    );
                    await FlutterIosSpaceSafeBuildLink.forceFlutterIosGeneratedPaths(
                      spaceSession,
                      log: job.appendLine,
                    );
                    useBashWrapperForFlutterBuild = true;
                    await purgeIosBuildArtifactsForFreshDeviceInstall(
                      job,
                      flutterBuildRoot,
                    );
                    recovered = true;
                  }
                } else if (!buildDbLockRetried &&
                    failureLogLooksLikeXcodeBuildDatabaseLocked(logJoined)) {
                  job.appendLine('▌ ─── 자동 복구: Xcode build.db locked ───');
                  buildDbLockRetried = true;
                  await waitForXcodeBuildDatabaseUnlock(log: job.appendLine);
                  await purgeIosBuildArtifactsForFreshDeviceInstall(
                    job,
                    flutterBuildRoot,
                  );
                  recovered = true;
                } else if (failureLogLooksLikeCocoaPodsMissingOnHost(
                  logJoined,
                )) {
                  job.appendLine(
                    '▌ ─── 자동 복구: Flutter CocoaPods PATH + pod install + '
                    'bash 래퍼 빌드 ───',
                  );
                  iosJobEnv = await _flutterJobEnvironment(
                    job,
                    spaceSession: spaceSession,
                  );
                  final FlutterIosCocoaPodsPrepareResult podsRetry =
                      await FlutterIosCocoaPodsEnv.ensureFlutterWillSeeCocoaPods(
                        baseEnv: iosJobEnv,
                        log: job.appendLine,
                        iosProjectRootForRepair: flutterBuildRoot,
                      );
                  iosJobEnv = podsRetry.environment;
                  useBashWrapperForFlutterBuild = true;
                  if (await IosCocoaPodsPrepare.ensurePodsInstalled(
                    log: job.appendLine,
                    run: job.run,
                    projectRoot: flutterBuildRoot,
                    env: iosJobEnv,
                    repoUpdate: true,
                  )) {
                    recovered = true;
                  }
                } else if (failureLogLooksLikeShellEnvBashMissing(logJoined)) {
                  job.appendLine(
                    '▌ ─── 자동 복구: `env: bash` 오류 → bash 래퍼 빌드 ───',
                  );
                  useBashWrapperForFlutterBuild = true;
                  recovered = true;
                } else if (await IosBuildAutopilot.tryRecoverBuildFailure(
                  job: job,
                  projectRoot: rootDir,
                  logJoined: logJoined,
                  siblingSuffix: activeSiblingSuffix,
                )) {
                  recovered = true;
                } else if (await MacDiskSpaceRecovery.shouldAttemptIosDiskRecovery(
                  logJoined,
                )) {
                  if (failureLogLooksLikeSwiftModuleDependencyCascade(
                        logJoined,
                      ) &&
                      !failureLogLooksLikeDiskFull(logJoined)) {
                    job.appendLine(
                      '▌ ─── 자동 분석: UIKit·Foundation 모듈 연쇄 오류 → '
                      'Mac 디스크 여유 부족 가능성 (ModuleCache) ───',
                    );
                  }
                  job.appendLine(
                    '▌ ─── 자동 복구: 디스크 부족 → Xcode·Flutter 개발 캐시 정리 후 재빌드 ───',
                  );
                  final MacDiskCleanupResult cleaned =
                      await MacDiskSpaceRecovery.runDeveloperCacheCleanup(
                        log: job.appendLine,
                        projectBuildRoot: flutterBuildRoot,
                        preserveSpaceSafeMirrorRoot:
                            spaceSession?.safeBuildRoot,
                      );
                  if (cleaned.availableBytesAfter <
                      MacDiskSpaceRecovery.minimumBytesForIosBuild) {
                    job.appendLine(
                      '▌ ✗ 정리 후에도 여유가 ${MacDiskSpaceRecovery.formatBytesKo(cleaned.availableBytesAfter)} '
                      '뿐입니다. Mac **저장 공간**을 비운 뒤 「디스크 공간 확보」 또는 재설치하세요.',
                    );
                  } else {
                    if (spaceSession != null &&
                        FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild(
                          rootDir,
                        )) {
                      final FlutterIosSpaceSafeBuildSession? refreshed =
                          await FlutterIosSpaceSafeBuildLink.prepareSession(
                            projectRoot: rootDir,
                            log: job.appendLine,
                            force: true,
                          );
                      if (refreshed != null) {
                        spaceSession = refreshed;
                        flutterBuildRoot = spaceSession.safeBuildRoot;
                        await _syncSpaceSafeIosFlutterConfigs(
                          job,
                          flutterPath,
                          spaceSession,
                        );
                      }
                    }
                    await purgeIosBuildArtifactsForFreshDeviceInstall(
                      job,
                      flutterBuildRoot,
                      mode: IosBuildArtifactPurgeMode.full,
                    );
                    recovered = true;
                  }
                }
                if (recovered) {
                  final int retryCode = await runIosReleaseBuild();
                  if (retryCode != 0) {
                    job.appendLine('✗ 빌드 실패 (exit $retryCode)');
                    job._setStatus(JobStatus.failed);
                    return false;
                  }
                } else {
                  if (failureLogLikelyShowsDiskPressureFailure(logJoined)) {
                    await MacDiskSpaceRecovery.appendStorageContextReport(
                      job.appendLine,
                      deviceId: deviceId,
                    );
                  }
                  job.appendLine('✗ 빌드 실패 (exit $buildCode)');
                  job._setStatus(JobStatus.failed);
                  return false;
                }
              }
              final String appPath =
                  '$flutterBuildRoot/build/ios/iphoneos/Runner.app';
              if (!await Directory(appPath).exists()) {
                job.appendLine('✗ 빌드 결과를 못 찾음: $appPath');
                job._setStatus(JobStatus.failed);
                return false;
              }
              job.appendLine(
                '▌ ✓ Mac 빌드 완료 — 이제 iPhone에 **복사·설치**합니다 '
                '(보통 30초~2분 · 10~20분 아님)',
              );
              job._iosXcodeBuildFinished = true;
              job._xcodeBuildFinishedAt = DateTime.now();
              final int? lastWall =
                  await IosDeviceRebuildHistory.lastSuccessDurationSeconds(
                    rootDir,
                  );
              final Duration installBudget = Duration(
                seconds: IosInstallStallGuard.recommendedInstallTimeoutSeconds(
                  lastSuccessTotalSeconds: lastWall,
                  tier: job._iosNativeDepTier ?? IosNativeDepTier.medium,
                ),
              );
              job.appendLine(
                '▌ **문제 해결 AI** 켜짐: 로그를 읽고 **서로 다른** 설치 방법을 '
                '최대 ${IosInstallAutopilot.maxInstallAttempts}가지까지 자동 시도합니다.',
              );
              final String installAttemptId = DateTime.now()
                  .toUtc()
                  .microsecondsSinceEpoch
                  .toString();
              final String installSourceVersion = await deployLocalVersionLabel(
                rootDir,
              );
              final ({String? bundleId, String? version}) buildIdentity =
                  await IosFlutterDebugBundleProbe.readIdentity(appPath);
              await IosBuildInstallHistory.recordStarted(
                attemptId: installAttemptId,
                projectRoot: rootDir,
                bundleId: launchBundleId,
                deviceId: deviceId,
                sourceVersion: installSourceVersion,
                route: 'in_app_flutter_install_autopilot',
                logPath: 'job:${job.id}',
              );
              final int installCode =
                  await IosInstallAutopilot.runInstallUntilDone(
                    job: job,
                    deviceId: deviceId,
                    deviceDisplayName: deviceDisplayName,
                    appPath: appPath,
                    sourceProjectRoot: rootDir,
                    hardTimeout: installBudget,
                    bundleId: launchBundleId,
                    flutterPath: flutterPath,
                    flutterProjectRoot: flutterBuildRoot,
                  );
              await IosBuildInstallHistory.recordInAppInstallFinished(
                attemptId: installAttemptId,
                projectRoot: rootDir,
                bundleId: launchBundleId,
                deviceId: deviceId,
                sourceVersion: installSourceVersion,
                route: 'in_app_flutter_install_autopilot',
                builtBuild: buildIdentity.version ?? '',
                exitCode: installCode,
                cancelled: job.wasCancelled,
              );
              if (installCode == 0) {
                installedOk = true;
                job.appendLine('✓ 폰에 설치 성공');
                break;
              }
              if (job.wasCancelled) return false;
              final String logJoined = job.log.join('\n');
              if (installAttempt == 0 &&
                  failureLogLooksLikeIosDeviceInstallCodeSignature(logJoined)) {
                job.appendLine(
                  '▌ 폰 설치가 코드 서명·무결성 검증으로 거절된 것으로 보입니다. '
                  '`flutter clean` 과 이전 빌드 산출물을 지운 뒤 한 번 더 시도합니다.',
                );
                continue;
              }
              job.appendLine('✗ 설치 실패 (exit $installCode)');
              job._setStatus(JobStatus.failed);
              return false;
            }
            if (!installedOk) {
              job.appendLine('✗ 설치 실패');
              job._setStatus(JobStatus.failed);
              return false;
            }
            if (!launchAfter) {
              job.appendLine('✓ 재설치 완료 (자동 실행 안 함)');
              job._setStatus(JobStatus.success);
              return true;
            }
            job.appendLine(
              '▌ 자동 실행 시도 (폰이 잠겨 있으면 실패할 수 있어요). '
              '`devicectl … launch` 는 출력 없이 **수십 초** 걸릴 수 있어요 — '
              '방금 단계는 **설치가 아니라 실행**입니다.',
            );
            final int launchCode = await job.run('xcrun', <String>[
              'devicectl',
              'device',
              'process',
              'launch',
              '--device',
              deviceId,
              launchBundleId,
            ], silencePhase: JobSilencePhase.phoneLaunch);
            if (job.wasCancelled) return false;
            if (launchCode == 0) {
              job.appendLine('✓ 재설치 + 자동 실행 완료');
              job._setStatus(JobStatus.success);
              return true;
            }
            final bool phoneLocked = failureLogLooksLikePhoneLockedAtLaunch(
              job.log.join('\n'),
            );
            job.appendLine(
              phoneLocked
                  ? '⚠ 설치는 성공했지만 자동 실행 실패 — 폰이 잠겨 있어요. 폰 화면을 켜고 잠금 해제 후 「실행」 버튼을 누르세요.'
                  : '⚠ 설치는 성공했지만 자동 실행 실패 (exit $launchCode).',
            );
            job.setFailureActions(<JobAction>[
              JobAction(
                label: '다시 실행 시도',
                tag: 'job_retry_launch',
                run: () async {
                  await Process.run('xcrun', <String>[
                    'devicectl',
                    'device',
                    'process',
                    'launch',
                    '--device',
                    deviceId,
                    launchBundleId,
                  ]);
                },
              ),
              ...job.failureActions,
            ]);
            job._setStatus(JobStatus.failed);
            return false;
          } catch (e) {
            job.appendLine('✗ 예외: $e');
            job._setStatus(JobStatus.failed);
            return false;
          }
        }

        bool ok;
        final String? rawSuffix = siblingBundleSuffix?.trim();
        if (rawSuffix != null && rawSuffix.isNotEmpty) {
          if (!isValidSiblingBundleSuffix(rawSuffix)) {
            job.appendLine('✗ 별도 앱 접미사는 영문으로 시작하고 영문·숫자만(총 1~24자) 써 주세요.');
            job._setStatus(JobStatus.failed);
            return false;
          }
          final String? pbxNow = await readFlutterIosRunnerBundleId(rootDir);
          final SiblingBundleIdPatchPlan preview = planSiblingBundleIdPatch(
            currentInPbx: pbxNow ?? effectiveBundleId,
            suffixSegment: rawSuffix,
            hintBundleId: effectiveBundleId,
          );
          job.appendLine(
            '▌ 별도 앱 설치: Runner 번들 ID를 잠시 `${preview.buildBundleId}` 로 '
            '바꿉니다. 끝나면 `project.pbxproj` 는 자동으로 원래대로 돌아갑니다.',
          );
          if (bundleIdLooksLikeDoubledSiblingSuffix(pbxNow ?? '', rawSuffix)) {
            job.appendLine(
              '▌ 자동: project.pbxproj 에 접미사가 **중복**되어 있어 '
              '한 번만 쓰도록 정리한 뒤 빌드합니다.',
            );
          }
          job.appendLine(
            '▌ Apple 개발자 포털/프로비저닝에 새 번들이 없으면 서명 단계에서 '
            '실패할 수 있어요.',
          );
          try {
            ok = await withFlutterIosSiblingBundleId<bool>(
              projectRoot: rootDir,
              baseBundleId: effectiveBundleId,
              suffixSegment: rawSuffix,
              log: job.appendLine,
              work: runOnce,
            );
          } catch (e) {
            if (failureMessageLooksLikeBundleIdPatchNoMatch(e)) {
              job.appendLine(
                '▌ ─── 자동 복구: 번들 ID 패치 불일치 → 덮어쓰기(접미사 없음) 재시도 ───',
              );
              job.appendLine(
                '▌ 원인: 백업 복구·별도 앱 접미사가 겹치면 `.접미사.접미사` 패치가 '
                '실패할 수 있어요. 같은 ID로 다시 빌드합니다.',
              );
              ok = await runOnce(effectiveBundleId);
            } else {
              job.appendLine('✗ Runner 번들 ID 패치 실패: $e');
              job._setStatus(JobStatus.failed);
              return false;
            }
          }
        } else {
          ok = await runOnce(effectiveBundleId);
        }
        if (ok && job.finishedAt != null) {
          await IosDeviceRebuildHistory.recordSuccessWallClock(
            projectRoot: rootDir,
            wall: job.finishedAt!.difference(job.startedAt),
            append: job.appendLine,
          );
          await IosBuildAutopilot.onRebuildSuccess(
            logJoined: job.log.join('\n'),
            siblingSuffix: activeSiblingSuffix,
          );
          final String deployedVer = await deployLocalVersionLabel(rootDir);
          await DeployTrackStore.instance.recordDeploy(
            projectRoot: rootDir,
            platform: DeployPlatform.iphone,
            localVersionLabel: deployedVer,
            bundleId: effectiveBundleId,
            sourceModifiedAt: await deploySourceModifiedAt(rootDir),
            success: true,
            routeLabel: job.log.join('\n').contains('Terminal')
                ? 'terminal'
                : 'in_app',
          );
        }
        return ok;
      });
    } finally {
      if (quietCoreDevice) {
        JobController.instance.popSuspendBackgroundDevicectl();
      }
    }
  }

  /// Xcode / SwiftPM / workspace iOS build + install (no Flutter).
  ///
  /// When [siblingBundleSuffix] is set, patches the resolved `project.pbxproj`
  /// the same way as Flutter sibling installs (restore on completion).
  Future<bool> rebuildNativeIosAndInstall({
    required String projectRoot,
    required String productNameGuess,
    String? bundleIdGuess,
    bool launchAfter = true,
    Job? attachJob,
    String? siblingBundleSuffix,
    bool wirelessDeploy = false,
  }) async {
    final String gateRoot = projectRoot.trim();
    if (!await iosBuildMemoryPrecheckOrProceed(
      gateRoot,
      bundleId: bundleIdGuess,
      deviceId: deviceId,
      preferTerminalWhenWireless: wirelessDeploy,
    )) {
      if (attachJob != null) {
        attachJob.appendLine(
          '✗ 메모리 부족 안내에서 취소했습니다. '
          '활동 모니터로 RAM을 확보한 뒤 다시 시도하세요.',
        );
        attachJob._setStatus(JobStatus.cancelled);
      }
      return false;
    }

    final Job job =
        attachJob ??
        JobController.instance.add(
          title: '네이티브 iOS 빌드',
          subtitle: projectRoot.split('/').last,
        );
    job.setRetrySpec(
      JobRetrySpec(
        kind: JobRetryKind.iosReinstall,
        projectRoot: gateRoot,
        bundleId: bundleIdGuess,
        deviceId: deviceId,
        deviceDisplayName: deviceDisplayName,
        wirelessDeploy: wirelessDeploy,
        siblingBundleSuffix: siblingBundleSuffix,
        busyIosBundleId: bundleIdGuess,
        productNameGuess: productNameGuess,
        nativeIos: true,
      ),
    );
    final IosHeavyJobBlock? commaBlock =
        IosHeavyJobGuard.blockNewJobIfCommaRebuildRunning(
          projectRoot: gateRoot,
          exceptJobId: job.id,
        );
    if (commaBlock != null) {
      job.appendLine('✗ ${commaBlock.reasonKo}');
      job._setStatus(JobStatus.failed);
      return false;
    }

    final String routeBundle = (bundleIdGuess ?? '').trim();
    if (routeBundle.isNotEmpty) {
      final IosBuildRouteDecision routeDecision =
          await IosBuildRouteCoordinator.requestBeforeInAppBuild(
            projectRoot: gateRoot,
            bundleId: routeBundle,
            deviceId: deviceId,
            deviceNameHint: deviceDisplayName,
            siblingBundleSuffix: siblingBundleSuffix,
            wirelessDeploy: wirelessDeploy,
            attachJob: job,
          );
      if (routeDecision == IosBuildRouteDecision.cancelled) {
        job.appendLine('✗ 빌드 방식 선택에서 취소되었습니다.');
        job._setStatus(JobStatus.cancelled);
        return false;
      }
      if (routeDecision == IosBuildRouteDecision.routedToTerminal) {
        job.appendLine('▌ **Terminal** 대기열로 네이티브 iOS 빌드·설치합니다.');
        return await waitForJobFinished(job);
      }
    }

    job.setFailureActions(<JobAction>[
      JobAction(
        label: '에디터에서 프로젝트 열기',
        tag: 'job_native_open_editor',
        run: () => _openInEditor(projectRoot),
      ),
      JobAction(
        label: 'Xcode에서 열기',
        tag: 'job_native_open_xcode',
        run: () => _openNativeOrFlutterXcode(projectRoot),
      ),
    ]);
    try {
      job.appendLine('▌ 소스 루트: $projectRoot');
      final NativeXcodeLayout? layout = discoverNativeXcodeLayout(projectRoot);
      if (layout == null) {
        job.appendLine('✗ 이 폴더 바로 아래에서 .xcodeproj 또는 .xcworkspace 를 찾지 못했어요.');
        job._setStatus(JobStatus.failed);
        return false;
      }
      final NativeXcodeLayout xl = layout;
      final List<String> schemes = await listXcodeSchemes(
        workingDirectory: projectRoot,
        layout: xl,
      );
      final String? scheme = pickSchemeName(
        schemes,
        productHint: productNameGuess,
      );
      if (scheme == null || scheme.isEmpty) {
        job.appendLine('✗ xcodebuild 가 scheme 목록을 주지 않았어요.');
        job._setStatus(JobStatus.failed);
        return false;
      }

      final IosXcodeSigningEnsureResult signingEnsure =
          await IosXcodeSigningAutofix.ensure(
            projectRoot: projectRoot,
            bundleIdentifierHint: bundleIdGuess,
            productNameHint: productNameGuess,
            log: job.appendLine,
          );
      if (!signingEnsure.ready) {
        job.appendLine(
          '✗ 네이티브 Xcode **서명·번들 ID** 자동 점검 실패. '
          'Xcode → Signing & Capabilities → Team 선택 후 다시 시도하세요.',
        );
        job._setStatus(JobStatus.failed);
        return false;
      }
      var effectiveBundleGuess = signingEnsure.effectiveBundleId;

      Future<bool> buildInstallLaunch() async {
        job.appendLine('▌ xcodebuild · scheme=$scheme (generic iOS)');
        final int code = await IosBuildSerialGate.run<int>(
          () => runXcodebuildIosDeviceRelease(
            projectRoot: projectRoot,
            layout: xl,
            scheme: scheme,
            logLine: job.appendLine,
          ),
        );
        if (code != 0) {
          job.appendLine('✗ xcodebuild 실패 (exit $code)');
          job._setStatus(JobStatus.failed);
          return false;
        }
        final Directory dd = Directory(
          derivedDataPathForDeleteFix(projectRoot),
        );
        final String? appPath = await findNewestAppUnder(dd);
        if (appPath == null) {
          job.appendLine('✗ 빌드된 .app 을 찾지 못했어요.');
          job._setStatus(JobStatus.failed);
          return false;
        }
        job.appendLine('▌ 빌드 결과: $appPath');
        final String? plistBid = await readIosAppBundleIdentifier(appPath);
        final String launchBid = (plistBid ?? effectiveBundleGuess).trim();
        if (launchBid.isEmpty) {
          job.appendLine('✗ Info.plist 에서 CFBundleIdentifier 를 읽지 못했어요.');
          job._setStatus(JobStatus.failed);
          return false;
        }
        final String installAttemptId = DateTime.now()
            .toUtc()
            .microsecondsSinceEpoch
            .toString();
        final String installSourceVersion = await deployLocalVersionLabel(
          projectRoot,
        );
        final ({String? bundleId, String? version}) buildIdentity =
            await IosFlutterDebugBundleProbe.readIdentity(appPath);
        await IosBuildInstallHistory.recordStarted(
          attemptId: installAttemptId,
          projectRoot: projectRoot,
          bundleId: launchBid,
          deviceId: deviceId,
          sourceVersion: installSourceVersion,
          route: 'in_app_native_xcode_devicectl',
          logPath: 'job:${job.id}',
        );
        final int installCode = await job.run('xcrun', <String>[
          'devicectl',
          'device',
          'install',
          'app',
          '--device',
          deviceId,
          appPath,
        ]);
        await IosBuildInstallHistory.recordInAppInstallFinished(
          attemptId: installAttemptId,
          projectRoot: projectRoot,
          bundleId: launchBid,
          deviceId: deviceId,
          sourceVersion: installSourceVersion,
          route: 'in_app_native_xcode_devicectl',
          builtBuild: buildIdentity.version ?? '',
          exitCode: installCode,
          cancelled: job.wasCancelled,
        );
        if (installCode != 0) {
          if (job.wasCancelled) return false;
          job.appendLine('✗ 설치 실패 (exit $installCode)');
          job._setStatus(JobStatus.failed);
          return false;
        }
        job.appendLine('✓ 폰에 설치 성공 ($launchBid)');
        if (!launchAfter) {
          job._setStatus(JobStatus.success);
          return true;
        }
        final int launchCode = await job.run('xcrun', <String>[
          'devicectl',
          'device',
          'process',
          'launch',
          '--device',
          deviceId,
          launchBid,
        ]);
        if (job.wasCancelled) return false;
        if (launchCode == 0) {
          job.appendLine('✓ 빌드 + 설치 + 자동 실행 완료');
          job._setStatus(JobStatus.success);
          return true;
        }
        job.appendLine('⚠ 설치는 됐지만 자동 실행 실패 (exit $launchCode).');
        job._setStatus(JobStatus.failed);
        return false;
      }

      final String? rawSuffix = siblingBundleSuffix?.trim();
      if (rawSuffix != null && rawSuffix.isNotEmpty) {
        final String base = effectiveBundleGuess.trim();
        if (base.isEmpty) {
          job.appendLine(
            '✗ 별도 앱 설치: 번들 id를 못 읽었어요. Xcode 프로젝트의 '
            'PRODUCT_BUNDLE_IDENTIFIER 를 확인해 주세요.',
          );
          job._setStatus(JobStatus.failed);
          return false;
        }
        if (!isValidSiblingBundleSuffix(rawSuffix)) {
          job.appendLine('✗ 별도 앱 접미사는 영문으로 시작하고 영문·숫자만(총 1~24자) 써 주세요.');
          job._setStatus(JobStatus.failed);
          return false;
        }
        final File? pbx = await resolveNativeMainPbxproj(
          layout: xl,
          productNameHint: productNameGuess,
        );
        if (pbx == null) {
          job.appendLine(
            '✗ 별도 앱 번들 패치: project.pbxproj 를 찾지 못했어요. '
            '루트에 .xcodeproj 가 있거나 워크스페이스가 .xcodeproj 를 참조해야 합니다.',
          );
          job._setStatus(JobStatus.failed);
          return false;
        }
        job.appendLine(
          '▌ 별도 앱: `project.pbxproj` 의 PRODUCT_BUNDLE_IDENTIFIER 를 잠시 '
          '`$base.$rawSuffix` 로 바꿉니다. 끝나면 자동 복구합니다.',
        );
        job.appendLine(
          '▌ Apple 개발자 포털/프로비저닝에 새 번들이 없으면 서명 단계에서 '
          '실패할 수 있어요.',
        );
        try {
          return await withPbxprojSiblingBundleId<bool>(
            pbxprojFile: pbx,
            baseBundleId: base,
            suffixSegment: rawSuffix,
            log: job.appendLine,
            work: (_) => buildInstallLaunch(),
          );
        } catch (e) {
          if (failureMessageLooksLikeBundleIdPatchNoMatch(e)) {
            job.appendLine('▌ ─── 자동 복구: 번들 ID 패치 불일치 → 덮어쓰기(접미사 없음) ───');
            return buildInstallLaunch();
          }
          job.appendLine('✗ 번들 id 패치 실패: $e');
          job._setStatus(JobStatus.failed);
          return false;
        }
      }

      return buildInstallLaunch();
    } catch (e) {
      job.appendLine('✗ 예외: $e');
      job._setStatus(JobStatus.failed);
      return false;
    }
  }

  /// Launches an installed app on the device.
  ///
  /// When [streamConsole] is true, the launch is run with `--console`, so the
  /// running app's stdout / stderr stream live into the job log. Closing the
  /// drawer (or cancelling the job) detaches the console.
  Future<bool> launch(String bundleId, {bool streamConsole = false}) async {
    final job = JobController.instance.add(
      title: streamConsole ? '폰에서 실행 + 로그 보기' : '폰에서 실행',
      subtitle: bundleId,
    );
    final args = <String>[
      'devicectl',
      'device',
      'process',
      'launch',
      if (streamConsole) '--console',
      '--device',
      deviceId,
      bundleId,
    ];
    if (streamConsole) {
      job.appendLine('▌ 앱이 종료되거나 「취소」를 누를 때까지 기록을 받아옵니다.');
    }
    final code = await job.run('xcrun', args);
    if (job.wasCancelled) return false;
    if (code == 0) {
      job._setStatus(JobStatus.success);
      return true;
    }
    if (failureLogLooksLikePhoneLockedAtLaunch(job.log.join('\n'))) {
      job.appendLine('⚠ 폰이 잠겨 있어서 실행이 거부됐어요. 폰 화면 잠금을 풀고 다시 시도하세요.');
      job.setFailureActions(<JobAction>[
        JobAction(
          label: '잠금 해제 후 다시 시도',
          tag: 'job_retry_after_unlock',
          run: () async {
            await Process.run('xcrun', args);
          },
        ),
      ]);
    }
    job._setStatus(JobStatus.failed);
    return false;
  }

  Future<String> _unzipIpa(String ipaPath, Job job) async {
    final tmp = await Directory.systemTemp.createTemp('deletefix_ipa_');
    final code = await job.run('unzip', <String>[
      '-q',
      ipaPath,
      '-d',
      tmp.path,
    ]);
    if (code != 0) {
      throw Exception('unzip failed (exit $code)');
    }
    final payload = Directory('${tmp.path}/Payload');
    if (!await payload.exists()) {
      throw Exception('Payload/ 디렉터리를 .ipa에서 찾지 못함');
    }
    final entries = await payload.list().toList();
    final appBundle = entries.firstWhere(
      (FileSystemEntity e) => e.path.toLowerCase().endsWith('.app'),
      orElse: () => throw Exception('.app 번들을 못 찾음'),
    );
    return appBundle.path;
  }

  Future<String> _resolveFlutter(Job job) => _resolveFlutterBin(job);
}

/// Top-level helper so non-pipeline callers (e.g. [rebuildMacAndLaunch])
/// can reuse the same `flutter` discovery logic without instantiating an
/// [InstallerPipeline].
/// Runs `flutter build ios --release` with CocoaPods PATH/shim fix and optional
/// bash-wrapper fallback when GUI PATH breaks `which pod` / `env bash`.
Future<int> _runFlutterIosReleaseBuild({
  required Job job,
  required String flutterBin,
  required List<String> buildArgs,
  required String workingDirectory,
  required Map<String, String> environment,
  bool forceBashWrapper = false,
}) async {
  final FlutterIosCocoaPodsPrepareResult prep =
      await FlutterIosCocoaPodsEnv.ensureFlutterWillSeeCocoaPods(
        baseEnv: environment,
        log: job.appendLine,
        allowWrapperHint: !forceBashWrapper,
        iosProjectRootForRepair: workingDirectory,
      );
  final Map<String, String> env = prep.environment;
  // GUI apps: always prefer bash wrapper so `flutter` inherits a Terminal-like PATH.
  var useWrapper =
      forceBashWrapper ||
      prep.needsBashWrapperForFlutter ||
      !prep.probe.flutterWillAccept;

  Future<int> runOnce() => IosBuildSerialGate.run<int>(() async {
    if (useWrapper) {
      return FlutterIosCocoaPodsEnv.runViaBashWrapper(
        run: job.run,
        executable: flutterBin,
        arguments: buildArgs,
        workingDirectory: workingDirectory,
        environment: env,
        log: job.appendLine,
      );
    }
    return job.run(
      flutterBin,
      buildArgs,
      workingDirectory: workingDirectory,
      environment: env,
      silencePhase: JobSilencePhase.iosCompile,
    );
  });

  int code = await runOnce();
  if (code != 0) {
    final String logJoined = job.log.join('\n');
    if (!useWrapper && failureLogLooksLikeShellEnvBashMissing(logJoined)) {
      job.appendLine(
        '▌ ─── 자동 복구: bash 래퍼로 flutter 재실행 (`env: bash` / exit 127) ───',
      );
      useWrapper = true;
      code = await runOnce();
    } else if (failureLogLooksLikeCocoaPodsMissingOnHost(logJoined)) {
      job.appendLine('▌ ─── 자동 복구: CocoaPods detect→repair + bash 래퍼 재시도 ───');
      final String? podBin = env['DELETE_FIX_POD_EXECUTABLE'];
      if (podBin != null) {
        await IosCocoaPodsAutoRepair.runAggressiveRepair(
          projectRoot: workingDirectory,
          podBin: podBin,
          log: job.appendLine,
        );
      }
      useWrapper = true;
      code = await runOnce();
    }
  }
  return code;
}

Future<Map<String, String>> _flutterJobEnvironment(
  Job job, {
  FlutterIosSpaceSafeBuildSession? spaceSession,
  bool logPathAugmentation = false,
}) async {
  final Map<String, String> env = await _shellEnvWithFlutterOnPath(
    job,
    logAugmentation: logPathAugmentation,
  );
  if (spaceSession != null) {
    env.addAll(FlutterIosSpaceSafeBuildLink.environmentOverlay(spaceSession));
  }
  return FlutterIosCocoaPodsEnv.augment(
    env,
    log: logPathAugmentation ? job.appendLine : null,
  );
}

Future<void> _syncSpaceSafeIosFlutterConfigs(
  Job job,
  String flutterBin,
  FlutterIosSpaceSafeBuildSession session,
) async {
  job.appendLine('▌ `flutter pub get` + ios/Flutter 경로 패치 (define flag 방지)');
  final Map<String, String> env = await _flutterJobEnvironment(
    job,
    spaceSession: session,
    logPathAugmentation: true,
  );
  await job.run(
    flutterBin,
    <String>['pub', 'get'],
    workingDirectory: session.safeBuildRoot,
    environment: env,
  );
  await FlutterIosSpaceSafeBuildLink.patchFlutterIosGeneratedPaths(
    session,
    log: job.appendLine,
  );
}

Future<String> _resolveFlutterBin(Job job) async {
  final which = await Process.run('which', <String>['flutter']);
  if (which.exitCode == 0) {
    final p = which.stdout.toString().trim();
    if (p.isNotEmpty) return p;
  }
  const candidates = <String>[
    '/opt/homebrew/bin/flutter',
    '/usr/local/bin/flutter',
  ];
  for (final p in candidates) {
    if (await File(p).exists()) return p;
  }
  job.appendLine(
    '✗ `flutter` 실행파일을 PATH에서 찾지 못했어요. /opt/homebrew/bin 또는 /usr/local/bin에 심볼릭 링크가 있는지 확인해주세요.',
  );
  throw Exception('flutter not found');
}

/// Streams the unified-log output of a *Mac* process into the job drawer.
///
/// Used by the Mac apps tab so the user can watch a running app's logs
/// without opening Console.app — they pick "콘솔 로그" on an app card and
/// the live output flows into the bottom drawer until they cancel.
Future<void> streamMacProcessLog({
  required String processName,
  String? bundlePath,
}) async {
  final job = JobController.instance.add(
    title: 'Mac 콘솔 로그',
    subtitle: processName,
  );
  job.setFailureActions(<JobAction>[
    if (bundlePath != null)
      JobAction(
        label: '앱 위치 보기',
        tag: 'mac_log_reveal',
        run: () async {
          await Process.run('open', <String>['-R', bundlePath]);
        },
      ),
    JobAction(
      label: 'Console.app 열기',
      tag: 'mac_log_open_console',
      run: () async {
        await Process.run('open', <String>['-a', 'Console']);
      },
    ),
  ]);
  job.appendLine('▌ log stream --predicate \'process == "$processName"\'');
  job.appendLine('   취소를 누르면 멈춥니다.');
  final code = await job.run('log', <String>[
    'stream',
    '--style',
    'compact',
    '--predicate',
    'process == "$processName"',
  ]);
  if (code == 0 || code == -1) {
    job._setStatus(JobStatus.success);
  } else {
    job.appendLine('✗ log stream 종료 코드 $code');
    job._setStatus(JobStatus.failed);
  }
}

/// Like [streamMacProcessLog] but limits the predicate to Error + Fault
/// messages — the macOS equivalent of "왔다 갔다 한 줄씩 다 보지 말고, 진짜
/// 빨간 줄만 모아서 라이브로 보여줘".
Future<void> streamMacProcessErrors({
  required String processName,
  String? bundlePath,
}) async {
  final job = JobController.instance.add(
    title: 'Mac 에러/Fault 라이브',
    subtitle: processName,
  );
  job.setFailureActions(<JobAction>[
    if (bundlePath != null)
      JobAction(
        label: '앱 위치 보기',
        tag: 'mac_err_reveal',
        run: () async {
          await Process.run('open', <String>['-R', bundlePath]);
        },
      ),
    JobAction(
      label: 'Console.app 열기',
      tag: 'mac_err_open_console',
      run: () async {
        await Process.run('open', <String>['-a', 'Console']);
      },
    ),
  ]);
  // Quote internal double-quotes so process names like `Cursor Helper
  // (Plugin)` survive the predicate parser.
  final String escaped = processName.replaceAll('"', r'\"');
  final String predicate =
      'process == "$escaped" && (messageType == "Error" || messageType == "Fault")';
  job.appendLine('▌ log stream --predicate \'$predicate\'');
  job.appendLine('   취소를 누르면 멈춥니다. 에러/Fault만 흘러나옵니다.');
  final code = await job.run('log', <String>[
    'stream',
    '--style',
    'compact',
    '--predicate',
    predicate,
  ]);
  if (code == 0 || code == -1) {
    job._setStatus(JobStatus.success);
  } else {
    job.appendLine('✗ log stream 종료 코드 $code');
    job._setStatus(JobStatus.failed);
  }
}

/// Best-effort: from a Mac `.app` bundle path, recover the originating
/// Flutter project root by looking for the well-known `build/macos/Build/
/// Products/{Release,Debug}/` substring. Returns null when the path is
/// something else (e.g. `/Applications/Foo.app`).
///
/// Real-world example that drove this:
///   /Users/me/Desktop/appDev/6VPN_Image_Blocker/mobile/build/macos/Build/Products/Release/6 VPN Blocker.app
///   → /Users/me/Desktop/appDev/6VPN_Image_Blocker/mobile
String? inferFlutterProjectRootFromBundle(String bundlePath) {
  const marker = '/build/macos/Build/Products/';
  final int idx = bundlePath.indexOf(marker);
  if (idx <= 0) return null;
  final String root = bundlePath.substring(0, idx);
  if (!File('$root/pubspec.yaml').existsSync()) return null;
  return root;
}

/// Infers Flutter project root from an iOS **build output** `.app` path.
String? inferFlutterProjectRootFromIosDeviceBundle(String bundlePath) {
  final String lower = bundlePath.toLowerCase();
  const List<String> markers = <String>[
    '/build/ios/iphoneos/',
    '/build/ios/release-iphoneos/',
    '/build/ios/debug-iphoneos/',
    '/build/ios/profile-iphoneos/',
  ];
  for (final String m in markers) {
    final int idx = lower.indexOf(m);
    if (idx <= 0) continue;
    final String candidate = bundlePath.substring(0, idx);
    if (File('$candidate/pubspec.yaml').existsSync()) return candidate;
  }
  return null;
}

/// Returns the `.app` host path if [path] lies on or under an app bundle.
String? flutterAppBundleHostPath(String path) {
  final String lower = path.toLowerCase();
  final int slashApp = lower.indexOf('.app/');
  if (slashApp >= 0) {
    return path.substring(0, slashApp + 4);
  }
  if (lower.endsWith('.app')) return path;
  return null;
}

Future<String?> readPubspecPackageName(String projectRoot) async {
  try {
    final File f = File('$projectRoot/pubspec.yaml');
    if (!await f.exists()) return null;
    for (final String line in await f.readAsLines()) {
      final String t = line.trimLeft();
      if (t.startsWith('name:')) {
        return t.substring(5).trim().replaceAll('"', '').replaceAll("'", '');
      }
    }
  } catch (_) {}
  return null;
}

Future<String?> tryResolveFlutterRootSiblingOfAppBundle(
  String appBundlePath,
) async {
  final Directory parent = Directory(File(appBundlePath).parent.path);
  if (!await parent.exists()) return null;
  final String? wantName = await readPubspecPackageName(appBundlePath);
  final List<String> genericHits = <String>[];
  try {
    await for (final FileSystemEntity e in parent.list(followLinks: false)) {
      if (e is! Directory) continue;
      if (e.path.toLowerCase().endsWith('.app')) continue;
      if (!await File('${e.path}/pubspec.yaml').exists()) continue;
      if (!await Directory('${e.path}/ios').exists()) continue;
      if (wantName != null) {
        final String? n = await readPubspecPackageName(e.path);
        if (n == wantName) return e.path;
      }
      genericHits.add(e.path);
    }
  } catch (_) {}
  if (genericHits.length == 1) return genericHits.single;
  return null;
}

Future<String?> tryResolveFlutterRootWalkParentsMatchingPackage(
  String appBundlePath,
) async {
  final String? want = await readPubspecPackageName(appBundlePath);
  if (want == null) return null;
  Directory d = Directory(File(appBundlePath).parent.path);
  for (int i = 0; i < 14; i++) {
    if (await File('${d.path}/pubspec.yaml').exists() &&
        await Directory('${d.path}/ios').exists()) {
      final String? n = await readPubspecPackageName(d.path);
      if (n == want) return d.path;
    }
    final Directory up = d.parent;
    if (up.path == d.path) break;
    d = up;
  }
  return null;
}

/// Folder where `flutter build ios` may run (`pubspec.yaml` + `ios/`, never a
/// naked `.app` copy on Desktop without a real toolchain).
Future<String?> resolveFlutterIosProjectRootForBuild(String raw) async {
  final String p = raw.trim();
  if (p.isEmpty) return null;

  final String? appHost = flutterAppBundleHostPath(p);
  if (appHost == null) {
    if (await File('$p/pubspec.yaml').exists() &&
        await Directory('$p/ios').exists()) {
      return p;
    }
    return null;
  }

  final String? fromMac = inferFlutterProjectRootFromBundle(appHost);
  if (fromMac != null) return fromMac;
  final String? fromIos = inferFlutterProjectRootFromIosDeviceBundle(appHost);
  if (fromIos != null) return fromIos;
  final String? sibling = await tryResolveFlutterRootSiblingOfAppBundle(
    appHost,
  );
  if (sibling != null) return sibling;
  return tryResolveFlutterRootWalkParentsMatchingPackage(appHost);
}

Future<void> purgeIosBuildArtifactsForFreshDeviceInstall(
  Job job,
  String rootDir, {
  IosBuildArtifactPurgeMode mode = IosBuildArtifactPurgeMode.incremental,
}) => purgeIosBuildArtifacts(job.appendLine, rootDir, mode: mode);

Future<int> _flutterBuildMacosReleaseJob(Job job, String projectRoot) async {
  final FlutterVersionAlignResult versionAlign =
      await ensureFlutterReleaseVersionsAligned(
        projectRoot: projectRoot,
        platform: FlutterVersionPlatform.macos,
        log: job.appendLine,
      );
  if (versionAlign.buildNumberRegressed) {
    job._setStatus(JobStatus.failed);
    return -1;
  }
  final String flutterPath = await _resolveFlutterBin(job);
  return job.run(
    flutterPath,
    flutterMacosReleaseBuildArgs(versionAlign.flags),
    workingDirectory: projectRoot,
  );
}

/// Rebuilds `flutter build macos --release` **without** launching the app.
///
/// Returns the new `.app` path, or null on failure. On success the job log
/// lists the path and attaches quick actions (run / reveal).
Future<String?> rebuildMacReleaseOnly({
  required String projectRoot,
  String? expectedBundlePath,
}) async {
  final FlutterProject? parsedProject = await ProjectScanner(
    maxDepth: 1,
  ).tryParseFlutterRoot(projectRoot);
  final Set<String> macBundleIds =
      parsedProject?.macosBundleIds.toSet() ?? <String>{};
  final Job job = JobController.instance.add(
    title: 'Mac 재빌드',
    subtitle: projectRoot.split('/').last,
  );
  job.setRetrySpec(
    JobRetrySpec(
      kind: JobRetryKind.macRebuild,
      projectRoot: projectRoot,
      bundleId: macBundleIds.length == 1 ? macBundleIds.single : null,
    ),
  );
  job.setFailureActions(<JobAction>[
    JobAction(
      label: '프로젝트 폴더 열기',
      tag: 'mac_rebuild_only_root',
      run: () async {
        await Process.run('open', <String>[projectRoot]);
      },
    ),
    JobAction(
      label: '에디터에서 열기',
      tag: 'mac_rebuild_only_editor',
      run: () => _openInEditor(projectRoot),
    ),
  ]);
  try {
    final TerminalOnlyMacBuildRoute terminalRoute =
        await TerminalOnlyMacBuildRouter.routeMacBuild(
          projectRoot: projectRoot,
          log: job.appendLine,
        );
    if (terminalRoute == TerminalOnlyMacBuildRoute.routedToTerminal) {
      job._setStatus(JobStatus.success);
      return TerminalOnlyBuildPolicy.launchedInTerminalSentinel;
    }
    if (terminalRoute == TerminalOnlyMacBuildRoute.failed) {
      job._setStatus(JobStatus.failed);
      return null;
    }
    job.appendLine(
      '▌ flutter build macos --release — 실행(open)은 하지 않습니다. '
      '최신 .app만 만듭니다.',
    );
    if (expectedBundlePath != null) {
      job.appendLine('   (Mac 탭 캐시 경로 참고: $expectedBundlePath)');
    }
    final int code = await _flutterBuildMacosReleaseJob(job, projectRoot);
    if (code != 0) {
      job.appendLine('✗ flutter build macos 실패 (exit $code)');
      job._setStatus(JobStatus.failed);
      return null;
    }
    final String? rebuilt = await _findFreshMacApp(projectRoot, job);
    if (rebuilt == null) {
      job._setStatus(JobStatus.failed);
      return null;
    }
    job.appendLine('✓ 새 빌드: $rebuilt');
    job.appendLine('▌ Mac 탭에서 초록 카드의 「실행」을 누르거나, 아래 버튼으로 바로 띄우세요.');
    job.setFailureActions(<JobAction>[
      JobAction(
        label: '방금 빌드 실행 (로그)',
        tag: 'mac_rebuild_only_launch',
        run: () async {
          await launchMacApp(rebuilt);
        },
      ),
      JobAction(
        label: 'Finder에서 .app 보기',
        tag: 'mac_rebuild_only_reveal_app',
        run: () async {
          await Process.run('open', <String>['-R', rebuilt]);
        },
      ),
      JobAction(
        label: '프로젝트 폴더 열기',
        tag: 'mac_rebuild_only_root2',
        run: () async {
          await Process.run('open', <String>[projectRoot]);
        },
      ),
    ]);
    job._setStatus(JobStatus.success);
    return rebuilt;
  } catch (e) {
    job.appendLine('✗ 예외: $e');
    job._setStatus(JobStatus.failed);
    return null;
  }
}

/// `xcodebuild` Release for **macOS** — for `.xcworkspace`, `.xcodeproj`, or
/// SwiftPM folders that contain a discoverable Xcode project at their root.
Future<String?> rebuildNativeAppleMacReleaseOnly({
  required FlutterProject project,
}) async {
  if (!isNativeAppleBuildableKind(project.kind)) return null;
  final Job job = JobController.instance.add(
    title: 'Mac 네이티브 빌드',
    subtitle: project.rootPath.split('/').last,
  );
  job.setFailureActions(<JobAction>[
    JobAction(
      label: '프로젝트 폴더 열기',
      tag: 'mac_native_rebuild_root',
      run: () async {
        await Process.run('open', <String>[project.rootPath]);
      },
    ),
    JobAction(
      label: '에디터에서 열기',
      tag: 'mac_native_rebuild_editor',
      run: () => _openInEditor(project.rootPath),
    ),
  ]);
  final NativeXcodeLayout? layout = await resolveNativeXcodeLayout(
    project.rootPath,
    destination: NativeTerminalBuildDestination.macHost,
  );
  if (layout == null) {
    job.appendLine(
      '✗ 이 폴더 바로 아래에서 .xcodeproj 또는 .xcworkspace 를 찾지 못했어요. '
      '(SwiftPM만 있고 Xcode 프로젝트가 없으면 먼저 Xcode에서 패키지를 열어 '
      '프로젝트를 만든 뒤 다시 스캔해 주세요.)',
    );
    job._setStatus(JobStatus.failed);
    return null;
  }
  try {
    final TerminalOnlyMacBuildRoute terminalRoute =
        await TerminalOnlyMacBuildRouter.routeMacBuild(
          projectRoot: project.rootPath,
          project: project,
          log: job.appendLine,
        );
    if (terminalRoute == TerminalOnlyMacBuildRoute.routedToTerminal) {
      job._setStatus(JobStatus.success);
      return TerminalOnlyBuildPolicy.launchedInTerminalSentinel;
    }
    if (terminalRoute == TerminalOnlyMacBuildRoute.failed) {
      job._setStatus(JobStatus.failed);
      return null;
    }
    job.appendLine('▌ xcodebuild · macOS Release (워크스페이스/프로젝트 자동 탐지)');
    if (project.recentMacAppPath != null) {
      job.appendLine('   (Mac 탭 캐시 경로 참고: ${project.recentMacAppPath})');
    }
    final List<String> schemes = await listXcodeSchemes(
      workingDirectory: project.rootPath,
      layout: layout,
    );
    final String? scheme = pickSchemeName(
      schemes,
      productHint: project.productName,
    );
    if (scheme == null || scheme.isEmpty) {
      job.appendLine('✗ scheme 목록을 가져오지 못했어요.');
      job._setStatus(JobStatus.failed);
      return null;
    }
    job.appendLine('▌ 선택된 scheme: $scheme');
    final int code = await runXcodebuildMacRelease(
      projectRoot: project.rootPath,
      layout: layout,
      scheme: scheme,
      logLine: job.appendLine,
    );
    if (code != 0) {
      job.appendLine('✗ xcodebuild 실패 (exit $code)');
      job._setStatus(JobStatus.failed);
      return null;
    }
    final Directory dd = Directory(
      derivedDataPathForDeleteFix(project.rootPath),
    );
    String? rebuilt = await findNewestMacAppUnder(dd);
    if (rebuilt == null) {
      job.appendLine('✗ 빌드된 macOS .app 을 DerivedData 출력에서 찾지 못했어요.');
      job._setStatus(JobStatus.failed);
      return null;
    }
    job.appendLine('✓ 새 빌드: $rebuilt');
    final bool iosArtifact = rebuilt.contains('iphoneos');
    if (iosArtifact) {
      job.appendLine(
        '▌ **iOS** 산출물입니다 — Mac에서 `open` 으로는 실행되지 않아요. '
        'iPhone 탭 → **재설치** 또는 아래 「Finder에서 .app」 후 Xcode ▶ Run.',
      );
    } else {
      job.appendLine('▌ Mac에서 앱을 실행합니다…');
      unawaited(launchMacApp(rebuilt));
    }
    job.setFailureActions(<JobAction>[
      if (!iosArtifact)
        JobAction(
          label: '방금 빌드 실행 (로그)',
          tag: 'mac_native_rebuild_launch',
          run: () async {
            await launchMacApp(rebuilt);
          },
        ),
      if (iosArtifact)
        JobAction(
          label: 'iPhone 탭에서 재설치 안내',
          tag: 'mac_native_rebuild_ios_hint',
          run: () async {
            job.appendLine('▌ 같은 프로젝트를 iPhone 탭에서 고르고 「재설치」를 누르세요.');
          },
        ),
      JobAction(
        label: 'Finder에서 .app 보기',
        tag: 'mac_native_rebuild_reveal',
        run: () async {
          await Process.run('open', <String>['-R', rebuilt]);
        },
      ),
      JobAction(
        label: '프로젝트 폴더 열기',
        tag: 'mac_native_rebuild_root2',
        run: () async {
          await Process.run('open', <String>[project.rootPath]);
        },
      ),
    ]);
    job._setStatus(JobStatus.success);
    return rebuilt;
  } catch (e) {
    job.appendLine('✗ 예외: $e');
    job._setStatus(JobStatus.failed);
    return null;
  }
}

/// Rebuilds a Flutter Mac project (`flutter build macos --release`) and
/// then launches the resulting `.app` with the same log-streaming pattern
/// as [launchMacApp].
///
/// Why this exists: Mac app cards can outlive their build directory. The
/// user clicks Play, `open -W -a` fails with NSCocoaErrorDomain 260 ("no
/// such file"), and the only fix is to rebuild — which until now meant
/// dropping to Terminal. This pipeline replaces that whole loop.
///
/// Returns the rebuilt `.app` path on success, null on any failure.
Future<String?> rebuildMacAndLaunch({
  required String projectRoot,
  required String expectedBundlePath,
  Job? attachJob,
}) async {
  final job =
      attachJob ??
      JobController.instance.add(
        title: 'Mac 재빌드 + 실행',
        subtitle: projectRoot.split('/').last,
      );
  job.setFailureActions(<JobAction>[
    JobAction(
      label: '프로젝트 폴더 열기',
      tag: 'mac_rebuild_reveal_root',
      run: () async => Process.run('open', <String>[projectRoot]),
    ),
    JobAction(
      label: '에디터에서 열기',
      tag: 'mac_rebuild_open_editor',
      run: () => _openInEditor(projectRoot),
    ),
  ]);
  try {
    final TerminalOnlyMacBuildRoute terminalRoute =
        await TerminalOnlyMacBuildRouter.routeMacBuild(
          projectRoot: projectRoot,
          log: job.appendLine,
        );
    if (terminalRoute == TerminalOnlyMacBuildRoute.routedToTerminal) {
      job._setStatus(JobStatus.success);
      return TerminalOnlyBuildPolicy.launchedInTerminalSentinel;
    }
    if (terminalRoute == TerminalOnlyMacBuildRoute.failed) {
      job._setStatus(JobStatus.failed);
      return null;
    }
    job.appendLine('▌ 이전 빌드 산출물이 사라져서 다시 빌드합니다.');
    job.appendLine('   기대 경로: $expectedBundlePath');
    final int code = await _flutterBuildMacosReleaseJob(job, projectRoot);
    if (code != 0) {
      job.appendLine('✗ flutter build macos 실패 (exit $code)');
      job._setStatus(JobStatus.failed);
      return null;
    }
    final String? rebuilt = await _findFreshMacApp(projectRoot, job);
    if (rebuilt == null) {
      job._setStatus(JobStatus.failed);
      return null;
    }
    job.appendLine('▌ open -W -a "$rebuilt" — 앱이 종료되면 자동으로 멈춥니다.');
    final openCode = await job.run('open', <String>['-W', '-a', rebuilt]);
    if (openCode == 0 || openCode == -1) {
      job.appendLine('✓ 재빌드 + 실행 완료');
      job._setStatus(JobStatus.success);
      final String ver = await deployLocalVersionLabel(projectRoot);
      await DeployTrackStore.instance.recordDeploy(
        projectRoot: projectRoot,
        platform: DeployPlatform.mac,
        localVersionLabel: ver,
        sourceModifiedAt: await deploySourceModifiedAt(projectRoot),
        success: true,
        routeLabel: 'in_app',
      );
      return rebuilt;
    }
    job.appendLine('✗ open 종료 코드 $openCode');
    job._setStatus(JobStatus.failed);
    return null;
  } catch (e) {
    job.appendLine('✗ 예외: $e');
    job._setStatus(JobStatus.failed);
    return null;
  }
}

/// Locates the freshly built `.app` under `build/macos/Build/Products/
/// Release/`. We don't assume the bundle name matches the project folder —
/// it doesn't, e.g. `mobile/` → `6 VPN Blocker.app`.
Future<String?> _findFreshMacApp(String projectRoot, Job job) async {
  final dir = Directory('$projectRoot/build/macos/Build/Products/Release');
  if (!await dir.exists()) {
    job.appendLine('✗ 빌드 결과 폴더 없음: ${dir.path}');
    return null;
  }
  final List<FileSystemEntity> entries = await dir.list().toList();
  final apps = entries
      .where((FileSystemEntity e) => e.path.toLowerCase().endsWith('.app'))
      .toList();
  if (apps.isEmpty) {
    job.appendLine('✗ Release 폴더에 .app 번들이 없음');
    return null;
  }
  apps.sort((FileSystemEntity a, FileSystemEntity b) {
    final am = a.statSync().modified;
    final bm = b.statSync().modified;
    return bm.compareTo(am);
  });
  return apps.first.path;
}

/// Launches a Mac `.app` and streams its stdout/stderr live into the job
/// drawer. Quitting the app (or cancelling) ends the job.
Future<void> launchMacApp(String bundlePath) async {
  final name = bundlePath.split('/').last.replaceAll('.app', '');
  final job = JobController.instance.add(
    title: 'Mac 앱 실행 + 로그',
    subtitle: name,
  );
  job.setFailureActions(<JobAction>[
    JobAction(
      label: '앱 위치 보기',
      tag: 'mac_launch_reveal',
      run: () async {
        await Process.run('open', <String>['-R', bundlePath]);
      },
    ),
  ]);
  job.appendLine('▌ open -W -a "$bundlePath" — 앱이 종료되면 자동으로 멈춥니다.');
  final code = await job.run('open', <String>['-W', '-a', bundlePath]);
  if (code == 0 || code == -1) {
    job._setStatus(JobStatus.success);
  } else {
    job.appendLine('✗ open 종료 코드 $code');
    job._setStatus(JobStatus.failed);
  }
}

/// Moves a Mac app to the Trash via Finder (safer than `rm -rf`).
/// Returns true when Finder confirms the move.
Future<bool> moveMacAppToTrash(String bundlePath) async {
  final job = JobController.instance.add(
    title: 'Mac 앱 휴지통으로',
    subtitle: bundlePath.split('/').last,
  );
  job.setFailureActions(<JobAction>[
    JobAction(
      label: '앱 위치 보기',
      tag: 'mac_trash_reveal',
      run: () async {
        await Process.run('open', <String>['-R', bundlePath]);
      },
    ),
  ]);
  final escaped = bundlePath.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
  final script =
      'tell application "Finder" to move POSIX file "$escaped" to trash';
  final code = await job.run('osascript', <String>['-e', script]);
  if (code == 0) {
    job.appendLine('✓ 휴지통으로 이동');
    job._setStatus(JobStatus.success);
    return true;
  }
  job.appendLine('✗ osascript 종료 코드 $code (시스템 앱이거나 권한이 없을 수 있어요)');
  job._setStatus(JobStatus.failed);
  return false;
}

/// Runs a dropped macOS `.command` shell script with `bash`. Stdout/stderr
/// stream into the job drawer so Terminal.app does not pile up extra windows.
Future<void> runDroppedCommandScript(String path) async {
  final job = JobController.instance.add(
    title: '스크립트 실행',
    subtitle: path.split('/').last,
  );
  job.setFailureActions(<JobAction>[
    JobAction(
      label: '스크립트 위치 보기',
      tag: 'cmd_reveal',
      run: () async {
        await Process.run('open', <String>['-R', path]);
      },
    ),
  ]);
  try {
    final file = File(path);
    if (!await file.exists()) {
      job.appendLine('✗ 파일 없음');
      job._setStatus(JobStatus.failed);
      return;
    }
    final cwd = file.parent.path;
    job.appendLine('▌ bash 실행 — 출력은 여기로만 (Terminal 창 안 띄움)');
    final code = await job.run('/bin/bash', <String>[
      path,
    ], workingDirectory: cwd);
    if (code == 0) {
      job.appendLine('✓ 스크립트 완료');
      job._setStatus(JobStatus.success);
    } else {
      job.appendLine('✗ 종료 코드 $code');
      job._setStatus(JobStatus.failed);
    }
  } catch (e) {
    job.appendLine('✗ $e');
    job._setStatus(JobStatus.failed);
  }
}

/// Returns true if the given filesystem path looks like a Flutter project root
/// (contains a `pubspec.yaml`).
Future<bool> isFlutterProjectFolder(String path) async {
  final dir = Directory(path);
  if (!await dir.exists()) return false;
  return File('${dir.path}/pubspec.yaml').exists();
}

Future<void> _openInEditor(String path) async {
  const candidates = <String>['Cursor', 'Visual Studio Code', 'Xcode'];
  for (final app in candidates) {
    final r = await Process.run('open', <String>['-a', app, path]);
    if (r.exitCode == 0) return;
  }
  await Process.run('open', <String>[path]);
}

Future<void> _openRunnerInXcode(String projectRoot) async {
  final ws = '$projectRoot/ios/Runner.xcworkspace';
  if (await Directory(ws).exists()) {
    await Process.run('open', <String>['-a', 'Xcode', ws]);
    return;
  }
  final proj = '$projectRoot/ios/Runner.xcodeproj';
  if (await Directory(proj).exists()) {
    await Process.run('open', <String>['-a', 'Xcode', proj]);
    return;
  }
  await Process.run('open', <String>[projectRoot]);
}

/// Opens the best Xcode entry for Flutter **or** native roots.
Future<void> _openNativeOrFlutterXcode(String projectRoot) async {
  if (await File('$projectRoot/pubspec.yaml').exists()) {
    await _openRunnerInXcode(projectRoot);
    return;
  }
  final NativeXcodeLayout? layout = discoverNativeXcodeLayout(projectRoot);
  if (layout?.workspacePath != null) {
    await Process.run('open', <String>['-a', 'Xcode', layout!.workspacePath!]);
    return;
  }
  if (layout?.projectPath != null) {
    await Process.run('open', <String>['-a', 'Xcode', layout!.projectPath!]);
    return;
  }
  await Process.run('open', <String>[projectRoot]);
}

/// In-app recovery for CocoaPods "minimum iOS" failures: edits `ios/Podfile`
/// from Dart (avoids shell `sed` / `!` issues) and runs `flutter pub get` +
/// `pod install` in a new [Job] so output streams in the drawer.
class IosPodMinRecovery {
  IosPodMinRecovery._();

  static final RegExp _platformLine = RegExp(
    r'^(\s*#?\s*)platform\s+:ios\s*,\s*',
    caseSensitive: false,
  );

  /// Uses `(cwd: …)` lines from [failedJob] to find the project root.
  static void startFromFailedJob(Job failedJob) {
    unawaited(_startPodMinAsync(failedJob));
  }

  static Future<void> _startPodMinAsync(Job failedJob) async {
    final String? rawRoot = inferProjectRootFromJobLogLines(failedJob.log);
    if (rawRoot == null || rawRoot.trim().isEmpty) {
      final Job j = JobController.instance.add(
        title: 'iOS Pod 자동 복구',
        subtitle: '경로 없음',
      );
      j.appendLine('✗ 로그에서 (cwd: …) 프로젝트 루트를 찾지 못했어요.');
      j.finishFailed();
      return;
    }
    final String trimmed = rawRoot.trim();
    final String resolved =
        (await resolveFlutterIosProjectRootForBuild(trimmed)) ?? trimmed;

    if (!await isSafeFlutterProjectRootForDestructiveIosCommands(resolved)) {
      final Job j = JobController.instance.add(
        title: 'iOS Pod 자동 복구',
        subtitle: '안전 검사 실패',
      );
      j.appendLine('▌ **Podfile 자동 수정을 건너뜁니다.** (잘못된 경로 보호)');
      j.appendLine('▌ 로그 cwd: `$trimmed`');
      if (resolved != trimmed) {
        j.appendLine('▌ 보정 시도 경로: `$resolved`');
      }
      j.finishFailed();
      return;
    }

    final String joined = failedJob.log.join('\n');
    final String minIos = extractRequiredIosDeploymentVersion(joined) ?? '15.0';
    final Job job = JobController.instance.add(
      title: 'iOS Pod 자동 복구',
      subtitle: resolved.split(Platform.pathSeparator).last,
    );
    await _run(job, resolved, minIos);
  }

  static Future<void> _run(Job job, String projectRoot, String minIos) async {
    try {
      job.appendLine(
        '▌ Podfile을 고치고 `flutter pub get` + `pod install`을 '
        '앱 안에서 실행합니다. (최소 iOS $minIos)',
      );
      final File podfile = File('$projectRoot/ios/Podfile');
      if (!await podfile.exists()) {
        job.appendLine('✗ ios/Podfile 없음: ${podfile.path}');
        job.finishFailed();
        return;
      }
      await _patchPodfilePlatform(podfile, minIos, job);
      final String flutterBin = await _resolveFlutterBin(job);
      job.appendLine('▌ flutter pub get');
      final int g = await job.run(flutterBin, <String>[
        'pub',
        'get',
      ], workingDirectory: projectRoot);
      if (g != 0) {
        job.appendLine('✗ flutter pub get 실패 (exit $g)');
        job.finishFailed();
        return;
      }
      job.appendLine('▌ pod install --repo-update (ios/)');
      final int p = await job.run('pod', <String>[
        'install',
        '--repo-update',
      ], workingDirectory: '$projectRoot/ios');
      if (p != 0) {
        job.appendLine('✗ pod install 실패 (exit $p)');
        job.finishFailed();
        return;
      }
      job.appendLine('✓ 완료. Delete Fix에서 같은 앱 「재설치」를 다시 눌러 보세요.');
      job.finishSuccess();
    } catch (e) {
      job.appendLine('✗ 예외: $e');
      job.finishFailed();
    }
  }

  static Future<void> _patchPodfilePlatform(
    File podfile,
    String minIos,
    Job job,
  ) async {
    final List<String> lines = (await podfile.readAsString()).split('\n');
    final String newLine = "platform :ios, '$minIos'";
    int? idx;
    for (int i = 0; i < lines.length; i++) {
      if (_platformLine.hasMatch(lines[i])) {
        idx = i;
        break;
      }
    }
    if (idx != null) {
      lines[idx] = newLine;
      job.appendLine('▌ Podfile: 기존 platform 줄 → `$newLine`');
    } else {
      lines.insert(0, newLine);
      lines.insert(1, '');
      job.appendLine('▌ Podfile 맨 위에 `$newLine` 추가');
    }
    await podfile.writeAsString(lines.join('\n'));
  }

  static Future<String> _resolveFlutterBin(Job job) async {
    final ProcessResult which = await Process.run('which', <String>[
      'flutter',
    ], runInShell: false);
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
    job.appendLine('✗ flutter 실행 파일을 찾지 못했습니다.');
    throw Exception('flutter not found');
  }
}

/// Cleans Flutter iOS build output and CocoaPods when **device install**
/// rejects the `.app` with a code-signature / integrity error (e.g.
/// `0xe8008014`, `objective_c.framework` invalid signature).
class IosInstallSignatureRecovery {
  IosInstallSignatureRecovery._();

  static void startFromFailedJob(Job failedJob) {
    unawaited(_startFromFailedJobAsync(failedJob));
  }

  static Future<void> _startFromFailedJobAsync(Job failedJob) async {
    final String? rawRoot = inferProjectRootFromJobLogLines(failedJob.log);
    if (rawRoot == null || rawRoot.trim().isEmpty) {
      final Job j = JobController.instance.add(
        title: 'iOS 설치 서명 복구',
        subtitle: '경로 없음',
      );
      j.appendLine('✗ 로그에서 (cwd: …) 프로젝트 루트를 찾지 못했어요.');
      j.finishFailed();
      return;
    }
    final String trimmed = rawRoot.trim();
    final String resolved =
        (await resolveFlutterIosProjectRootForBuild(trimmed)) ?? trimmed;

    if (!await isSafeFlutterProjectRootForDestructiveIosCommands(resolved)) {
      final Job j = JobController.instance.add(
        title: 'iOS 설치 서명 복구',
        subtitle: '안전 검사 실패',
      );
      j.appendLine('▌ **자동 정리를 실행하지 않았습니다.** (원본 폴더 보호)');
      j.appendLine(
        '▌ 로그의 작업 경로가 Flutter 소스 루트(`pubspec.yaml` + '
        '`ios/Runner.xcodeproj`)로 확인되지 않았거나 `.app` 번들을 가리킵니다. '
        '이 상태에서 `flutter clean` 이나 `Pods` 삭제를 돌리지 않습니다.',
      );
      j.appendLine('▌ 로그 cwd: `$trimmed`');
      if (resolved != trimmed) {
        j.appendLine('▌ 보정 시도 경로: `$resolved`');
      }
      j.appendLine('▌ 올바른 소스 폴더에서 다시 「재설치」하거나 Xcode에서 직접 정리하세요.');
      j.finishFailed();
      return;
    }

    final Job job = JobController.instance.add(
      title: 'iOS 설치 서명 복구',
      subtitle: resolved.split(Platform.pathSeparator).last,
    );
    await _run(job, resolved);
  }

  static Future<void> _run(Job job, String projectRoot) async {
    try {
      job.appendLine(
        '▌ flutter clean → build/ios 삭제 → Pods 캐시 제거 → flutter pub get → '
        'pod install (서명 꼬임·중간 산출물 문제에 자주 도움이 됩니다)',
      );
      final String flutterBin = await _resolveFlutterBin(job);
      job.appendLine('▌ flutter clean');
      final int c = await job.run(flutterBin, <String>[
        'clean',
      ], workingDirectory: projectRoot);
      if (c != 0) {
        job.appendLine('⚠ flutter clean exit $c (계속 진행)');
      }
      try {
        final Directory d = Directory('$projectRoot/build/ios');
        if (await d.exists()) {
          await d.delete(recursive: true);
          job.appendLine('▌ ✓ build/ios 삭제');
        }
      } catch (e) {
        job.appendLine('▌ ⚠ build/ios 삭제: $e');
      }
      try {
        final File lock = File('$projectRoot/ios/Podfile.lock');
        if (await lock.exists()) {
          await lock.delete();
          job.appendLine('▌ ✓ ios/Podfile.lock 삭제');
        }
      } catch (e) {
        job.appendLine('▌ ⚠ Podfile.lock 삭제: $e');
      }
      for (final String rel in <String>['ios/Pods', 'ios/.symlinks']) {
        try {
          final Directory p = Directory('$projectRoot/$rel');
          if (await p.exists()) {
            await p.delete(recursive: true);
            job.appendLine('▌ ✓ 삭제: $rel');
          }
        } catch (e) {
          job.appendLine('▌ ⚠ $rel 삭제: $e');
        }
      }
      job.appendLine('▌ flutter pub get');
      final int g = await job.run(flutterBin, <String>[
        'pub',
        'get',
      ], workingDirectory: projectRoot);
      if (g != 0) {
        job.appendLine('✗ flutter pub get 실패 (exit $g)');
        job.finishFailed();
        return;
      }
      final Directory iosDir = Directory('$projectRoot/ios');
      if (!await iosDir.exists()) {
        job.appendLine('✗ ios/ 폴더 없음');
        job.finishFailed();
        return;
      }
      job.appendLine('▌ pod install --repo-update (ios/)');
      final int p = await job.run('pod', <String>[
        'install',
        '--repo-update',
      ], workingDirectory: iosDir.path);
      if (p != 0) {
        job.appendLine('✗ pod install 실패 (exit $p)');
        job.finishFailed();
        return;
      }
      job.appendLine(
        '✓ 정리 완료. Delete Fix에서 같은 앱 「폰에 빌드·설치」 또는 「재설치」를 '
        '다시 눌러 주세요.',
      );
      job.appendLine(
        '▌ 계속 실패하면 Xcode → Runner → Signing & Capabilities 에서 '
        'Team / Automatically manage signing 을 확인하세요.',
      );
      job.finishSuccess();
    } catch (e) {
      job.appendLine('✗ 예외: $e');
      job.finishFailed();
    }
  }
}

/// User-triggered **full** iOS clean + reinstall (deletes `Release-iphoneos`).
class IosFullCleanDeviceRebuild {
  IosFullCleanDeviceRebuild._();

  static void start({
    required String deviceId,
    required String projectRoot,
    required String bundleId,
    bool launchAfter = true,
  }) {
    unawaited(
      _runAsync(
        deviceId: deviceId,
        projectRoot: projectRoot,
        bundleId: bundleId,
        launchAfter: launchAfter,
      ),
    );
  }

  static Future<void> _runAsync({
    required String deviceId,
    required String projectRoot,
    required String bundleId,
    bool launchAfter = true,
  }) async {
    final Job job = JobController.instance.add(
      title: '전체 iOS 클린 재설치',
      subtitle: projectRoot.split(Platform.pathSeparator).last,
    );
    job.appendLine(
      '▌ `Release-iphoneos` 포함 전체 산출물을 지운 뒤 재빌드합니다. '
      '**10~20분** 걸릴 수 있어요.',
    );
    final InstallerPipeline pipe = InstallerPipeline(deviceId: deviceId);
    final String resolved =
        (await resolveFlutterIosProjectRootForBuild(projectRoot)) ??
        projectRoot;
    await ensureFlutterIosRunnerBundleIdClean(
      projectRoot: resolved,
      expectedBaseBundleId: bundleId,
      log: job.appendLine,
    );
    final String flutterPath = await _resolveFlutterBin(job);
    await job.run(flutterPath, <String>['clean'], workingDirectory: resolved);
    await purgeIosBuildArtifactsForFreshDeviceInstall(
      job,
      resolved,
      mode: IosBuildArtifactPurgeMode.full,
    );
    await pipe.rebuildAndInstall(
      projectRoot: resolved,
      bundleId: bundleId,
      launchAfter: launchAfter,
      attachJob: job,
    );
  }
}

/// Re-runs `pod install` with full PATH then suggests retrying reinstall.
class IosCocoaPodsMissingRecovery {
  IosCocoaPodsMissingRecovery._();

  static void startFromFailedJob(Job failedJob) {
    unawaited(_startAsync(failedJob));
  }

  static Future<void> _startAsync(Job failedJob) async {
    final String? rawRoot = inferProjectRootFromJobLogLines(failedJob.log);
    if (rawRoot == null || rawRoot.trim().isEmpty) return;
    final String resolved =
        (await resolveFlutterIosProjectRootForBuild(rawRoot.trim())) ??
        rawRoot.trim();
    if (!await isSafeFlutterProjectRootForDestructiveIosCommands(resolved)) {
      return;
    }
    final Job job = JobController.instance.add(
      title: 'CocoaPods 복구',
      subtitle: resolved.split(Platform.pathSeparator).last,
    );
    Map<String, String> env = await _flutterJobEnvironment(
      job,
      logPathAugmentation: true,
    );
    FlutterIosSpaceSafeBuildSession? session =
        await FlutterIosSpaceSafeBuildLink.prepareSession(
          projectRoot: resolved,
          log: job.appendLine,
        );
    final String root = session?.safeBuildRoot ?? resolved;
    if (session != null) {
      env.addAll(FlutterIosSpaceSafeBuildLink.environmentOverlay(session));
    }
    final FlutterIosCocoaPodsPrepareResult prep =
        await FlutterIosCocoaPodsEnv.ensureFlutterWillSeeCocoaPods(
          baseEnv: env,
          log: job.appendLine,
          iosProjectRootForRepair: root,
        );
    env = prep.environment;
    final bool ok = await IosCocoaPodsPrepare.ensurePodsInstalled(
      log: job.appendLine,
      run: job.run,
      projectRoot: root,
      env: env,
      repoUpdate: true,
    );
    if (ok) {
      await IosCocoaPodsAutoRepair.patchFlutterIosPodsXcconfig(
        root,
        log: job.appendLine,
      );
      if (session != null) {
        await FlutterIosSpaceSafeBuildLink.patchUnsafePathsUnderIosTree(
          session,
          log: job.appendLine,
        );
      }
    }
    if (!ok) {
      job.finishFailed();
      return;
    }
    final String flutterBin = await _resolveFlutterBin(job);
    final FlutterVersionAlignResult versionAlign =
        await ensureFlutterReleaseVersionsAligned(
          projectRoot: root,
          platform: FlutterVersionPlatform.ios,
          log: job.appendLine,
        );
    if (versionAlign.buildNumberRegressed) {
      job.finishFailed();
      return;
    }
    job.appendLine('▌ flutter build ios --release (CocoaPods 복구 · bash 래퍼)');
    final int code = await _runFlutterIosReleaseBuild(
      job: job,
      flutterBin: flutterBin,
      buildArgs: flutterIosReleaseBuildArgs(versionAlign.flags),
      workingDirectory: root,
      environment: env,
      forceBashWrapper: true,
    );
    if (code == 0) {
      job.appendLine('✓ pod install + 빌드 완료. iPhone 탭에서 「재설치」로 폰에 올리세요.');
      job.finishSuccess();
    } else {
      job.appendLine('✗ flutter build 실패 (exit $code)');
      job.finishFailed();
    }
  }
}

/// Waits for concurrent xcodebuild, clears `XCBuildData`, retries one build.
class IosBuildDbLockRecovery {
  IosBuildDbLockRecovery._();

  static void startFromFailedJob(Job failedJob) {
    unawaited(_startAsync(failedJob));
  }

  static Future<void> _startAsync(Job failedJob) async {
    final String? rawRoot = inferProjectRootFromJobLogLines(failedJob.log);
    if (rawRoot == null || rawRoot.trim().isEmpty) {
      final Job j = JobController.instance.add(
        title: 'build.db 잠금 복구',
        subtitle: '경로 없음',
      );
      j.appendLine('✗ 로그에서 (cwd: …) 프로젝트 루트를 찾지 못했어요.');
      j.finishFailed();
      return;
    }
    final String resolved =
        (await resolveFlutterIosProjectRootForBuild(rawRoot.trim())) ??
        rawRoot.trim();
    if (!await isSafeFlutterProjectRootForDestructiveIosCommands(resolved)) {
      final Job j = JobController.instance.add(
        title: 'build.db 잠금 복구',
        subtitle: '안전 검사 실패',
      );
      j.finishFailed();
      return;
    }
    final Job job = JobController.instance.add(
      title: 'build.db 잠금 복구',
      subtitle: resolved.split(Platform.pathSeparator).last,
    );
    await waitForXcodeBuildDatabaseUnlock(log: job.appendLine);
    await purgeIosBuildArtifactsForFreshDeviceInstall(job, resolved);
    final FlutterVersionAlignResult versionAlign =
        await ensureFlutterReleaseVersionsAligned(
          projectRoot: resolved,
          platform: FlutterVersionPlatform.ios,
          log: job.appendLine,
        );
    if (versionAlign.buildNumberRegressed) {
      job.finishFailed();
      return;
    }
    final String flutterBin = await _resolveFlutterBin(job);
    job.appendLine('▌ flutter build ios --release (잠금 복구 후)');
    final Map<String, String> env = await _flutterJobEnvironment(job);
    final int code = await _runFlutterIosReleaseBuild(
      job: job,
      flutterBin: flutterBin,
      buildArgs: flutterIosReleaseBuildArgs(versionAlign.flags),
      workingDirectory: resolved,
      environment: env,
    );
    if (code != 0) {
      job.appendLine('✗ 빌드 실패 (exit $code)');
      job.finishFailed();
      return;
    }
    job.appendLine('✓ 빌드 성공. Delete Fix에서 「재설치」로 폰에 올리세요.');
    job.finishSuccess();
  }
}

/// Clears Xcode DerivedData / ModuleCache / Flutter temp, then rebuilds iOS.
class IosDiskFullRecovery {
  IosDiskFullRecovery._();

  static void startFromFailedJob(Job failedJob) {
    unawaited(_startAsync(failedJob));
  }

  static Future<void> _startAsync(Job failedJob) async {
    final String? rawRoot = inferProjectRootFromJobLogLines(failedJob.log);
    if (rawRoot == null || rawRoot.trim().isEmpty) {
      final Job j = JobController.instance.add(
        title: '디스크 공간 확보',
        subtitle: '경로 없음',
      );
      j.appendLine('✗ 로그에서 (cwd: …) 프로젝트 루트를 찾지 못했어요.');
      j.finishFailed();
      return;
    }
    final String trimmed = rawRoot.trim();
    final String resolved =
        (await resolveFlutterIosProjectRootForBuild(trimmed)) ?? trimmed;

    final Job job = JobController.instance.add(
      title: '디스크 공간 확보',
      subtitle: resolved.split(Platform.pathSeparator).last,
    );

    await MacStorageHogs.runAutoCleanIfEnabled(
      log: job.appendLine,
      preserveSpaceSafeMirrorRoot: resolved,
    );
    await MacDiskSpaceRecovery.runDeveloperCacheCleanup(
      log: job.appendLine,
      projectBuildRoot: resolved,
    );

    final MacDiskSpaceSnapshot? snap =
        await MacDiskSpaceRecovery.queryHomeVolume();
    if (snap != null &&
        snap.availableBytes < MacDiskSpaceRecovery.minimumBytesForIosBuild) {
      job.appendLine(
        '▌ ✗ 여전히 부족 (${MacDiskSpaceRecovery.formatBytesKo(snap.availableBytes)}). '
        '  → 시스템 설정 → 일반 → 저장 공간',
      );
      job.setFailureActions(<JobAction>[
        JobAction(
          label: 'Mac 저장 공간 열기',
          tag: 'hint_open_storage_settings',
          run: FixShortcuts.openStorageSettings,
        ),
        JobAction(
          label: '용량 큰 항목 검사',
          tag: 'hint_mac_storage_hogs_sheet',
          run: () async {
            MacStorageHogsSheetHost.tryOpen();
          },
        ),
      ]);
      job.finishFailed();
      return;
    }

    if (!await isSafeFlutterProjectRootForDestructiveIosCommands(resolved)) {
      job.appendLine(
        '▌ ✓ 캐시 정리 완료. 프로젝트 루트 안전 검사는 통과하지 못해 '
        '빌드는 건너뜁니다 — iPhone 탭에서 「재설치」를 눌러 주세요.',
      );
      job.finishSuccess();
      return;
    }

    FlutterIosSpaceSafeBuildSession? session;
    String buildRoot = resolved;
    if (FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild(
      resolved,
    )) {
      session = await FlutterIosSpaceSafeBuildLink.prepareSession(
        projectRoot: resolved,
        log: job.appendLine,
        force: true,
      );
      if (session != null) {
        buildRoot = session.safeBuildRoot;
      }
    }

    final String flutterBin = await _resolveFlutterBin(job);
    if (session != null) {
      await _syncSpaceSafeIosFlutterConfigs(job, flutterBin, session);
    }
    await purgeIosBuildArtifactsForFreshDeviceInstall(
      job,
      buildRoot,
      mode: IosBuildArtifactPurgeMode.full,
    );
    final FlutterVersionAlignResult versionAlign =
        await ensureFlutterReleaseVersionsAligned(
          projectRoot: buildRoot,
          platform: FlutterVersionPlatform.ios,
          log: job.appendLine,
        );
    if (versionAlign.buildNumberRegressed) {
      job.finishFailed();
      return;
    }
    job.appendLine('▌ flutter build ios --release (디스크 정리 후)');
    final Map<String, String> env = await _flutterJobEnvironment(
      job,
      spaceSession: session,
    );
    if (!await IosCocoaPodsPrepare.ensurePodsInstalled(
      log: job.appendLine,
      run: job.run,
      projectRoot: buildRoot,
      env: env,
    )) {
      job.finishFailed();
      return;
    }
    if (session != null) {
      await FlutterIosSpaceSafeBuildLink.forceFlutterIosGeneratedPaths(
        session,
        log: job.appendLine,
      );
    }
    final int code = await _runFlutterIosReleaseBuild(
      job: job,
      flutterBin: flutterBin,
      buildArgs: flutterIosReleaseBuildArgs(
        versionAlign.flags,
        skipPubDuringBuild: session != null,
      ),
      workingDirectory: buildRoot,
      environment: env,
      forceBashWrapper: session != null,
    );
    if (code != 0) {
      job.appendLine('✗ 빌드 실패 (exit $code)');
      job.finishFailed();
      return;
    }
    job.appendLine('✓ 빌드 성공. Delete Fix에서 「재설치」로 폰에 올리세요.');
    job.finishSuccess();
  }
}

/// Re-runs `flutter build ios --release` from a **space-safe symlink** when the
/// project path contains spaces or commas (`Improperly formatted define flag`).
class IosDefineFlagPathRecovery {
  IosDefineFlagPathRecovery._();

  static void startFromFailedJob(Job failedJob) {
    unawaited(_startFromFailedJobAsync(failedJob));
  }

  static Future<void> _startFromFailedJobAsync(Job failedJob) async {
    final String? rawRoot = inferProjectRootFromJobLogLines(failedJob.log);
    if (rawRoot == null || rawRoot.trim().isEmpty) {
      final Job j = JobController.instance.add(
        title: 'iOS 경로(define flag) 복구',
        subtitle: '경로 없음',
      );
      j.appendLine('✗ 로그에서 (cwd: …) 프로젝트 루트를 찾지 못했어요.');
      j.finishFailed();
      return;
    }
    final String trimmed = rawRoot.trim();
    final String resolved =
        (await resolveFlutterIosProjectRootForBuild(trimmed)) ?? trimmed;

    if (!await isSafeFlutterProjectRootForDestructiveIosCommands(resolved)) {
      final Job j = JobController.instance.add(
        title: 'iOS 경로(define flag) 복구',
        subtitle: '안전 검사 실패',
      );
      j.appendLine('▌ **빌드를 실행하지 않았습니다.** (원본 폴더 보호)');
      j.appendLine('▌ 로그 cwd: `$trimmed`');
      j.finishFailed();
      return;
    }

    final Job job = JobController.instance.add(
      title: 'iOS 경로(define flag) 복구',
      subtitle: resolved.split(Platform.pathSeparator).last,
    );
    await _run(job, resolved);
  }

  static Future<void> _run(Job job, String projectRoot) async {
    try {
      final FlutterIosSpaceSafeBuildSession? session =
          await FlutterIosSpaceSafeBuildLink.prepareSession(
            projectRoot: projectRoot,
            log: job.appendLine,
            force: true,
          );
      final String buildRoot = session?.safeBuildRoot ?? projectRoot;
      if (!await isSafeFlutterProjectRootForDestructiveIosCommands(buildRoot)) {
        job.appendLine('✗ 공백 없는 빌드 경로를 만들지 못했습니다.');
        job.finishFailed();
        return;
      }
      final String flutterBin = await _resolveFlutterBin(job);
      if (session != null) {
        await _syncSpaceSafeIosFlutterConfigs(job, flutterBin, session);
      }
      await purgeIosBuildArtifactsForFreshDeviceInstall(job, buildRoot);
      final FlutterVersionAlignResult versionAlign =
          await ensureFlutterReleaseVersionsAligned(
            projectRoot: buildRoot,
            platform: FlutterVersionPlatform.ios,
            log: job.appendLine,
          );
      if (versionAlign.buildNumberRegressed) {
        job.finishFailed();
        return;
      }
      job.appendLine(
        '▌ flutter build ios --release --no-pub (경로 고정 + FLUTTER_APPLICATION_PATH)',
      );
      final Map<String, String> buildEnv = await _flutterJobEnvironment(
        job,
        spaceSession: session,
      );
      if (!await IosCocoaPodsPrepare.ensurePodsInstalled(
        log: job.appendLine,
        run: job.run,
        projectRoot: buildRoot,
        env: buildEnv,
      )) {
        job.finishFailed();
        return;
      }
      if (session != null) {
        await FlutterIosSpaceSafeBuildLink.forceFlutterIosGeneratedPaths(
          session,
          log: job.appendLine,
        );
      }
      final int code = await _runFlutterIosReleaseBuild(
        job: job,
        flutterBin: flutterBin,
        buildArgs: flutterIosReleaseBuildArgs(
          versionAlign.flags,
          skipPubDuringBuild: session != null,
        ),
        workingDirectory: buildRoot,
        environment: buildEnv,
        forceBashWrapper: true,
      );
      if (code != 0) {
        job.appendLine('✗ 빌드 실패 (exit $code)');
        job.finishFailed();
        return;
      }
      final String appPath = '$buildRoot/build/ios/iphoneos/Runner.app';
      if (!await Directory(appPath).exists()) {
        job.appendLine('✗ 빌드 결과 없음: $appPath');
        job.finishFailed();
        return;
      }
      job.appendLine('✓ 빌드 성공. Delete Fix에서 같은 앱 「재설치」로 폰에 올리세요.');
      job.appendLine('▌ 산출물: $appPath');
      job.finishSuccess();
    } catch (e) {
      job.appendLine('✗ 예외: $e');
      job.finishFailed();
    }
  }

  /// `flutter run` 대체 — comma/space 경로에서 **debug** 빌드 + devicectl 설치.
  static void startDebugDeviceInstallFromFailedJob(
    Job failedJob, {
    String? deviceId,
  }) {
    unawaited(_startDebugDeviceInstallAsync(failedJob, deviceId: deviceId));
  }

  static Future<void> _startDebugDeviceInstallAsync(
    Job failedJob, {
    String? deviceId,
  }) async {
    final String? rawRoot = inferProjectRootFromJobLogLines(failedJob.log);
    if (rawRoot == null || rawRoot.trim().isEmpty) {
      final Job j = JobController.instance.add(
        title: 'Debug 설치 (경로 미러)',
        subtitle: '경로 없음',
      );
      j.appendLine('✗ 로그에서 프로젝트 루트를 찾지 못했어요.');
      j.finishFailed();
      return;
    }
    final String resolved =
        (await resolveFlutterIosProjectRootForBuild(rawRoot.trim())) ??
        rawRoot.trim();
    String? did = deviceId?.trim();
    did ??= inferDeviceIdFromJobLogLines(failedJob.log);
    if (did == null || did.isEmpty) {
      final Job j = JobController.instance.add(
        title: 'Debug 설치 (경로 미러)',
        subtitle: resolved.split(Platform.pathSeparator).last,
      );
      j.appendLine('✗ iPhone device ID 없음 — 상단에서 기기를 선택하세요.');
      j.finishFailed();
      return;
    }

    final Job job = JobController.instance.add(
      title: 'Debug 설치 (경로 미러)',
      subtitle: resolved.split(Platform.pathSeparator).last,
    );
    job.appendLine(
      '▌ 쉼표·공백 경로 → rsync 미러 + `flutter build ios --debug` + devicectl',
    );
    job.appendLine('▌ device: $did');

    try {
      final FlutterIosSpaceSafeBuildSession? session =
          await FlutterIosSpaceSafeBuildLink.prepareSession(
            projectRoot: resolved,
            log: job.appendLine,
            force: true,
          );
      final String buildRoot = session?.safeBuildRoot ?? resolved;
      final String flutterBin = await _resolveFlutterBin(job);
      if (session != null) {
        await _syncSpaceSafeIosFlutterConfigs(job, flutterBin, session);
      }
      final Map<String, String> buildEnv = await _flutterJobEnvironment(
        job,
        spaceSession: session,
      );

      job.appendLine('▌ flutter pub get');
      final int pub = await job.run(
        flutterBin,
        <String>['pub', 'get'],
        workingDirectory: buildRoot,
        environment: buildEnv,
      );
      if (pub != 0) {
        job.appendLine('✗ pub get 실패 (exit $pub)');
        job.finishFailed();
        return;
      }

      if (session != null) {
        await FlutterIosSpaceSafeBuildLink.forceFlutterIosGeneratedPaths(
          session,
          log: job.appendLine,
        );
      }

      if (!await IosCocoaPodsPrepare.ensurePodsInstalled(
        log: job.appendLine,
        run: job.run,
        projectRoot: buildRoot,
        env: buildEnv,
      )) {
        job.finishFailed();
        return;
      }

      job.appendLine('▌ flutter build ios --debug --no-pub');
      final int build = await job.run(
        flutterBin,
        <String>['build', 'ios', '--debug', '--no-pub'],
        workingDirectory: buildRoot,
        environment: buildEnv,
      );
      if (build != 0) {
        job.appendLine('✗ debug 빌드 실패 (exit $build)');
        job.finishFailed();
        return;
      }

      String? appPath;
      for (final String rel in <String>[
        'build/ios/iphoneos/Runner.app',
        'build/ios/Debug-iphoneos/Runner.app',
      ]) {
        final Directory d = Directory('$buildRoot/$rel');
        if (await d.exists()) {
          appPath = d.path;
          break;
        }
      }
      if (appPath == null) {
        job.appendLine('✗ Runner.app 없음');
        job.finishFailed();
        return;
      }
      job.appendLine('▌ artifact: $appPath');

      job.appendLine('▌ devicectl install…');
      final int inst = await job.run('xcrun', <String>[
        'devicectl',
        'device',
        'install',
        'app',
        '--device',
        did,
        appPath,
      ], workingDirectory: buildRoot);
      if (inst != 0) {
        job.appendLine('✗ 설치 실패 (exit $inst)');
        job.finishFailed();
        return;
      }

      final ProcessResult bid = await Process.run(
        '/usr/libexec/PlistBuddy',
        <String>['-c', 'Print :CFBundleIdentifier', '$appPath/Info.plist'],
      );
      final String bundle = bid.exitCode == 0
          ? bid.stdout.toString().trim()
          : '';

      final FlutterAppBuildMode installedMode =
          await IosFlutterDebugBundleProbe.detectBuildMode(appPath);

      AgentLiveContext.noteInstalledApp(
        bundleId: bundle.isEmpty ? null : bundle,
        buildMode: switch (installedMode) {
          FlutterAppBuildMode.debug => 'debug',
          FlutterAppBuildMode.profileOrRelease => 'release',
          FlutterAppBuildMode.unknown => 'unknown',
        },
        deviceLabel: did,
      );
      if (installedMode != FlutterAppBuildMode.profileOrRelease) {
        job.appendLine(
          '▌ 설치 파일이 Flutter Debug이거나 빌드 모드를 판별할 수 없습니다. '
          '이 경로는 `--debug` 빌드이므로 단독 실행 가능한 Release로 자동 복구합니다.',
        );
        if (bundle.isEmpty) {
          job.appendLine('✗ 앱 번들 ID를 읽지 못해 자동 복구를 시작하지 않았습니다.');
          job.finishFailed();
          return;
        }
        final InstallerPipeline pipeline = InstallerPipeline(deviceId: did);
        final bool repaired = await pipeline.repairStandaloneDebugFlutter(
          job: job,
          projectRoot: resolved,
          bundleId: bundle,
          attachJob: job,
        );
        if (repaired) {
          job.appendLine('✓ Debug 설치를 확인하고 Release 빌드로 교체했습니다.');
          job.finishSuccess();
          return;
        }
        pipeline.offerStandaloneDebugFlutterRepair(
          job: job,
          projectRoot: resolved,
          bundleId: bundle,
        );
        job.appendLine(
          '▌ Release 자동 복구가 완료되지 않았습니다. '
          '수동 “Release로 복구” 작업을 확인하세요.',
        );
        job.finishFailed();
        return;
      }
      job.appendLine(
        '▌ Flutter Debug로 판별되지는 않았습니다. '
        'Release/profile 형태로 확인되어 자동 교체는 하지 않았습니다.',
      );

      if (bundle.isEmpty) {
        job.appendLine('✓ 설치 완료 — 홈에서 앱 실행');
        job.finishSuccess();
        return;
      }

      job.appendLine('▌ launch…');
      final int launch = await job.run('xcrun', <String>[
        'devicectl',
        'device',
        'process',
        'launch',
        '--device',
        did,
        bundle,
      ], workingDirectory: buildRoot);
      if (launch == 0) {
        job.appendLine('✓ 설치·실행 완료');
        job.finishSuccess();
      } else {
        job.appendLine('▌ 설치는 완료 — 자동 실행만 실패 (홈에서 앱 실행)');
        job.finishSuccess();
      }
    } catch (e) {
      job.appendLine('✗ $e');
      job.finishFailed();
    }
  }
}

/// Runs [scripts/build_release.sh] from the Delete Fix **source** checkout so
/// `/Applications/Delete Fix.app` is refreshed (same as a manual Terminal run).
Future<Map<String, String>> _shellEnvWithFlutterOnPath(
  Job job, {
  bool logAugmentation = true,
}) async {
  final Map<String, String> env = Map<String, String>.from(
    Platform.environment,
  );
  final String sep = Platform.pathSeparator;
  final Set<String> prepended = <String>{};

  void prependDir(String dir) {
    if (dir.isEmpty) return;
    String n = dir.endsWith(sep) ? dir.substring(0, dir.length - 1) : dir;
    if (prepended.contains(n)) return;
    prepended.add(n);
    env['PATH'] = '$n$sep${env['PATH'] ?? ''}';
  }

  /// Common locations for Homebrew + user gem installs (CocoaPods).
  Future<void> prependStandardToolBins() async {
    for (final String d in <String>['/opt/homebrew/bin', '/usr/local/bin']) {
      if (await Directory(d).exists()) {
        prependDir(d);
      }
    }
    final String? home = Platform.environment['HOME'];
    if (home == null) return;
    prependDir('$home${sep}bin');
    final Directory gemRoot = Directory('$home/.gem/ruby');
    if (await gemRoot.exists()) {
      try {
        await for (final FileSystemEntity v in gemRoot.list(
          followLinks: false,
        )) {
          if (v is! Directory) continue;
          final String bin = '${v.path}${sep}bin';
          if (await File('$bin${sep}pod').exists()) {
            prependDir(bin);
          }
        }
      } catch (_) {}
    }
    final Directory localGem = Directory('$home/.local/share/gem/ruby');
    if (await localGem.exists()) {
      try {
        await for (final FileSystemEntity v in localGem.list(
          followLinks: false,
        )) {
          if (v is! Directory) continue;
          final String bin = '${v.path}${sep}bin';
          if (await File('$bin${sep}pod').exists()) {
            prependDir(bin);
          }
        }
      } catch (_) {}
    }
    final String rb = '$home/.rbenv/shims';
    if (await Directory(rb).exists()) {
      prependDir(rb);
    }
  }

  Future<void> prependFlutterIfPresent(String dir) async {
    if (dir.isEmpty) return;
    final String n = dir.endsWith(sep) ? dir.substring(0, dir.length - 1) : dir;
    if (await File('$n${sep}flutter').exists()) {
      prependDir(n);
    }
  }

  await prependStandardToolBins();

  try {
    final String? fr = Platform.environment['FLUTTER_ROOT'];
    if (fr != null && fr.isNotEmpty) {
      await prependFlutterIfPresent('$fr${sep}bin');
    }
  } catch (_) {}

  try {
    final String shell = Platform.environment['SHELL'] ?? '/bin/zsh';
    final ProcessResult r = await Process.run(shell, <String>[
      '-l',
      '-c',
      r'printf "%s\n" "$(command -v flutter 2>/dev/null)" "$(command -v pod 2>/dev/null)"',
    ], runInShell: false);
    if (r.exitCode == 0) {
      for (final String line in const LineSplitter().convert(
        r.stdout.toString(),
      )) {
        final String p = line.trim();
        if (p.isEmpty || !await File(p).exists()) continue;
        prependDir(File(p).parent.path);
      }
      if (logAugmentation) {
        job.appendLine('▌ PATH 보강 ($shell -l): flutter·pod 위치 반영');
      }
    }
  } catch (_) {}

  const List<String> brewBins = <String>['/opt/homebrew/bin', '/usr/local/bin'];
  for (final String d in brewBins) {
    await prependFlutterIfPresent(d);
  }

  final String? home = Platform.environment['HOME'];
  if (home != null) {
    for (final String rel in <String>[
      'flutter/bin',
      'fvm/default/bin',
      'development/flutter/bin',
    ]) {
      await prependFlutterIfPresent('$home$sep$rel');
    }
    for (final String root in <String>[
      '/opt/homebrew/Caskroom/flutter',
      '/usr/local/Caskroom/flutter',
    ]) {
      final Directory cask = Directory(root);
      if (await cask.exists()) {
        try {
          await for (final FileSystemEntity e in cask.list(
            followLinks: false,
          )) {
            if (e is! Directory) continue;
            await prependFlutterIfPresent('${e.path}/flutter/bin');
          }
        } catch (_) {}
      }
    }
  }

  if (logAugmentation) {
    job.appendLine(
      '▌ PATH: Flutter + CocoaPods(pod)용 표준 경로를 앞에 붙였어요. '
      '빌드 전 `pod install` 을 Delete Fix가 자동 실행합니다.',
    );
  }
  return env;
}

Future<void> runDeleteFixReleaseBuildJob({
  required String repoRoot,
  bool fullClean = false,
}) async {
  final String scriptPath = '$repoRoot/scripts/build_release.sh';
  final File script = File(scriptPath);
  if (!await script.exists()) {
    final Job job = JobController.instance.add(
      title: 'Delete Fix 최신 빌드',
      subtitle: '스크립트 없음',
    );
    job.appendLine('✗ 이 경로에 scripts/build_release.sh 가 없어요:\n   $scriptPath');
    job.finishFailed();
    return;
  }
  final Job job = JobController.instance.add(
    title: 'Delete Fix 최신 빌드',
    subtitle: repoRoot.split('/').last,
  );
  unawaited(
    CrashSessionTracker.instance.markSelfBuildRunning(repoRoot: repoRoot),
  );
  AppActivityConsole.instance.log('자체 빌드 시작 · $repoRoot', tag: 'self_build');
  job.setFailureActions(<JobAction>[
    JobAction(
      label: 'Terminal에서 자체 빌드',
      tag: 'df_self_build_terminal',
      run: () async {
        await DeleteFixSelfBuildTerminal.launch(repoRoot: repoRoot);
      },
    ),
    JobAction(
      label: '자체 빌드 명령 복사',
      tag: 'df_self_build_copy',
      run: () async {
        await DeleteFixSelfBuildTerminal.copyRecipe(repoRoot: repoRoot);
      },
    ),
    JobAction(
      label: '저장소 폴더 열기',
      tag: 'df_self_open_root',
      run: () async {
        await Process.run('open', <String>[repoRoot]);
      },
    ),
  ]);
  try {
    final String modeFlag = fullClean ? '--full-clean' : '--fast';
    job.appendLine(
      '▌ scripts/build_release.sh $modeFlag\n'
      '   (${fullClean ? "전체 클린" : "증분 — flutter clean 생략"} · macOS release → /Applications)',
    );
    if (!fullClean) {
      job.appendLine('▌ Dart 컴파일 실패 시 자동으로 `--full-clean` 한 번 더 시도합니다.');
    }
    Map<String, String> env = await DeleteFixSelfBuildEnv.augment(
      await _shellEnvWithFlutterOnPath(job, logAugmentation: true),
    );
    env['DELETE_FIX_SELF_BUILD'] = '1';
    job.appendLine(
      '▌ 자체 빌드 PATH: `/usr/bin`·`git`·Homebrew·flutter 가 보이도록 '
      '스크립트 환경을 보강했습니다.',
    );
    if (!await DeleteFixSelfBuildPreflight.analyzeOk(
      repoRoot: repoRoot,
      log: job.appendLine,
    )) {
      job.finishFailed();
      return;
    }
    Future<int> runScript(List<String> args) => job.run(
      '/bin/bash',
      args,
      workingDirectory: repoRoot,
      environment: env,
    );
    int code = await runScript(<String>[scriptPath, modeFlag]);
    if (code != 0 && code != -1) {
      String logJoined = job.log.join('\n');
      if (failureLogLooksLikeSelfBuildMinimalPath(logJoined)) {
        job.appendLine(
          '▌ ─── 자동 복구: PATH·UTF-8 (`dirname` / `git` / CocoaPods) 재시도 ───',
        );
        env = await DeleteFixSelfBuildEnv.augment(
          Map<String, String>.from(Platform.environment),
        );
        code = await runScript(<String>[scriptPath, modeFlag]);
        logJoined = job.log.join('\n');
      }
      if (code != 0 &&
          code != -1 &&
          await MacDiskSpaceRecovery.shouldAttemptIosDiskRecovery(logJoined)) {
        job.appendLine('▌ ─── 자동 복구: Mac 디스크 부족 → 개발 캐시 정리 후 재빌드 ───');
        await MacDiskSpaceRecovery.runDeveloperCacheCleanup(
          log: job.appendLine,
          projectBuildRoot: repoRoot,
        );
        await MacStorageHogs.runAutoCleanIfEnabled(log: job.appendLine);
        code = await runScript(<String>[
          scriptPath,
          fullClean ? '--full-clean' : '--fast',
        ]);
        logJoined = job.log.join('\n');
      }
      if (code != 0 && code != -1 && DartCompileAutofix.isEligible(logJoined)) {
        job.appendLine('▌ ─── 자동 코딩 수리 (Dart 컴파일) ───');
        final bool patched = await DartCompileAutofix.attemptRecovery(
          projectRoot: repoRoot,
          logText: logJoined,
          log: job.appendLine,
        );
        if (patched) {
          if (!await DeleteFixSelfBuildPreflight.analyzeOk(
            repoRoot: repoRoot,
            log: job.appendLine,
            allowAutofix: false,
          )) {
            job.finishFailed();
            return;
          }
          code = await runScript(<String>[scriptPath, modeFlag]);
          logJoined = job.log.join('\n');
        }
      }
      if (!fullClean && code != 0 && code != -1) {
        final bool dartSyntaxOnly =
            failureLogLooksLikeFlutterDartCompileError(logJoined) &&
            (logJoined.contains("isn't a type") ||
                logJoined.contains('unawaited') ||
                logJoined.contains(r"A '$' has special meaning"));
        final bool needsRecovery =
            !dartSyntaxOnly &&
            (failureLogLooksLikeFlutterDartCompileError(logJoined) ||
                failureLogLooksLikeXcodeBuildDatabaseLocked(logJoined) ||
                logJoined.contains('package_config.json does not exist') ||
                logJoined.contains('BUILD INTERRUPTED'));
        if (dartSyntaxOnly) {
          job.appendLine(
            '▌ **소스 문법 오류** — `--full-clean` 재시도를 건너뜁니다. '
            '`flutter analyze` 로 고친 뒤 다시 빌드하세요.',
          );
        }
        if (needsRecovery) {
          job.appendLine(
            '▌ ─── 자동 복구: 빌드 실패 → `flutter clean` 포함 전체 클린 재시도 ───',
          );
          code = await runScript(<String>[scriptPath, '--full-clean']);
        }
      }
    }
    if (code == 0 || code == -1) {
      job.appendLine(
        '✓ 빌드 완료 — /Applications/Delete Fix.app 갱신됨.\n'
        '   새 버전을 실행하기 위해 앱을 재시작합니다…',
      );
      final bool desktopOk =
          await DeleteFixDesktopShortcuts.refreshLatestOnDesktop();
      if (desktopOk) {
        job.appendLine(
          '▌ ✓ 바탕화면 바로가기 갱신 — ${await DeleteFixDesktopShortcuts.latestLabel()}',
        );
      } else {
        job.appendLine(
          '▌ 바탕화면 바로가기는 스크립트 빌드 시 갱신됩니다 '
          '(Finder 권한이 없으면 생략).',
        );
      }
      job.finishSuccess();
      // Launch the freshly-installed binary and quit this stale instance.
      await CrashSessionTracker.instance.markPlannedExit('self_build_restart');
      await Process.run('open', <String>['-n', '/Applications/Delete Fix.app']);
      await Future<void>.delayed(const Duration(milliseconds: 800));
      exit(0);
    } else {
      job.appendLine('✗ 종료 코드 $code');
      job.finishFailed();
    }
  } catch (e) {
    job.appendLine('✗ $e');
    job.finishFailed();
  }
}
