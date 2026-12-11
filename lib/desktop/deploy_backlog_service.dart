import 'dart:io';

import 'package:flutter/foundation.dart';

import 'android_export_prefs.dart';
import 'deploy_platform_targets.dart';
import 'deploy_track_store.dart';
import 'duplicate_project_groups.dart';
import 'models.dart';
import 'mac_apps.dart';
import 'project_store.dart';
import 'source_roots.dart';
import 'website_deploy_prefs.dart';
import 'website_project.dart';
import 'website_project_discovery.dart';

/// Scans projects vs deploy history + device versions → backlog list.
class DeployBacklogService extends ChangeNotifier {
  DeployBacklogService._();
  static final DeployBacklogService instance = DeployBacklogService._();

  List<DeployBacklogEntry> _allEntries = <DeployBacklogEntry>[];
  DateTime? _scannedAt;
  bool _scanning = false;
  int _projectCount = 0;

  List<DeployBacklogEntry> get needsDeployEntries => _allEntries
      .where((DeployBacklogEntry e) => e.needsDeploy)
      .toList(growable: false);

  List<DeployBacklogEntry> get allEntries =>
      List<DeployBacklogEntry>.unmodifiable(_allEntries);

  List<DeployBacklogEntry> get excludedEntries => _allEntries
      .where((DeployBacklogEntry e) => e.excluded)
      .toList(growable: false);

  int get needsDeployCount => needsDeployEntries.length;
  int get excludedCount =>
      _allEntries.where((DeployBacklogEntry e) => e.excluded).length;
  int get totalEntryCount => _allEntries.length;
  int get projectCount => _projectCount;
  DateTime? get scannedAt => _scannedAt;
  bool get scanning => _scanning;

  int countForPlatform(DeployPlatform platform) => needsDeployEntries
      .where((DeployBacklogEntry e) => e.platform == platform)
      .length;

  int allCountForPlatform(DeployPlatform platform) => _allEntries
      .where((DeployBacklogEntry e) => e.platform == platform)
      .length;

  List<DeployBacklogEntry> filtered({
    DeployPlatform? platform,
    bool needsOnly = true,
    bool hiddenOnly = false,
  }) {
    Iterable<DeployBacklogEntry> it = _allEntries;
    if (hiddenOnly) {
      it = it.where((DeployBacklogEntry e) => e.excluded);
    } else if (needsOnly) {
      it = it.where((DeployBacklogEntry e) => e.needsDeploy);
    }
    if (platform != null) {
      it = it.where((DeployBacklogEntry e) => e.platform == platform);
    }
    return it.toList(growable: false);
  }

  Future<void> refresh({
    List<FlutterProject>? projects,
    List<InstalledIosApp> iphoneApps = const <InstalledIosApp>[],
    List<MacApp> macApps = const <MacApp>[],
  }) async {
    if (_scanning) return;
    _scanning = true;
    notifyListeners();

    await DeployTrackStore.instance.load();
    final List<FlutterProject> list =
        projects ?? ProjectStore.instance.projects;

    final Set<String> staleDuplicateRoots = <String>{
      for (final DuplicateProjectGroup g in groupDuplicateProjects(list))
        for (final FlutterProject d in g.duplicates) d.rootPath,
    };

    _projectCount = list
        .where(
          (FlutterProject p) =>
              !staleDuplicateRoots.contains(p.rootPath) &&
              DeployPlatformTargets.projectEligibleForBacklog(p),
        )
        .length;

    final List<DeployBacklogEntry> out = <DeployBacklogEntry>[];

    for (final FlutterProject p in list) {
      if (staleDuplicateRoots.contains(p.rootPath)) continue;
      if (!DeployPlatformTargets.projectEligibleForBacklog(p)) continue;

      if (await DeployPlatformTargets.hasIos(p)) {
        final DeployBacklogEntry? e = await _scanOne(
          project: p,
          platform: DeployPlatform.iphone,
          deviceVersion: _iphoneVersionFor(p, iphoneApps),
        );
        if (e != null) out.add(e);
      }

      if (await DeployPlatformTargets.hasMac(p)) {
        final DeployBacklogEntry? e = await _scanOne(
          project: p,
          platform: DeployPlatform.mac,
          deviceVersion: _macVersionFor(p, macApps),
          macBuiltAppPath: p.recentMacAppPath,
        );
        if (e != null) out.add(e);
      }

      if (await DeployPlatformTargets.hasAndroid(p)) {
        final DeployBacklogEntry? e = await _scanOne(
          project: p,
          platform: DeployPlatform.android,
          deviceVersion: null,
          androidExportPath: AndroidExportPrefs.instance.lastExportPathFor(
            p.rootPath,
          ),
        );
        if (e != null) out.add(e);
      }

      if (await WebsiteDeployPrefs.getFeatureEnabled() &&
          await DeployPlatformTargets.hasWebsite(p.rootPath)) {
        final WebsiteProject? web = await websiteProjectFromRoot(p.rootPath);
        if (web != null) {
          final DeployBacklogEntry? e = await _scanWebsite(web);
          if (e != null) out.add(e);
        }
      }
    }

    if (await WebsiteDeployPrefs.getFeatureEnabled()) {
      await SourceRoots.instance.load();
      final Set<String> flutterRootsNorm = list
          .map((FlutterProject p) => _normRoot(p.rootPath))
          .toSet();
      final List<WebsiteProject> websites =
          await WebsiteProjectDiscovery.discover(
            extraRoots: list.map((FlutterProject p) => p.rootPath),
          );
      for (final WebsiteProject w in websites) {
        if (flutterRootsNorm.contains(_normRoot(w.rootPath))) continue;
        final DeployBacklogEntry? e = await _scanWebsite(w);
        if (e != null) out.add(e);
      }
    }

    final Map<String, DeployBacklogEntry> deduped =
        <String, DeployBacklogEntry>{};
    for (final DeployBacklogEntry e in out) {
      deduped[DeployTrackStore.recordKey(e.projectRoot, e.platform)] = e;
    }
    final List<DeployBacklogEntry> merged = deduped.values.toList();
    merged.sort(_sortEntries);
    _allEntries = merged;
    _scannedAt = DateTime.now();
    _scanning = false;
    notifyListeners();
  }

  /// After [DeployTrackStore] writes — update one row without rescanning (no UI flash).
  void applyEntryTrackPatch({
    required String projectRoot,
    required DeployPlatform platform,
    bool? excluded,
    bool? selected,
  }) {
    var changed = false;
    for (final DeployBacklogEntry e in _allEntries) {
      if (e.projectRoot != projectRoot || e.platform != platform) continue;
      if (excluded != null) {
        e.excluded = excluded;
        if (excluded) e.selected = false;
        changed = true;
      }
      if (selected != null) {
        e.selected = selected;
        changed = true;
      }
      break;
    }
    if (changed) notifyListeners();
  }

  /// After [DeployTrackStore.restoreAllExcluded] — unhide all rows in memory.
  void applyAllUnexcluded() {
    var changed = false;
    for (final DeployBacklogEntry e in _allEntries) {
      if (!e.excluded) continue;
      e.excluded = false;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  static int _sortEntries(DeployBacklogEntry a, DeployBacklogEntry b) {
    final int needA = a.needsDeploy ? 0 : 1;
    final int needB = b.needsDeploy ? 0 : 1;
    if (needA != needB) return needA.compareTo(needB);
    final int c = a.backlogPathLabel.toLowerCase().compareTo(
      b.backlogPathLabel.toLowerCase(),
    );
    if (c != 0) return c;
    return a.platform.index.compareTo(b.platform.index);
  }

  static String? _iphoneVersionFor(
    FlutterProject p,
    List<InstalledIosApp> apps,
  ) {
    for (final String bid in p.iosBundleIds) {
      for (final InstalledIosApp a in apps) {
        if (a.bundleIdentifier == bid) return a.version;
      }
    }
    return null;
  }

  static String? _macVersionFor(FlutterProject p, List<MacApp> apps) {
    for (final String bid in p.macosBundleIds) {
      for (final MacApp a in apps) {
        if (a.bundleId == bid) {
          final String? s = a.shortVersion;
          final String? b = a.version;
          if (s != null && b != null) return '$s ($b)';
          return s ?? b;
        }
      }
    }
    if (p.recentMacAppPath != null && p.recentMacAppPath!.isNotEmpty) {
      return '로컬 빌드 (.app)';
    }
    return null;
  }

  Future<DeployBacklogEntry?> _scanOne({
    required FlutterProject project,
    required DeployPlatform platform,
    String? deviceVersion,
    String? androidExportPath,
    String? macBuiltAppPath,
  }) async {
    final String local = await deployLocalVersionLabel(project.rootPath);
    final DateTime? modified = await deploySourceModifiedAt(project.rootPath);
    final DeployTrackRecord? rec = DeployTrackStore.instance.getRecord(
      project.rootPath,
      platform,
    );

    await DeployTrackStore.instance.touchSource(
      projectRoot: project.rootPath,
      platform: platform,
      localVersionLabel: local,
      sourceModifiedAt: modified,
      bundleId: platform == DeployPlatform.iphone
          ? (project.iosBundleIds.isNotEmpty
                ? project.iosBundleIds.first
                : null)
          : platform == DeployPlatform.mac
          ? (project.macosBundleIds.isNotEmpty
                ? project.macosBundleIds.first
                : null)
          : null,
    );

    final List<DeployBacklogReason> reasons = <DeployBacklogReason>[];

    if (rec == null || !rec.lastDeploySuccess) {
      reasons.add(DeployBacklogReason.neverDeployed);
    }

    if (rec != null &&
        deployVersionLabelsDiffer(local, rec.lastDeployedVersionLabel)) {
      reasons.add(DeployBacklogReason.versionMismatch);
    }

    if (deviceVersion != null &&
        deployVersionLabelsDiffer(
          local,
          _normalizeDeviceVersion(deviceVersion),
        )) {
      if (!reasons.contains(DeployBacklogReason.versionMismatch)) {
        reasons.add(DeployBacklogReason.versionMismatch);
      }
      if (compareDeployVersions(local, _normalizeDeviceVersion(deviceVersion)) <
              0 &&
          !reasons.contains(DeployBacklogReason.sourceBehindDevice)) {
        reasons.add(DeployBacklogReason.sourceBehindDevice);
      }
    }

    if (rec?.lastDeployAt != null &&
        modified != null &&
        modified.isAfter(rec!.lastDeployAt!.add(const Duration(minutes: 1)))) {
      reasons.add(DeployBacklogReason.sourceNewer);
    } else if (rec?.lastDeployAt == null && modified != null) {
      if (!reasons.contains(DeployBacklogReason.neverDeployed)) {
        reasons.add(DeployBacklogReason.sourceNewer);
      }
    }

    // Scanner-created records have no deployed Git baseline; compare only after
    // a successful deploy so first scans aren't mislabeled as source changes.
    if (rec?.lastDeploySuccess == true) {
      final DeployTrackRecord deployedRecord = rec!;
      final String? currentRef = await deployCurrentGitRef(project.rootPath);
      final bool changed = currentRef == null
          ? true // git 저장소 아님 → 판단 불가 → 안전하게 "변경됨"
          : deployedRecord.lastBuiltGitRef == null ||
                currentRef != deployedRecord.lastBuiltGitRef;
      if (changed && !reasons.contains(DeployBacklogReason.gitChanged)) {
        reasons.add(DeployBacklogReason.gitChanged);
      }
    }

    if (platform == DeployPlatform.android) {
      final String? export = androidExportPath;
      if (export == null || !await File(export).exists()) {
        reasons.add(DeployBacklogReason.exportMissing);
      } else if (rec != null &&
          deployVersionLabelsDiffer(local, rec.lastDeployedVersionLabel)) {
        if (!reasons.contains(DeployBacklogReason.exportMissing)) {
          reasons.add(DeployBacklogReason.exportMissing);
        }
      }
    }

    if (platform == DeployPlatform.mac &&
        deviceVersion == null &&
        (macBuiltAppPath == null || macBuiltAppPath.isEmpty)) {
      if (!reasons.contains(DeployBacklogReason.neverDeployed)) {
        reasons.add(DeployBacklogReason.neverDeployed);
      }
    }

    final bool excluded = rec?.excludedFromBacklog ?? false;
    final bool upToDate =
        !excluded && reasons.isEmpty && rec != null && rec.lastDeploySuccess;

    if (upToDate) {
      reasons.add(DeployBacklogReason.upToDate);
    }

    final bool? savedSelected = rec?.backlogSelected;
    final bool defaultSelected = !excluded && !upToDate;

    return _entryFromScan(
      projectRoot: project.rootPath,
      folderName: project.folderName,
      productName: project.productName,
      platform: platform,
      localVersion: local,
      reasons: reasons,
      deviceVersion: deviceVersion,
      lastDeployAt: rec?.lastDeployAt,
      lastDeployedVersion: rec?.lastDeployedVersionLabel,
      lastSourceModified: modified,
      bundleId:
          rec?.bundleId ??
          (platform == DeployPlatform.iphone
              ? (project.iosBundleIds.isNotEmpty
                    ? project.iosBundleIds.first
                    : null)
              : (project.macosBundleIds.isNotEmpty
                    ? project.macosBundleIds.first
                    : null)),
      excluded: excluded,
      installAsSeparateApp: rec?.installAsSeparateApp ?? false,
      siblingBundleSuffix: rec?.siblingBundleSuffix,
      selected: excluded ? false : (savedSelected ?? defaultSelected),
      upToDate: upToDate,
      macBuiltAppPath: macBuiltAppPath,
    );
  }

  Future<DeployBacklogEntry?> _scanWebsite(WebsiteProject web) async {
    final String local = web.versionLabel;
    final DateTime? modified = await deploySourceModifiedAt(web.rootPath);
    final DeployTrackRecord? rec = DeployTrackStore.instance.getRecord(
      web.rootPath,
      DeployPlatform.website,
    );

    await DeployTrackStore.instance.touchSource(
      projectRoot: web.rootPath,
      platform: DeployPlatform.website,
      localVersionLabel: local,
      sourceModifiedAt: modified,
    );

    final List<DeployBacklogReason> reasons = <DeployBacklogReason>[];

    if (rec == null || !rec.lastDeploySuccess) {
      reasons.add(DeployBacklogReason.neverDeployed);
    }

    if (rec != null &&
        deployVersionLabelsDiffer(local, rec.lastDeployedVersionLabel)) {
      reasons.add(DeployBacklogReason.versionMismatch);
    }

    if (rec?.lastDeployAt != null &&
        modified != null &&
        modified.isAfter(rec!.lastDeployAt!.add(const Duration(minutes: 1)))) {
      reasons.add(DeployBacklogReason.sourceNewer);
    } else if (rec?.lastDeployAt == null && modified != null) {
      if (!reasons.contains(DeployBacklogReason.neverDeployed)) {
        reasons.add(DeployBacklogReason.sourceNewer);
      }
    }

    if (rec != null) {
      final String? currentRef = await deployCurrentGitRef(web.rootPath);
      final bool changed =
          currentRef == null || currentRef != rec.lastBuiltGitRef;
      if (changed) reasons.add(DeployBacklogReason.gitChanged);
    }

    final String cmd = await WebsiteDeployPrefs.devCommandFor(web.rootPath);
    if (cmd.trim().isEmpty) {
      reasons.add(DeployBacklogReason.devScriptMissing);
    }

    final bool excluded = rec?.excludedFromBacklog ?? false;
    final bool upToDate =
        !excluded && reasons.isEmpty && rec != null && rec.lastDeploySuccess;

    if (upToDate) {
      reasons.add(DeployBacklogReason.upToDate);
    }

    final bool? savedSelected = rec?.backlogSelected;
    final bool defaultSelected = !excluded && !upToDate;

    return _entryFromScan(
      projectRoot: web.rootPath,
      folderName: web.folderName,
      productName: web.displayName,
      platform: DeployPlatform.website,
      localVersion: local,
      reasons: reasons,
      deviceVersion: cmd,
      lastDeployAt: rec?.lastDeployAt,
      lastDeployedVersion: rec?.lastDeployedVersionLabel,
      lastSourceModified: modified,
      excluded: excluded,
      selected: excluded ? false : (savedSelected ?? defaultSelected),
      upToDate: upToDate,
    );
  }

  static DeployBacklogEntry _entryFromScan({
    required String projectRoot,
    required String folderName,
    required String productName,
    required DeployPlatform platform,
    required String localVersion,
    required List<DeployBacklogReason> reasons,
    String? deviceVersion,
    DateTime? lastDeployAt,
    String? lastDeployedVersion,
    DateTime? lastSourceModified,
    String? bundleId,
    bool excluded = false,
    bool installAsSeparateApp = false,
    String? siblingBundleSuffix,
    bool selected = true,
    bool upToDate = false,
    String? macBuiltAppPath,
  }) {
    return DeployBacklogEntry(
      projectRoot: projectRoot,
      folderName: folderName,
      productName: productName,
      platform: platform,
      localVersion: localVersion,
      reasons: reasons,
      deviceVersion: deviceVersion,
      lastDeployAt: lastDeployAt,
      lastDeployedVersion: lastDeployedVersion,
      lastSourceModified: lastSourceModified,
      bundleId: bundleId,
      excluded: excluded,
      installAsSeparateApp: installAsSeparateApp,
      siblingBundleSuffix: siblingBundleSuffix,
      selected: selected,
      upToDate: upToDate,
      macBuiltAppPath: macBuiltAppPath,
    );
  }

  static String _normRoot(String root) {
    try {
      return Directory(root.trim()).resolveSymbolicLinksSync();
    } catch (_) {
      return root.trim();
    }
  }

  static String _normalizeDeviceVersion(String raw) {
    final String t = raw.trim();
    final int p = t.indexOf(' (');
    if (p > 0) {
      return t.substring(0, p).trim();
    }
    return t;
  }
}
