import 'package:flutter/foundation.dart';

import 'lag_workload_class.dart';

/// Registers what Delete Fix is doing so lag logs name the culprit operation.
class LagOperationTracker extends ChangeNotifier {
  LagOperationTracker._();
  static final LagOperationTracker instance = LagOperationTracker._();

  final Map<String, _LagOpEntry> _active = <String, _LagOpEntry>{};

  List<ActiveLagOperation> get activeOperations {
    final List<ActiveLagOperation> out = _active.values
        .map((_LagOpEntry e) => e.snapshot())
        .toList()
      ..sort(
        (ActiveLagOperation a, ActiveLagOperation b) =>
            _priority(b.workloadClass).compareTo(_priority(a.workloadClass)),
      );
    return out;
  }

  ActiveLagOperation? get primaryOperation =>
      activeOperations.isEmpty ? null : activeOperations.first;

  bool get hasExpectedHeavyWork => activeOperations.any(
        (ActiveLagOperation o) =>
            o.workloadClass == LagWorkloadClass.expectedHeavy,
      );

  /// Terminal.app is running the build — suppress misleading full-screen lag UI.
  bool get hasExternalTerminalHandoff => activeOperations.any(
        (ActiveLagOperation o) => o.externalTerminalHandoff,
      );

  /// Starts tracking [titleKo]. Returns an id — pass to [update] / [end].
  String begin({
    required String titleKo,
    required String detailKo,
    required LagWorkloadClass workloadClass,
    String? id,
    double? progress,
    String? platformHint,
    String? projectPath,
    String? jobId,
  }) {
    final String opId =
        id ?? 'lag_${DateTime.now().microsecondsSinceEpoch}';
    _active[opId] = _LagOpEntry(
      id: opId,
      titleKo: titleKo,
      detailKo: detailKo,
      workloadClass: workloadClass,
      startedAt: DateTime.now(),
      progress: progress,
      platformHint: platformHint,
      projectPath: projectPath,
      jobId: jobId,
    );
    notifyListeners();
    return opId;
  }

  void update(
    String opId, {
    String? titleKo,
    String? detailKo,
    double? progress,
    LagWorkloadClass? workloadClass,
    bool? externalTerminalHandoff,
  }) {
    final _LagOpEntry? e = _active[opId];
    if (e == null) return;
    var changed = false;
    if (titleKo != null && titleKo != e.titleKo) {
      e.titleKo = titleKo;
      changed = true;
    }
    if (detailKo != null && detailKo != e.detailKo) {
      e.detailKo = detailKo;
      changed = true;
    }
    if (progress != null) {
      final double clamped = progress.clamp(0.0, 1.0);
      if (e.progress != clamped) {
        e.progress = clamped;
        changed = true;
      }
    }
    if (workloadClass != null && workloadClass != e.workloadClass) {
      e.workloadClass = workloadClass;
      changed = true;
    }
    if (externalTerminalHandoff != null &&
        externalTerminalHandoff != e.externalTerminalHandoff) {
      e.externalTerminalHandoff = externalTerminalHandoff;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void end(String opId) {
    if (_active.remove(opId) != null) {
      notifyListeners();
    }
  }

  void endAllForJob(String jobId) {
    final List<String> ids = _active.entries
        .where((MapEntry<String, _LagOpEntry> e) => e.value.jobId == jobId)
        .map((MapEntry<String, _LagOpEntry> e) => e.key)
        .toList();
    for (final String id in ids) {
      _active.remove(id);
    }
    if (ids.isNotEmpty) notifyListeners();
  }

  static int _priority(LagWorkloadClass c) => switch (c) {
        LagWorkloadClass.expectedHeavy => 3,
        LagWorkloadClass.maintenance => 2,
        LagWorkloadClass.unexpectedJank => 1,
      };

  /// Maps a job title to workload + platform for lag overlays.
  static ({LagWorkloadClass workload, String? platform}) classifyJob(
    String title,
    String subtitle,
  ) {
    final String t = title.toLowerCase();
    final String s = subtitle.toLowerCase();
    String? platform;
    if (t.contains('android') || s.contains('android')) {
      platform = 'android';
    } else if (t.contains('mac ') ||
        (t.contains('mac') && !t.contains('ios') && !t.contains('iphone'))) {
      platform = 'mac';
    } else if (t.contains('iphone') ||
        t.contains('ios') ||
        t.contains('재설치') ||
        t.contains('설치')) {
      platform = 'ios';
    }

    if (t.contains('delete fix') ||
        t.contains('재설치') ||
        t.contains('빌드') ||
        t.contains('terminal') ||
        t.contains('android') ||
        t.contains('apk') ||
        t.contains('mac ')) {
      return (
        workload: LagWorkloadClass.expectedHeavy,
        platform: platform ?? 'mac',
      );
    }
    if (t.contains('스캔') || t.contains('scan')) {
      return (
        workload: LagWorkloadClass.maintenance,
        platform: platform,
      );
    }
    return (workload: LagWorkloadClass.maintenance, platform: platform);
  }
}

class _LagOpEntry {
  _LagOpEntry({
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
  String titleKo;
  String detailKo;
  LagWorkloadClass workloadClass;
  final DateTime startedAt;
  double? progress;
  final String? platformHint;
  final String? projectPath;
  final String? jobId;
  bool externalTerminalHandoff;

  ActiveLagOperation snapshot() => ActiveLagOperation(
        id: id,
        titleKo: titleKo,
        detailKo: detailKo,
        workloadClass: workloadClass,
        startedAt: startedAt,
        progress: progress,
        platformHint: platformHint,
        projectPath: projectPath,
        jobId: jobId,
        externalTerminalHandoff: externalTerminalHandoff,
      );
}
