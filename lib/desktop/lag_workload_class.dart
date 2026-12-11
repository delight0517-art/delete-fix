/// Whether high CPU / UI blocking is expected for the active work.
enum LagWorkloadClass {
  /// Xcode, Gradle, full-disk scan, self-build — user should wait.
  expectedHeavy('expected_heavy', '정상 부하', '예상된 무거운 작업'),

  /// Background sync, light refresh — should not freeze UI for long.
  maintenance('maintenance', '백그라운드', '가벼운 유지 작업'),

  /// No registered heavy job but UI stalled — investigate.
  unexpectedJank('unexpected_jank', 'UI 응답 지연', '비정상 UI 멈춤');

  const LagWorkloadClass(this.label, this.badgeKo, this.headlineKo);
  final String label;
  final String badgeKo;
  final String headlineKo;
}

/// One row in [LagOperationTracker] while work is in flight.
class ActiveLagOperation {
  const ActiveLagOperation({
    required this.id,
    required this.titleKo,
    required this.detailKo,
    required this.workloadClass,
    required this.startedAt,
    this.progress,
    this.platformHint,
    this.projectPath,
    this.jobId,
    this.externalTerminalHandoff = false,
  });

  final String id;
  final String titleKo;
  final String detailKo;
  final LagWorkloadClass workloadClass;
  final DateTime startedAt;
  final double? progress;
  final String? platformHint;
  final String? projectPath;
  final String? jobId;

  /// Delete Fix is waiting on Terminal.app — not doing heavy work in-process.
  final bool externalTerminalHandoff;

  Duration get elapsed => DateTime.now().difference(startedAt);

  int? get remainingPercent {
    if (progress == null) return null;
    final int remain = ((1.0 - progress!.clamp(0.0, 1.0)) * 100).round();
    return remain.clamp(0, 100);
  }

  int? get donePercent {
    if (progress == null) return null;
    return (progress!.clamp(0.0, 1.0) * 100).round();
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'titleKo': titleKo,
        'detailKo': detailKo,
        'workloadClass': workloadClass.label,
        'startedAt': startedAt.toIso8601String(),
        'elapsedMs': elapsed.inMilliseconds,
        'progress': progress,
        'remainingPercent': remainingPercent,
        'platformHint': platformHint,
        'projectPath': projectPath,
        'jobId': jobId,
        'externalTerminalHandoff': externalTerminalHandoff,
      };
}

/// Severity bucket for a responsiveness episode.
enum LagEpisodeSeverity {
  mild('mild'),
  moderate('moderate'),
  severe('severe');

  const LagEpisodeSeverity(this.label);
  final String label;
}

/// One detected lag / freeze episode (UI jank or heavy-work overlay).
class LagEpisode {
  LagEpisode({
    required this.id,
    required this.startedAt,
    required this.trigger,
    required this.classification,
    this.endedAt,
    this.severity = LagEpisodeSeverity.mild,
    this.peakFrameMs,
    this.peakCpuPercent,
    this.slowFrameCount = 0,
    this.activeOperations = const <ActiveLagOperation>[],
    this.frameGapMs,
    this.cpuSamples = const <Map<String, dynamic>>[],
    this.pressureSnapshots = const <Map<String, dynamic>>[],
  });

  final String id;
  final DateTime startedAt;
  DateTime? endedAt;
  final String trigger;
  LagWorkloadClass classification;
  LagEpisodeSeverity severity;
  int? peakFrameMs;
  double? peakCpuPercent;
  int slowFrameCount;
  List<ActiveLagOperation> activeOperations;
  int? frameGapMs;
  List<Map<String, dynamic>> cpuSamples;
  List<Map<String, dynamic>> pressureSnapshots;

  bool get isOpen => endedAt == null;

  Duration get duration =>
      (endedAt ?? DateTime.now()).difference(startedAt);

  bool get isLegitimateHeavy =>
      classification == LagWorkloadClass.expectedHeavy;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'startedAt': startedAt.toIso8601String(),
        'endedAt': endedAt?.toIso8601String(),
        'durationMs': duration.inMilliseconds,
        'trigger': trigger,
        'classification': classification.label,
        'severity': severity.label,
        'isLegitimateHeavy': isLegitimateHeavy,
        'peakFrameMs': peakFrameMs,
        'peakCpuPercent': peakCpuPercent,
        'slowFrameCount': slowFrameCount,
        'frameGapMs': frameGapMs,
        'activeOperations':
            activeOperations.map((ActiveLagOperation o) => o.toJson()).toList(),
        'cpuSamples': cpuSamples,
        'pressureSnapshots': pressureSnapshots,
      };
}
