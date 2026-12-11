import 'dart:async';

import 'package:flutter/foundation.dart';

import 'deploy_backlog_service.dart';
import 'mac_app_store.dart';
import 'models.dart';
import 'project_store.dart';
import 'lag_operation_tracker.dart';
import 'lag_workload_class.dart';
import 'runtime_activity_monitor.dart';
import 'silent_log.dart';
import 'source_roots.dart';
import 'ui_nag_prefs.dart';

/// Result of one coordinated disk scan (projects + Mac apps + optional backlog).
class UnifiedScanResult {
  const UnifiedScanResult({
    required this.projectCount,
    required this.macAppCount,
    required this.scannedProjects,
    required this.scannedMacApps,
    required this.reusedCache,
  });

  final int projectCount;
  final int macAppCount;
  final bool scannedProjects;
  final bool scannedMacApps;
  final bool reusedCache;
}

/// **One scan pass** shared by iPhone / Mac / Android / deploy backlog UIs.
///
/// Avoids walking source trees twice (e.g. `ProjectStore.rescan` + tab rescan).
class UnifiedScanCoordinator extends ChangeNotifier {
  UnifiedScanCoordinator._();
  static final UnifiedScanCoordinator instance = UnifiedScanCoordinator._();

  static const Duration defaultMinRescanGap = Duration(minutes: 2);

  bool _refreshing = false;
  DateTime? _lastRefreshAt;
  UnifiedScanResult? _lastResult;

  bool get isRefreshing => _refreshing;
  DateTime? get lastRefreshAt => _lastRefreshAt;
  UnifiedScanResult? get lastResult => _lastResult;

  /// Full refresh: [SourceRoots] → [ProjectStore] → [MacAppStore] → backlog.
  Future<UnifiedScanResult> refresh({
    bool scanProjects = true,
    bool scanMacApps = true,
    bool refreshDeployBacklog = false,
    List<InstalledIosApp> iphoneApps = const <InstalledIosApp>[],
    bool force = false,
    Duration? minRescanGap,
  }) async {
    final Duration gap =
        minRescanGap ?? await UiNagPrefs.unifiedScanMinGap();
    if (_refreshing) {
      while (_refreshing) {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
      return _lastResult ??
          const UnifiedScanResult(
            projectCount: 0,
            macAppCount: 0,
            scannedProjects: false,
            scannedMacApps: false,
            reusedCache: true,
          );
    }

    final DateTime now = DateTime.now();
    final bool cacheFresh = !force &&
        _lastRefreshAt != null &&
        now.difference(_lastRefreshAt!) < gap &&
        (!scanProjects || ProjectStore.instance.scannedAt != null) &&
        (!scanMacApps || MacAppStore.instance.scannedAt != null);

    if (cacheFresh) {
      if (refreshDeployBacklog) {
        await _refreshDeployBacklogOnly(iphoneApps: iphoneApps);
      }
      final UnifiedScanResult cached = UnifiedScanResult(
        projectCount: ProjectStore.instance.projects.length,
        macAppCount: MacAppStore.instance.apps.length,
        scannedProjects: false,
        scannedMacApps: false,
        reusedCache: true,
      );
      _lastResult = cached;
      return cached;
    }

    _refreshing = true;
    notifyListeners();
    var didProjects = false;
    var didMac = false;
    final String lagOpId = LagOperationTracker.instance.begin(
      titleKo: '프로젝트·앱 목록 스캔',
      detailKo: scanProjects && scanMacApps
          ? 'Flutter 프로젝트 + Mac 앱 폴더를 읽는 중'
          : scanProjects
              ? 'Flutter 프로젝트 폴더를 읽는 중'
              : 'Mac 앱 폴더를 읽는 중',
      workloadClass: LagWorkloadClass.maintenance,
      platformHint: 'mac',
    );

    try {
      if (scanProjects) {
        await _measureWorkload('project-scan', () async {
          await SourceRoots.instance.load();
          await ProjectStore.instance.rescan();
        });
        didProjects = true;
      }
      if (scanMacApps) {
        await _measureWorkload('mac-app-scan', () async {
          await MacAppStore.instance.load();
          await MacAppStore.instance.rescan();
        });
        didMac = true;
      }
      if (refreshDeployBacklog) {
        await _measureWorkload('deploy-backlog', () async {
          await _refreshDeployBacklogOnly(iphoneApps: iphoneApps);
        });
      }

      _lastRefreshAt = DateTime.now();
      final UnifiedScanResult result = UnifiedScanResult(
        projectCount: ProjectStore.instance.projects.length,
        macAppCount: MacAppStore.instance.apps.length,
        scannedProjects: didProjects,
        scannedMacApps: didMac,
        reusedCache: false,
      );
      _lastResult = result;
      return result;
    } catch (e, st) {
      await SilentLog.error('unified_scan', e, stackTrace: st);
      rethrow;
    } finally {
      LagOperationTracker.instance.end(lagOpId);
      _refreshing = false;
      notifyListeners();
    }
  }

  Future<void> _measureWorkload(
    String label,
    Future<void> Function() action,
  ) async {
    final Stopwatch stopwatch = Stopwatch()..start();
    try {
      await action();
    } finally {
      stopwatch.stop();
      RuntimeActivityMonitor.instance.recordWorkloadTiming(
        label,
        stopwatch.elapsed,
      );
    }
  }

  /// Recomputes deploy backlog from **already scanned** [ProjectStore] data.
  Future<void> _refreshDeployBacklogOnly({
    required List<InstalledIosApp> iphoneApps,
  }) async {
    await DeployBacklogService.instance.refresh(
      projects: ProjectStore.instance.projects,
      iphoneApps: iphoneApps,
      macApps: MacAppStore.instance.apps,
    );
  }

  /// Backlog only — no tree walk (e.g. after a single reinstall).
  Future<void> refreshDeployBacklogFromCache({
    List<InstalledIosApp> iphoneApps = const <InstalledIosApp>[],
  }) async {
    await _refreshDeployBacklogOnly(iphoneApps: iphoneApps);
    notifyListeners();
  }
}
