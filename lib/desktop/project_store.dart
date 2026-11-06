import 'dart:io';

import 'package:flutter/foundation.dart';

import 'mac_apps.dart';
import 'models.dart';
import 'nested_flutter_discovery.dart';
import 'services.dart';
import 'silent_log.dart';
import 'source_roots.dart';
import 'ui_nag_prefs.dart';

/// Single source of truth for "what Flutter projects are on this Mac, and
/// which user-added folders should we keep walking".
///
/// Owns its own [ChangeNotifier] so the iPhone tab and the Mac tab can both
/// listen and re-render whenever a scan completes or the user adds/removes a
/// source root.
class ProjectStore extends ChangeNotifier {
  ProjectStore._();
  static final ProjectStore instance = ProjectStore._();

  List<FlutterProject> _projects = const <FlutterProject>[];
  bool _scanning = false;
  Future<void>? _activeScan;
  bool _scanCancellationRequested = false;
  DateTime? _scannedAt;

  /// The folder being walked right now (live UI string).
  String? _currentPath;

  /// Number of projects found so far during the current scan.
  int _foundDuringScan = 0;

  List<FlutterProject> get projects => _projects;
  bool get scanning => _scanning;
  DateTime? get scannedAt => _scannedAt;
  String? get currentPath => _currentPath;
  int get foundDuringScan => _foundDuringScan;

  void cancelActiveScan() {
    if (_scanning) _scanCancellationRequested = true;
  }

  Future<void> rescan() async {
    final Future<void>? active = _activeScan;
    if (active != null) {
      await active;
      return;
    }
    final Future<void> scan = _performRescan();
    _activeScan = scan;
    try {
      await scan;
    } finally {
      if (identical(_activeScan, scan)) _activeScan = null;
    }
  }

  Future<void> _performRescan() async {
    _scanCancellationRequested = false;
    _scanning = true;
    _currentPath = null;
    _foundDuringScan = 0;
    notifyListeners();

    DateTime lastTick = DateTime.now();

    try {
      await SourceRoots.instance.load();
      final List<Directory> roots = <Directory>[
        ...ProjectScanner.defaultSearchRoots(),
        ...SourceRoots.instance.roots
            .map((String p) => Directory(p))
            .where((Directory d) => d.existsSync()),
      ];
      // Dedup by *resolved* path, not the raw string. `~/Desktop/appDev` is a
      // symlink to `~/appDev` on this Mac (and both are default search-root
      // candidates in `ProjectScanner.defaultSearchRoots`), so walking both
      // without resolving symlinks first double-walks the same physical
      // tree — every project under it (e.g. RiseSync) showed up twice with
      // different rootPath strings, and the downstream dedup-by-rootPath in
      // this method never caught it because the strings genuinely differ.
      // Resolving here collapses both candidates back to one canonical
      // directory before we ever walk it.
      final Map<String, Directory> uniq = <String, Directory>{};
      for (final Directory d in roots) {
        String canonical = d.path;
        try {
          canonical = d.resolveSymbolicLinksSync();
        } catch (_) {
          // Broken symlink or permission issue — fall back to raw path.
        }
        uniq[canonical] = Directory(canonical);
      }
      final int maxDepth = await UiNagPrefs.projectScanMaxDepth();
      final bool lightweight = await UiNagPrefs.getLightweightProjectScan();
      List<FlutterProject> result = await ProjectScanner(maxDepth: maxDepth)
          .scan(
            roots: uniq.values.toList(),
            shouldCancel: () => _scanCancellationRequested,
            onProgress: (String path, int found) {
              _currentPath = path;
              _foundDuringScan = found;
              // Throttle UI updates to every ~80ms so we don't spam setState
              // while walking thousands of folders.
              final now = DateTime.now();
              if (now.difference(lastTick).inMilliseconds > 80) {
                lastTick = now;
                notifyListeners();
              }
            },
          );
      if (_scanCancellationRequested) return;

      if (!lightweight) {
        final List<String> nestedProbeRoots = <String>[
          ...SourceRoots.instance.roots,
          ...result
              .where((FlutterProject p) => p.kind == ProjectKind.unknown)
              .map((FlutterProject p) => p.rootPath),
        ];
        final List<FlutterProject> nestedExtra =
            await NestedFlutterDiscovery.mergeMissing(
              knownProjects: result,
              probeRoots: nestedProbeRoots,
              shouldCancel: () => _scanCancellationRequested,
            );
        if (_scanCancellationRequested) return;
        if (nestedExtra.isNotEmpty) {
          result = <FlutterProject>[...result, ...nestedExtra];
        }
      }

      // Safety net: for each user-added source root, also surface every
      // direct subfolder that the scanner didn't already classify. This
      // covers "every folder under ~/Desktop/appDev/ is an app project"
      // cases where the marker file is unconventional (e.g. a Sources/
      // tree without Package.swift, or a half-set-up Flutter project).
      // The fallback is intentionally limited to user-added roots so the
      // default Desktop walk doesn't get flooded with random folders.
      final Set<String> known = result.map((p) => p.rootPath).toSet();
      final List<FlutterProject> fallbacks = <FlutterProject>[];
      for (final String rootPath in SourceRoots.instance.roots) {
        if (_scanCancellationRequested) return;
        final Directory r = Directory(rootPath);
        if (!await r.exists()) continue;
        try {
          await for (final FileSystemEntity entity in r.list(
            followLinks: false,
          )) {
            if (_scanCancellationRequested) break;
            if (entity is! Directory) continue;
            final String base = entity.path.split('/').last;
            if (base.startsWith('.')) continue;
            if (base.toLowerCase().endsWith('.app')) continue;
            // Same backup/archive/cache folder-name filter the deep scan
            // uses (`ProjectScanner.isSkippableFolderPath`) — this safety
            // net used to skip only dotfiles/.app bundles, so a folder like
            // `_backup_harugirok_lib_2026...` slipped through here even
            // though the deep scan already excludes that pattern
            // everywhere else. See services.dart doc comment for the
            // 2026-09-13 incident this fixes.
            if (ProjectScanner.isSkippableFolderPath(entity.path)) continue;
            // Already classified by the deep scan?
            if (known.any(
              (String k) => k == entity.path || k.startsWith('${entity.path}/'),
            )) {
              continue;
            }
            if (await NestedFlutterDiscovery.hasDirectChildPubspec(
              entity.path,
              shouldCancel: () => _scanCancellationRequested,
            )) {
              continue;
            }
            if (_scanCancellationRequested) return;
            final FileStat stat = await entity.stat();
            if (_scanCancellationRequested) return;
            fallbacks.add(
              FlutterProject(
                packageName: base,
                productName: base,
                rootPath: entity.path,
                iosBundleIds: const <String>[],
                macosBundleIds: const <String>[],
                recentMacAppPath: null,
                lastModified: stat.modified,
                kind: ProjectKind.unknown,
              ),
            );
          }
        } catch (_) {
          /* unreadable root */
        }
      }
      if (_scanCancellationRequested) return;

      // Dedup by rootPath — `result` (deep scan + nested discovery) and
      // `fallbacks` (safety net for user-added roots) are each internally
      // deduped, but nothing previously guaranteed uniqueness *across* the
      // two lists. Prefer the richer (non-`unknown`-kind) entry when the
      // same folder shows up from both.
      final Map<String, FlutterProject> byRoot = <String, FlutterProject>{};
      for (final FlutterProject p in <FlutterProject>[
        ...result,
        ...fallbacks,
      ]) {
        final FlutterProject? existing = byRoot[p.rootPath];
        if (existing == null || existing.kind == ProjectKind.unknown) {
          byRoot[p.rootPath] = p;
        }
      }
      _projects = byRoot.values.toList();
      _scannedAt = DateTime.now();
    } catch (e, st) {
      await SilentLog.error('project_store_rescan', e, stackTrace: st);
    } finally {
      _scanning = false;
      _currentPath = null;
      _foundDuringScan = 0;
      notifyListeners();
    }
  }
}

/// What we know about a Mac app's source on disk.
class MacAppSourceMatch {
  const MacAppSourceMatch({
    required this.project,
    required this.reason,
    required this.confidence,
  });

  /// The project we believe built this Mac app.
  final FlutterProject project;

  /// One short phrase the UI can show as a chip ("앱 ID 일치", "최근 빌드 일치"…).
  final String reason;

  /// 0–100; higher means more certain. Used when we have multiple candidates
  /// so we can sort them and pick the strongest match.
  final int confidence;
}

/// Tries to find which Flutter project on disk produced a given installed
/// Mac app. Walks every known project and ranks matches.
List<MacAppSourceMatch> matchMacAppToProjects(
  MacApp app,
  List<FlutterProject> projects,
) {
  final List<MacAppSourceMatch> hits = <MacAppSourceMatch>[];
  for (final FlutterProject p in projects) {
    int score = 0;
    final List<String> reasons = <String>[];

    final String appPath = app.bundlePath;
    final String root = p.rootPath;
    if (appPath.startsWith(root) &&
        (appPath.length == root.length || appPath[root.length] == '/')) {
      score += 55;
      reasons.add('앱 경로가 프로젝트 폴더 안(빌드 산출물)');
    }

    if (app.bundleId != null && p.matchesMacBundleId(app.bundleId!)) {
      score += 60;
      reasons.add('앱 ID 일치');
    }
    if (p.recentMacAppPath != null &&
        _baseName(p.recentMacAppPath!) == _baseName(app.bundlePath)) {
      score += 35;
      reasons.add('최근 빌드 파일 이름 일치');
    }
    // Treat both `packageName` (Flutter pubspec name) and `productName`
    // (SwiftPM / Xcode product) as candidate identifiers so a native macOS
    // app like "FlowGuardian.app" matches a SwiftPM project whose
    // `name: "FlowGuardian"`. We compare against the app's display name
    // *and* its executable name so the standard
    // "Display Name has spaces → exec underscored" pattern still matches.
    final appLower = app.name.toLowerCase();
    final appUnderscored = appLower.replaceAll(' ', '_');
    final execLower = (app.executableName ?? '').toLowerCase();
    final List<String> candidateIds = <String>{
      p.packageName.toLowerCase(),
      p.productName.toLowerCase(),
    }.toList();
    bool nameHit = false;
    for (final String c in candidateIds) {
      if (c.isEmpty) continue;
      if (c == appLower ||
          c == appUnderscored ||
          (execLower.isNotEmpty && c == execLower)) {
        score += 20;
        reasons.add('이름 = ${p.kind.label} 프로젝트명');
        nameHit = true;
        break;
      }
    }
    if (!nameHit) {
      for (final String c in candidateIds) {
        if (c.isEmpty) continue;
        if (appLower.contains(c) || c.contains(appLower)) {
          score += 10;
          reasons.add('이름 유사');
          break;
        }
      }
    }

    if (score > 0) {
      hits.add(
        MacAppSourceMatch(
          project: p,
          reason: reasons.join(' · '),
          confidence: score,
        ),
      );
    }
  }
  hits.sort(
    (MacAppSourceMatch a, MacAppSourceMatch b) =>
        b.confidence.compareTo(a.confidence),
  );
  return hits;
}

String _baseName(String path) => path.split('/').last;

/// Renames [project]'s folder on disk to [newFolderName], updates any
/// registered source roots whose path starts with the old folder, and rescans.
///
/// Returns a non-null error message on failure, or null on success.
Future<String?> renameProjectFolder(
  FlutterProject project,
  String newFolderName,
) async {
  final String trimmed = newFolderName.trim();
  if (trimmed.isEmpty) return '이름이 비어 있어요.';
  if (trimmed.contains('/') || trimmed.contains('\\')) {
    return '이름에 슬래시를 쓸 수 없어요.';
  }
  final String oldPath = project.rootPath;
  final int lastSlash = oldPath.lastIndexOf('/');
  if (lastSlash < 0) return '경로를 파싱할 수 없어요: $oldPath';
  final String parentDir = oldPath.substring(0, lastSlash);
  final String newPath = '$parentDir/$trimmed';
  if (newPath == oldPath) return null; // nothing to do

  if (await Directory(newPath).exists()) {
    return '같은 이름의 폴더가 이미 있어요:\n$newPath';
  }

  try {
    await Directory(oldPath).rename(newPath);
  } on PathAccessException catch (e) {
    return '폴더 이름 변경 실패 (권한 오류): ${e.message}';
  } catch (e) {
    return '폴더 이름 변경 실패: $e';
  }

  // Update any source roots that match or sit inside the renamed folder.
  await SourceRoots.instance.load();
  final List<String> roots = List<String>.from(SourceRoots.instance.roots);
  for (final String root in roots) {
    if (root == oldPath || root.startsWith('$oldPath/')) {
      final String updated = newPath + root.substring(oldPath.length);
      await SourceRoots.instance.remove(root);
      await SourceRoots.instance.add(updated);
    }
  }

  await ProjectStore.instance.rescan();
  return null; // success
}
