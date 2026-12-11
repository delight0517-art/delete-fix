import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'lag_event_store.dart';
import 'lag_operation_tracker.dart';
import 'lag_workload_class.dart';
import 'silent_log.dart';
import 'system_pressure_probe.dart';

/// Detects UI jank, frame gaps, and CPU spikes; persists episodes for agents.
class UiResponsivenessMonitor extends ChangeNotifier
    with WidgetsBindingObserver {
  UiResponsivenessMonitor._();
  static final UiResponsivenessMonitor instance = UiResponsivenessMonitor._();

  static const int _slowFrameMs = 48;
  static const int _severeFrameMs = 500;
  static const int _freezeGapMs = 1200;
  static const int _freezeGapSoftMs = 500;
  /// Gaps this large are usually sleep / background / display off — not jank.
  static const int _backgroundGapIgnoreMs = 60000;
  static const double _cpuSpikePercent = 120.0;
  static const Duration _overlayMinVisible = Duration(milliseconds: 1500);
  static const Duration _cpuSampleInterval = Duration(seconds: 5);
  static const Duration _pressureSampleMinGap = Duration(seconds: 25);
  static const Duration _episodeCooldown = Duration(seconds: 10);

  bool _bootstrapped = false;
  bool _timingsHooked = false;
  DateTime? _lastFrameEndWall;
  int _consecutiveSlowFrames = 0;
  LagEpisode? _openEpisode;
  DateTime? _overlayShownAt;
  DateTime? _lastEpisodeClosedAt;
  DateTime? _lastPressureSampleAt;
  double? _lastCpuPercent;
  Timer? _cpuTimer;
  bool _overlayDismissed = false;
  bool _appResumed = true;

  bool get overlayVisible {
    final LagEpisode? ep = _openEpisode;
    if (ep == null || _overlayDismissed) return false;
    if (LagOperationTracker.instance.hasExternalTerminalHandoff) return false;
    if (ep.classification == LagWorkloadClass.maintenance) return false;
    if (_overlayShownAt == null) return false;
    if (ep.classification == LagWorkloadClass.expectedHeavy) {
      return true;
    }
    if (ep.severity == LagEpisodeSeverity.severe) return true;
    return DateTime.now().difference(_overlayShownAt!) >= _overlayMinVisible;
  }

  LagEpisode? get openEpisode => _openEpisode;
  double? get lastCpuPercent => _lastCpuPercent;

  @visibleForTesting
  bool get debugIsAppResumed => _appResumed;

  void dismissOverlay() {
    _overlayDismissed = true;
    notifyListeners();
  }

  Future<void> bootstrap() async {
    if (_bootstrapped) return;
    _bootstrapped = true;
    WidgetsBinding.instance.addObserver(this);
    _appResumed =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _hookTimings();
    LagOperationTracker.instance.addListener(_onOpsChanged);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bool resumed = state == AppLifecycleState.resumed;
    if (_appResumed == resumed) return;
    _appResumed = resumed;
    // A frame gap spanning app suspension is not time spent blocked in UI.
    // Reset the baseline so the first frame after wake cannot trigger a false lag report.
    _lastFrameEndWall = null;
    _consecutiveSlowFrames = 0;
  }

  void _hookTimings() {
    if (_timingsHooked) return;
    _timingsHooked = true;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  void _onOpsChanged() {
    if (_openEpisode != null) {
      _openEpisode!.activeOperations =
          LagOperationTracker.instance.activeOperations;
      _openEpisode!.classification = _classifyCurrent();
      LagEventStore.scheduleOpenEpisodeWrite(_openEpisode!);
    }
    _syncCpuSampler();
    notifyListeners();
  }

  void _onTimings(List<FrameTiming> timings) {
    if (!_appResumed) return;
    for (final FrameTiming t in timings) {
      final int frameEndUs =
          t.timestampInMicroseconds(FramePhase.rasterFinishWallTime);
      if (frameEndUs <= 0) continue;

      final DateTime frameEnd =
          DateTime.fromMicrosecondsSinceEpoch(frameEndUs);
      final int frameMs = (t.totalSpan.inMicroseconds / 1000).round();

      int? gapMs;
      if (_lastFrameEndWall != null) {
        gapMs = frameEnd.difference(_lastFrameEndWall!).inMilliseconds;
      }
      _lastFrameEndWall = frameEnd;

      if (_shouldIgnoreFrameGap(gapMs)) {
        _consecutiveSlowFrames = 0;
        continue;
      }

      final bool gapFreeze = gapMs != null && gapMs >= _freezeGapMs;
      final bool gapSoftFreeze = gapMs != null &&
          gapMs >= _freezeGapSoftMs &&
          frameMs >= _slowFrameMs;

      if (gapFreeze || gapSoftFreeze) {
        _noteFrameIssue(
          frameMs: frameMs,
          gapMs: gapMs,
          trigger: gapFreeze
              ? 'frame_gap_${gapMs}ms'
              : 'frame_gap_slow_${gapMs}ms_${frameMs}ms',
        );
        continue;
      }

      if (frameMs >= _slowFrameMs) {
        _consecutiveSlowFrames++;
        if (frameMs >= _severeFrameMs || _consecutiveSlowFrames >= 5) {
          _noteFrameIssue(
            frameMs: frameMs,
            gapMs: null,
            trigger: frameMs >= _severeFrameMs
                ? 'severe_frame_${frameMs}ms'
                : 'slow_frame_streak',
          );
        }
      } else {
        _consecutiveSlowFrames = 0;
        _maybeCloseEpisode();
      }
    }
  }

  bool _canOpenNewEpisode(LagEpisodeSeverity sev) {
    if (sev == LagEpisodeSeverity.severe) return true;
    if (_lastEpisodeClosedAt == null) return true;
    return DateTime.now().difference(_lastEpisodeClosedAt!) >= _episodeCooldown;
  }

  void _noteFrameIssue({
    required int frameMs,
    required int? gapMs,
    required String trigger,
  }) {
    final LagWorkloadClass klass = _classifyCurrent();
    if (klass == LagWorkloadClass.maintenance) {
      return;
    }

    final LagEpisodeSeverity sev = _severityFor(frameMs: frameMs, gapMs: gapMs);
    if (_openEpisode == null && !_canOpenNewEpisode(sev)) {
      return;
    }

    if (_openEpisode == null) {
      _overlayDismissed = false;
      _openEpisode = LagEpisode(
        id: 'lag_${DateTime.now().microsecondsSinceEpoch}',
        startedAt: DateTime.now(),
        trigger: trigger,
        classification: klass,
        severity: sev,
        peakFrameMs: frameMs,
        frameGapMs: gapMs,
        activeOperations: LagOperationTracker.instance.activeOperations,
      );
      _overlayShownAt = DateTime.now();
      LagEventStore.scheduleOpenEpisodeWrite(_openEpisode!);
      unawaited(
        SilentLog.info(
          'ui_lag',
          'open id=${_openEpisode!.id} trigger=$trigger class=${klass.label}',
        ),
      );
      _startCpuSampler();
    } else {
      final LagEpisode ep = _openEpisode!;
      ep.classification = klass;
      if (sev.index > ep.severity.index) {
        ep.severity = sev;
        _overlayDismissed = false;
      }
      ep.peakFrameMs = _maxInt(ep.peakFrameMs, frameMs);
      if (gapMs != null) {
        ep.frameGapMs = _maxInt(ep.frameGapMs, gapMs);
      }
      ep.slowFrameCount++;
      ep.activeOperations = LagOperationTracker.instance.activeOperations;
      LagEventStore.scheduleOpenEpisodeWrite(ep);
    }
    notifyListeners();
    if (sev == LagEpisodeSeverity.severe) {
      unawaited(_sampleCpu(forcePressure: true));
    }
  }

  void _maybeCloseEpisode() {
    final LagEpisode? ep = _openEpisode;
    if (ep == null) return;
    if (LagOperationTracker.instance.hasExpectedHeavyWork &&
        ep.trigger == 'expected_heavy_work') {
      return;
    }
    if (ep.duration < const Duration(milliseconds: 900)) return;
    _closeEpisode();
  }

  void notifyHeavyWorkOverlay() {
    if (_openEpisode != null) return;
    if (LagOperationTracker.instance.hasExternalTerminalHandoff) return;
    final ActiveLagOperation? op =
        LagOperationTracker.instance.primaryOperation;
    if (op == null ||
        op.workloadClass != LagWorkloadClass.expectedHeavy ||
        op.elapsed < const Duration(seconds: 4)) {
      return;
    }
    _overlayDismissed = false;
    _openEpisode = LagEpisode(
      id: 'heavy_${DateTime.now().microsecondsSinceEpoch}',
      startedAt: op.startedAt,
      trigger: 'expected_heavy_work',
      classification: LagWorkloadClass.expectedHeavy,
      severity: LagEpisodeSeverity.moderate,
      activeOperations: LagOperationTracker.instance.activeOperations,
    );
    _overlayShownAt = DateTime.now();
    LagEventStore.scheduleOpenEpisodeWrite(_openEpisode!);
    _startCpuSampler();
    notifyListeners();
  }

  void endHeavyWorkOverlayIfIdle() {
    final LagEpisode? ep = _openEpisode;
    if (ep == null) return;
    if (ep.trigger != 'expected_heavy_work') return;
    if (LagOperationTracker.instance.hasExpectedHeavyWork) return;
    _closeEpisode();
  }

  void _closeEpisode() {
    final LagEpisode? ep = _openEpisode;
    if (ep == null) return;
    ep.endedAt = DateTime.now();
    ep.activeOperations = LagOperationTracker.instance.activeOperations;
    _lastEpisodeClosedAt = DateTime.now();
    unawaited(LagEventStore.recordEpisode(ep));
    _openEpisode = null;
    _overlayShownAt = null;
    _syncCpuSampler();
    notifyListeners();
  }

  void _startCpuSampler() {
    if (_cpuTimer != null) return;
    unawaited(_sampleCpu());
    _cpuTimer = Timer.periodic(_cpuSampleInterval, (_) {
      unawaited(_sampleCpu());
    });
  }

  void _stopCpuSampler() {
    _cpuTimer?.cancel();
    _cpuTimer = null;
  }

  void _syncCpuSampler() {
    if (_openEpisode != null ||
        LagOperationTracker.instance.hasExpectedHeavyWork) {
      _startCpuSampler();
    } else {
      _stopCpuSampler();
    }
  }

  Future<void> _sampleCpu({bool forcePressure = false}) async {
    if (!Platform.isMacOS) return;
    try {
      final double? cpu = await _readSelfCpuPercent();
      if (cpu == null) return;
      _lastCpuPercent = cpu;

      final bool spike = cpu >= _cpuSpikePercent;
      final LagEpisode? ep = _openEpisode;
      if (ep != null) {
        ep.peakCpuPercent = _maxDouble(ep.peakCpuPercent, cpu);
        if (ep.cpuSamples.length < 12) {
          ep.cpuSamples.add(<String, dynamic>{
            'at': DateTime.now().toIso8601String(),
            'cpuPercent': cpu,
          });
        }
      }

      if (spike &&
          ep == null &&
          LagOperationTracker.instance.hasExpectedHeavyWork) {
        _overlayDismissed = false;
        _openEpisode = LagEpisode(
          id: 'cpu_${DateTime.now().microsecondsSinceEpoch}',
          startedAt: DateTime.now(),
          trigger: 'cpu_spike_${cpu.toStringAsFixed(0)}',
          classification: LagWorkloadClass.expectedHeavy,
          severity: cpu >= 250
              ? LagEpisodeSeverity.severe
              : LagEpisodeSeverity.moderate,
          peakCpuPercent: cpu,
          activeOperations: LagOperationTracker.instance.activeOperations,
          cpuSamples: <Map<String, dynamic>>[
            <String, dynamic>{
              'at': DateTime.now().toIso8601String(),
              'cpuPercent': cpu,
            },
          ],
        );
        _overlayShownAt = DateTime.now();
        LagEventStore.scheduleOpenEpisodeWrite(_openEpisode!);
        notifyListeners();
      }

      final bool wantPressure = forcePressure ||
          (spike && ep != null && ep.severity == LagEpisodeSeverity.severe);
      if (wantPressure) {
        await _maybeSamplePressure(ep);
      }
    } catch (_) {}
  }

  Future<void> _maybeSamplePressure(LagEpisode? ep) async {
    final DateTime now = DateTime.now();
    if (_lastPressureSampleAt != null &&
        now.difference(_lastPressureSampleAt!) < _pressureSampleMinGap) {
      return;
    }
    _lastPressureSampleAt = now;
    try {
      final String? project =
          LagOperationTracker.instance.primaryOperation?.projectPath;
      final SystemPressureSnapshot snap = await SystemPressureProbe.sample(
        projectRootForDisk: project,
      );
      if (ep != null && ep.pressureSnapshots.length < 4) {
        ep.pressureSnapshots.add(snap.toJson());
        LagEventStore.scheduleOpenEpisodeWrite(ep);
      }
    } catch (_) {}
  }

  static bool _shouldIgnoreFrameGap(int? gapMs) {
    if (gapMs != null && gapMs >= _backgroundGapIgnoreMs) {
      return true;
    }
    final AppLifecycleState? life = WidgetsBinding.instance.lifecycleState;
    if (life != null &&
        life != AppLifecycleState.resumed &&
        (gapMs ?? 0) >= _freezeGapMs) {
      return true;
    }
    return false;
  }

  static LagWorkloadClass _classifyCurrent() {
    if (LagOperationTracker.instance.hasExpectedHeavyWork) {
      return LagWorkloadClass.expectedHeavy;
    }
    final ActiveLagOperation? primary =
        LagOperationTracker.instance.primaryOperation;
    if (primary != null) return primary.workloadClass;
    return LagWorkloadClass.unexpectedJank;
  }

  static LagEpisodeSeverity _severityFor({
    required int frameMs,
    required int? gapMs,
  }) {
    if ((gapMs ?? 0) >= 2000 || frameMs >= 500) {
      return LagEpisodeSeverity.severe;
    }
    if ((gapMs ?? 0) >= 1200 || frameMs >= 200) {
      return LagEpisodeSeverity.moderate;
    }
    return LagEpisodeSeverity.mild;
  }

  static int? _maxInt(int? a, int b) {
    if (a == null) return b;
    return a > b ? a : b;
  }

  static double? _maxDouble(double? a, double b) {
    if (a == null) return b;
    return a > b ? a : b;
  }

  static Future<double?> _readSelfCpuPercent() async {
    try {
      final ProcessResult r = await Process.run(
        'ps',
        <String>['-p', '$pid', '-o', '%cpu='],
      ).timeout(const Duration(seconds: 2));
      if (r.exitCode != 0) return null;
      return double.tryParse(r.stdout.toString().trim());
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  void debugReset() {
    _openEpisode = null;
    _overlayShownAt = null;
    _overlayDismissed = false;
    _consecutiveSlowFrames = 0;
    _lastFrameEndWall = null;
    _lastEpisodeClosedAt = null;
    _stopCpuSampler();
    notifyListeners();
  }
}
