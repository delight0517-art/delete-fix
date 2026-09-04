import 'dart:io';

import 'mac_app_store.dart';
import 'mac_apps.dart';
import 'mac_disk_space_recovery.dart';
import 'project_store.dart';
import 'running_mac_apps.dart';
import 'storage_hog_prefs.dart';

/// Category of a large on-disk item Delete Fix can suggest removing.
enum StorageHogKind {
  xcodeDerivedData('Xcode DerivedData', '오래된 Xcode 빌드 캐시'),
  projectBuild('프로젝트 build/', 'Flutter/Xcode 빌드 산출물'),
  dependencyCache('의존성 캐시', '.dart_tool · Pods · node_modules · .gradle (재설치로 복구됨)'),
  deleteFixMirror('Delete Fix 미러', '경로 공백용 rsync 복사본'),
  flutterTemp('Flutter 임시', 'flutter_tools.* 임시 폴더'),
  idleMacApp('큰 Mac 앱', '오래 안 쓴 것 같은 .app (수동 확인)');

  const StorageHogKind(this.label, this.hint);
  final String label;
  final String hint;
}

/// Basenames known to be **fully regeneratable** by the owning tool
/// (`flutter pub get`, `pod install`, `npm install`, Gradle sync,
/// `xcodebuild`). Deletion is only ever performed after checking a
/// candidate directory's basename against this list — defense in depth so
/// a future bug in a scan function can't turn into an arbitrary `rm -rf`.
/// Kept in sync with `~/.claude/skills/disk-cleaner/scripts/*.sh`
/// `SAFE_NAMES`/`ALLOWED` — same guarantee, same list, two call sites (an
/// external Claude-driven cleanup pass and this in-app one).
const Set<String> kRegeneratableCacheBasenames = <String>{
  'build',
  '.dart_tool',
  'Pods',
  'node_modules',
  '.gradle',
  'xcuserdata',
  'DerivedData',
  'Carthage',
};

/// One reclaimable (or reviewable) storage item.
class StorageHogItem {
  const StorageHogItem({
    required this.kind,
    required this.label,
    required this.path,
    required this.bytes,
    required this.lastTouched,
    required this.canAutoDelete,
    this.subtitle,
    this.isRunning = false,
  });

  final StorageHogKind kind;
  final String label;
  final String path;
  final int bytes;
  final DateTime? lastTouched;
  final bool canAutoDelete;
  final String? subtitle;
  final bool isRunning;

  int? get idleDays {
    final DateTime? t = lastTouched;
    if (t == null) return null;
    return DateTime.now().difference(t).inDays;
  }

  bool isStale(int afterDays) {
    final int? days = idleDays;
    if (days == null) return false;
    return days >= afterDays;
  }
}

/// Scans Mac disk for large developer caches and idle-looking `.app` bundles.
class MacStorageHogs {
  MacStorageHogs._();

  static const int minDerivedDataBytes = 20 * 1024 * 1024;
  static const int minProjectBuildBytes = 40 * 1024 * 1024;
  static const int minDependencyCacheBytes = 10 * 1024 * 1024;
  static const int minMacAppBytes = 150 * 1024 * 1024;
  static const int minFlutterTempBytes = 5 * 1024 * 1024;

  /// Full scan (can take a few seconds on large DerivedData).
  static Future<List<StorageHogItem>> scan({
    int staleAfterDays = 10,
    void Function(String line)? log,
  }) async {
    if (!Platform.isMacOS) return const <StorageHogItem>[];
    final Set<String> runningBundles = RunningAppsService.instance.apps
        .map((a) => a.bundlePath)
        .toSet();
    final List<StorageHogItem> items = <StorageHogItem>[];

    void trace(String msg) => log?.call(msg);

    trace('▌ 용량 큰 항목 검사 중…');
    items.addAll(
      await _scanDerivedData(
        runningBundles: runningBundles,
        staleAfterDays: staleAfterDays,
      ),
    );
    items.addAll(await _scanProjectBuilds(staleAfterDays: staleAfterDays));
    items.addAll(await _scanDependencyCaches(staleAfterDays: staleAfterDays));
    items.addAll(await _scanDeleteFixMirrors(staleAfterDays: staleAfterDays));
    items.addAll(await _scanFlutterTemp());
    items.addAll(
      await _scanIdleMacApps(
        runningBundles: runningBundles,
        staleAfterDays: staleAfterDays,
      ),
    );

    items.sort((StorageHogItem a, StorageHogItem b) => b.bytes.compareTo(a.bytes));
    trace(
      '▌ 검사 완료: ${items.length}개 항목 '
      '(합계 ${MacDiskSpaceRecovery.formatBytesKo(_sumBytes(items))})',
    );
    return items;
  }

  static int _sumBytes(List<StorageHogItem> items) {
    int sum = 0;
    for (final StorageHogItem i in items) {
      sum += i.bytes;
    }
    return sum;
  }

  /// Deletes items that are safe for automation and older than [olderThanDays].
  static Future<MacDiskCleanupResult> cleanStaleDeveloperItems({
    required int olderThanDays,
    required void Function(String line) log,
    String? preserveSpaceSafeMirrorRoot,
  }) async {
    if (!Platform.isMacOS) {
      return const MacDiskCleanupResult(bytesFreed: 0);
    }
    final MacDiskSpaceSnapshot? before =
        await MacDiskSpaceRecovery.queryHomeVolume();
    int freed = 0;

    final List<StorageHogItem> hogs = await scan(
      staleAfterDays: olderThanDays,
      log: log,
    );
    for (final StorageHogItem hog in hogs) {
      if (!hog.canAutoDelete) continue;
      if (!hog.isStale(olderThanDays)) continue;
      if (hog.kind == StorageHogKind.deleteFixMirror &&
          preserveSpaceSafeMirrorRoot != null &&
          hog.path.startsWith(preserveSpaceSafeMirrorRoot)) {
        log('▌ · 유지: 현재 빌드 미러');
        continue;
      }
      final int? bytes = await _deletePath(hog.path, log: log, label: hog.label);
      freed += bytes ?? 0;
    }

    // ModuleCache + Flutter temp only — stale DerivedData is removed per folder above.
    freed += await MacDiskSpaceRecovery.runDeveloperCacheCleanup(
      log: log,
      preserveSpaceSafeMirrorRoot: preserveSpaceSafeMirrorRoot,
      clearDerivedData: false,
      clearDeleteFixMirrors: false,
      clearProjectIosBuild: false,
    ).then((MacDiskCleanupResult r) => r.bytesFreed);

    final MacDiskSpaceSnapshot? after =
        await MacDiskSpaceRecovery.queryHomeVolume();
    return MacDiskCleanupResult(
      bytesFreed: freed,
      snapshotBefore: before,
      snapshotAfter: after,
    );
  }

  /// Runs prefs-based auto-clean before heavy builds when enabled.
  static Future<void> runAutoCleanIfEnabled({
    required void Function(String line) log,
    String? preserveSpaceSafeMirrorRoot,
  }) async {
    if (!await StorageHogPrefs.getAutoCleanStaleDeveloperCaches()) return;
    final int days = await StorageHogPrefs.getAutoCleanAfterDays();
    log(
      '▌ 자동 정리: ${days}일 이상 안 쓴 개발 캐시 삭제 (설정에서 끌 수 있음)…',
    );
    await cleanStaleDeveloperItems(
      olderThanDays: days,
      log: log,
      preserveSpaceSafeMirrorRoot: preserveSpaceSafeMirrorRoot,
    );
  }

  static Future<bool> deleteOne(
    StorageHogItem item, {
    required void Function(String line) log,
  }) async {
    if (item.isRunning) {
      log('▌ ✗ 실행 중인 앱은 삭제할 수 없어요: ${item.label}');
      return false;
    }
    // Defense in depth for the two source-tree-derived categories: even if
    // a future scan-side bug ever computed a wrong path, only a basename
    // on the known-regeneratable allowlist actually gets deleted.
    if (item.kind == StorageHogKind.projectBuild ||
        item.kind == StorageHogKind.dependencyCache) {
      final String basename = item.path.split(Platform.pathSeparator).last;
      if (!kRegeneratableCacheBasenames.contains(basename)) {
        log(
          '▌ ✗ 안전 목록에 없는 이름이라 건너뜀 ($basename): ${item.label}',
        );
        return false;
      }
    }
    final int? freed =
        await _deletePath(item.path, log: log, label: item.label);
    return freed != null;
  }

  static Future<int?> _deletePath(
    String path, {
    required void Function(String line) log,
    required String label,
  }) async {
    final Directory d = Directory(path);
    final File f = File(path);
    try {
      int? bytes;
      if (await d.exists()) {
        bytes = await _duBytes(path);
        await d.delete(recursive: true);
      } else if (await f.exists()) {
        bytes = await f.length();
        await f.delete();
      } else {
        log('▌ ⚠ 이미 없음: $label');
        return 0;
      }
      log(
        '▌ ✓ 삭제: $label '
        '(${MacDiskSpaceRecovery.formatBytesKo(bytes ?? 0)})',
      );
      return bytes;
    } catch (e) {
      log('▌ ✗ 삭제 실패 ($label): $e');
      return null;
    }
  }

  static Future<int?> _duBytes(String path) async {
    try {
      final ProcessResult r = await Process.run(
        'du',
        <String>['-sk', path],
        runInShell: false,
      );
      if (r.exitCode != 0) return null;
      final int? k = int.tryParse(
        r.stdout.toString().trim().split(RegExp(r'\s+')).first,
      );
      return k == null ? null : k * 1024;
    } catch (_) {
      return null;
    }
  }

  static Future<List<StorageHogItem>> _scanDerivedData({
    required Set<String> runningBundles,
    required int staleAfterDays,
  }) async {
    final Directory root =
        Directory(MacDiskSpaceRecovery.xcodeDerivedDataRoot);
    if (!await root.exists()) return const <StorageHogItem>[];

    final List<StorageHogItem> out = <StorageHogItem>[];
    await for (final FileSystemEntity e in root.list(followLinks: false)) {
      if (e is! Directory) continue;
      final String base = e.path.split(Platform.pathSeparator).last;
      if (base == 'ModuleCache.noindex' || base == 'CompilationCache.noindex') {
        continue;
      }
      final int? bytes = await _duBytes(e.path);
      if (bytes == null || bytes < minDerivedDataBytes) continue;
      final DateTime? touched = await _dirMtime(e);
      out.add(
        StorageHogItem(
          kind: StorageHogKind.xcodeDerivedData,
          label: base,
          path: e.path,
          bytes: bytes,
          lastTouched: touched,
          canAutoDelete: true,
          subtitle: touched != null && _isStale(touched, staleAfterDays)
              ? '${_daysAgo(touched)}일 전 마지막 수정'
              : null,
        ),
      );
    }
    return out;
  }

  static Future<List<StorageHogItem>> _scanProjectBuilds({
    required int staleAfterDays,
  }) async {
    final List<StorageHogItem> out = <StorageHogItem>[];
    for (final project in ProjectStore.instance.projects) {
      for (final String rel in <String>[
        'build',
        'build/ios',
        'build/macos',
      ]) {
        final Directory d = Directory('${project.rootPath}/$rel');
        if (!await d.exists()) continue;
        final int? bytes = await _duBytes(d.path);
        if (bytes == null || bytes < minProjectBuildBytes) continue;
        final DateTime? touched = await _dirMtime(d);
        out.add(
          StorageHogItem(
            kind: StorageHogKind.projectBuild,
            label: '${project.productName} / $rel',
            path: d.path,
            bytes: bytes,
            lastTouched: touched,
            canAutoDelete: true,
            subtitle: project.rootPath,
          ),
        );
      }
    }
    return out;
  }

  /// Same idea as [_scanProjectBuilds] but for **dependency** caches —
  /// `.dart_tool`, CocoaPods `Pods`, `node_modules`, `.gradle` — which each
  /// project's own tool (`flutter pub get`, `pod install`, `npm install`,
  /// Gradle sync) fully regenerates from source. Every relative path here
  /// must have a basename in [kRegeneratableCacheBasenames].
  static Future<List<StorageHogItem>> _scanDependencyCaches({
    required int staleAfterDays,
  }) async {
    final List<StorageHogItem> out = <StorageHogItem>[];
    for (final project in ProjectStore.instance.projects) {
      for (final String rel in <String>[
        '.dart_tool',
        'ios/Pods',
        'macos/Pods',
        'node_modules',
        'android/.gradle',
      ]) {
        final Directory d = Directory('${project.rootPath}/$rel');
        if (!await d.exists()) continue;
        if (!kRegeneratableCacheBasenames.contains(
          d.path.split(Platform.pathSeparator).last,
        )) {
          continue;
        }
        final int? bytes = await _duBytes(d.path);
        if (bytes == null || bytes < minDependencyCacheBytes) continue;
        final DateTime? touched = await _dirMtime(d);
        out.add(
          StorageHogItem(
            kind: StorageHogKind.dependencyCache,
            label: '${project.productName} / $rel',
            path: d.path,
            bytes: bytes,
            lastTouched: touched,
            canAutoDelete: true,
            subtitle: project.rootPath,
          ),
        );
      }
    }
    return out;
  }

  static Future<List<StorageHogItem>> _scanDeleteFixMirrors({
    required int staleAfterDays,
  }) async {
    final Directory root =
        Directory(MacDiskSpaceRecovery.deleteFixSpaceSafeCacheRoot);
    if (!await root.exists()) return const <StorageHogItem>[];

    final List<StorageHogItem> out = <StorageHogItem>[];
    await for (final FileSystemEntity e in root.list(followLinks: false)) {
      if (e is! Directory) continue;
      final int? bytes = await _duBytes(e.path);
      if (bytes == null || bytes < minDerivedDataBytes) continue;
      final DateTime? touched = await _dirMtime(e);
      out.add(
        StorageHogItem(
          kind: StorageHogKind.deleteFixMirror,
          label: 'rsync 미러 ${e.path.split(Platform.pathSeparator).last}',
          path: e.path,
          bytes: bytes,
          lastTouched: touched,
          canAutoDelete: true,
        ),
      );
    }
    return out;
  }

  static Future<List<StorageHogItem>> _scanFlutterTemp() async {
    final String tmp = Platform.environment['TMPDIR'] ?? '/tmp';
    final Directory root = Directory(tmp);
    if (!await root.exists()) return const <StorageHogItem>[];

    final List<StorageHogItem> out = <StorageHogItem>[];
    await for (final FileSystemEntity e in root.list(followLinks: false)) {
      if (e is! Directory) continue;
      final String base = e.path.split(Platform.pathSeparator).last;
      if (!base.startsWith('flutter_tools.')) continue;
      final int? bytes = await _duBytes(e.path);
      if (bytes == null || bytes < minFlutterTempBytes) continue;
      out.add(
        StorageHogItem(
          kind: StorageHogKind.flutterTemp,
          label: base,
          path: e.path,
          bytes: bytes,
          lastTouched: await _dirMtime(e),
          canAutoDelete: true,
        ),
      );
    }
    return out;
  }

  static Future<List<StorageHogItem>> _scanIdleMacApps({
    required Set<String> runningBundles,
    required int staleAfterDays,
  }) async {
    final List<StorageHogItem> out = <StorageHogItem>[];
    for (final MacApp app in MacAppStore.instance.apps) {
      final int? bytes = app.sizeBytes;
      if (bytes == null || bytes < minMacAppBytes) continue;
      if (app.source == MacAppSource.systemBuiltIn) continue;

      final bool running = runningBundles.contains(app.bundlePath);
      final DateTime? touched = app.lastModifiedAt ?? app.installedAt;
      final bool stale =
          touched != null && _isStale(touched, staleAfterDays);

      if (!stale && !running) {
        // Still show very large apps even if recently touched.
        if (bytes < 400 * 1024 * 1024) continue;
      }

      out.add(
        StorageHogItem(
          kind: StorageHogKind.idleMacApp,
          label: app.name,
          path: app.bundlePath,
          bytes: bytes,
          lastTouched: touched,
          canAutoDelete: false,
          subtitle: app.source.label,
          isRunning: running,
        ),
      );
    }
    return out;
  }

  static Future<DateTime?> _dirMtime(FileSystemEntity e) async {
    try {
      final FileStat stat = await e.stat();
      return stat.modified;
    } catch (_) {
      return null;
    }
  }

  static bool _isStale(DateTime touched, int afterDays) {
    return DateTime.now().difference(touched).inDays >= afterDays;
  }

  static int _daysAgo(DateTime touched) {
    return DateTime.now().difference(touched).inDays;
  }
}
