import 'dart:async';
import 'dart:io';

import 'mac_app_store.dart';
import 'models.dart';
import 'project_store.dart';
import 'silent_log.dart';
import 'source_roots.dart';
import 'unified_scan_coordinator.dart';
import 'runtime_activity_monitor.dart';

/// Background refresh for Mac / project scans: cheap fingerprint checks on a
/// timer, full rescans only when something material changed — not a fixed
/// "every minute" hammer and not a stale "yesterday" cache.
class ScanRefreshCoordinator {
  ScanRefreshCoordinator._();
  static final ScanRefreshCoordinator instance = ScanRefreshCoordinator._();

  Timer? _timer;
  String? _quietFingerprint;
  DateTime? _lastFullRescan;
  bool _rescanScheduled = false;

  /// How often we *look* for changes (stat calls only; no full walk).
  static const Duration _pollInterval = Duration(seconds: 90);

  /// Quiet period after a full rescan so rapid file churn does not stack jobs.
  static const Duration _minGapBetweenRescans = Duration(minutes: 2);

  /// After detecting drift, wait briefly so save bursts collapse into one scan.
  static const Duration _debounce = Duration(milliseconds: 1400);

  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(_pollInterval, (_) => unawaited(_onTick()));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// App returned to foreground — opportunistic refresh (still rate-limited).
  void onAppResumed() {
    if (_hasIncompleteScan) {
      unawaited(_retryIncompleteScans());
      return;
    }
    unawaited(_considerRefresh('app_resumed'));
  }

  bool get _hasIncompleteScan =>
      ProjectStore.instance.scannedAt == null ||
      MacAppStore.instance.scannedAt == null;

  /// A scan cancelled by an app lifecycle transition leaves scannedAt null.
  /// Retry once after any in-flight coordinated scan settles.
  Future<void> _retryIncompleteScans() async {
    Future<void> refreshMissing() async {
      final bool projectsMissing = ProjectStore.instance.scannedAt == null;
      final bool appsMissing = MacAppStore.instance.scannedAt == null;
      if (!projectsMissing && !appsMissing) return;
      await UnifiedScanCoordinator.instance.refresh(
        scanProjects: projectsMissing,
        scanMacApps: appsMissing,
        force: true,
      );
    }

    await refreshMissing();
    await refreshMissing();
  }

  /// User switched to the Mac tab — catch up if scans are aging, then run
  /// the usual fingerprint pass.
  void onMacTabVisible() {
    unawaited(_onMacTabVisible());
  }

  Future<void> _onMacTabVisible() async {
    await _staleIfOldOnTab();
    await _considerRefresh('mac_tab');
  }

  /// If the last successful scan is "getting old", refresh once so the tab
  /// does not feel stuck on yesterday's timestamp when nothing on disk moved.
  Future<void> _staleIfOldOnTab() async {
    if (MacAppStore.instance.scanning || ProjectStore.instance.scanning) {
      return;
    }
    final DateTime now = DateTime.now();
    final DateTime? macAt = MacAppStore.instance.scannedAt;
    final DateTime? projAt = ProjectStore.instance.scannedAt;
    const Duration maxAge = Duration(minutes: 12);
    final bool macOld =
        macAt == null || now.difference(macAt) > maxAge;
    final bool projOld =
        projAt == null || now.difference(projAt) > maxAge;
    if (!macOld && !projOld) return;
    if (_lastFullRescan != null &&
        now.difference(_lastFullRescan!) < _minGapBetweenRescans) {
      return;
    }
    try {
      await UnifiedScanCoordinator.instance.refresh(
        scanProjects: true,
        scanMacApps: true,
        force: true,
      );
      _lastFullRescan = DateTime.now();
      _quietFingerprint = await _measureFingerprint();
    } catch (e, st) {
      await SilentLog.error('scan_refresh_tab_stale', e, stackTrace: st);
    }
  }

  Future<void> _onTick() async {
    await _considerRefresh('timer');
  }

  Future<void> _considerRefresh(String reason) async {
    if (MacAppStore.instance.scanning || ProjectStore.instance.scanning) {
      return;
    }
    final String fp = await _measureFingerprint();
    if (_quietFingerprint == null) {
      _quietFingerprint = fp;
      return;
    }
    if (fp == _quietFingerprint) {
      return;
    }
    final DateTime now = DateTime.now();
    if (_lastFullRescan != null &&
        now.difference(_lastFullRescan!) < _minGapBetweenRescans) {
      return;
    }
    if (_rescanScheduled) return;
    _rescanScheduled = true;
    await Future<void>.delayed(_debounce);
    _rescanScheduled = false;
    if (MacAppStore.instance.scanning || ProjectStore.instance.scanning) {
      return;
    }
    final String fp2 = await _measureFingerprint();
    if (fp2 == _quietFingerprint) {
      return;
    }
    try {
      await UnifiedScanCoordinator.instance.refresh(
        scanProjects: true,
        scanMacApps: true,
        force: true,
      );
      _lastFullRescan = DateTime.now();
      _quietFingerprint = await _measureFingerprint();
    } catch (e, st) {
      await SilentLog.error('scan_refresh_coordinator', e, stackTrace: st);
    }
  }

  /// Stable string of mtimes for roots, pubspecs, and known `.app` bundles.
  Future<String> _fingerprint() async {
    final List<String> parts = <String>[];

    final List<String> roots = List<String>.from(SourceRoots.instance.roots)
      ..sort();
    for (final String r in roots) {
      try {
        final FileStat st = await FileStat.stat(r);
        parts.add('root:$r:${st.modified.millisecondsSinceEpoch}');
      } catch (_) {
        parts.add('root:$r:missing');
      }
    }

    final List<FlutterProject> projects =
        List<FlutterProject>.from(ProjectStore.instance.projects)
          ..sort((FlutterProject a, FlutterProject b) =>
              a.rootPath.compareTo(b.rootPath));
    for (final FlutterProject p in projects) {
      final StringBuffer buf = StringBuffer('proj:${p.rootPath}');
      try {
        final File pub = File('${p.rootPath}/pubspec.yaml');
        if (await pub.exists()) {
          buf.write(':pub:${(await pub.stat()).modified.millisecondsSinceEpoch}');
        }
      } catch (_) {
        buf.write(':pub:err');
      }
      if (p.recentMacAppPath != null) {
        try {
          final String ap = p.recentMacAppPath!;
          if (await Directory(ap).exists()) {
            buf.write(
              ':app:${(await FileStat.stat(ap)).modified.millisecondsSinceEpoch}',
            );
          } else {
            buf.write(':app:missing');
          }
        } catch (_) {
          buf.write(':app:err');
        }
      }
      parts.add(buf.toString());
    }

    final List<String> bundlePaths = MacAppStore.instance.apps
        .map((a) => a.bundlePath)
        .toList()
      ..sort();
    int n = 0;
    for (final String path in bundlePaths) {
      if (n++ > 400) break;
      try {
        if (await Directory(path).exists()) {
          parts.add(
            'mac:$path:${(await FileStat.stat(path)).modified.millisecondsSinceEpoch}',
          );
        } else {
          parts.add('mac:$path:missing');
        }
      } catch (_) {
        parts.add('mac:$path:err');
      }
    }

    return parts.join('\n');
  }

  Future<String> _measureFingerprint() async {
    final Stopwatch stopwatch = Stopwatch()..start();
    try {
      return await _fingerprint();
    } finally {
      stopwatch.stop();
      RuntimeActivityMonitor.instance.recordWorkloadTiming(
        'scan-fingerprint',
        stopwatch.elapsed,
      );
    }
  }
}
