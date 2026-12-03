import 'dart:convert';
import 'dart:io';

import 'failure_patterns.dart';
import 'iphone_storage_probe.dart';
import 'mac_storage_hogs.dart';

/// macOS disk space checks and safe developer-cache cleanup for Xcode / Flutter
/// iOS builds (`No space left on device`, ENOSPC).
class MacDiskSpaceRecovery {
  MacDiskSpaceRecovery._();

  /// Rough minimum free space before starting a heavy iOS/Xcode build.
  static const int recommendedBytesForIosBuild = 8 * 1024 * 1024 * 1024;

  /// Automatic iPhone update budget: reserve 8 GiB for the build and keep
  /// 10 GiB free afterward. Larger jobs must provide their own estimate.
  static const double autoIosUpdateEstimateGb = 8;
  static const double minimumPostOperationReserveGb = 10;

  static bool hasDiskBudget({
    required double? freeGb,
    required double estimatedOperationGb,
    double reserveGb = minimumPostOperationReserveGb,
  }) => freeGb != null && freeGb >= estimatedOperationGb + reserveGb;

  /// Below this, Delete Fix tries automatic cache cleanup before / after failure.
  static const int minimumBytesForIosBuild = 3 * 1024 * 1024 * 1024;

  static String? get _home => Platform.environment['HOME'];

  static String get xcodeDerivedDataRoot {
    final String? home = _home;
    if (home == null || home.isEmpty) {
      return '/tmp/XcodeDerivedData';
    }
    return '$home/Library/Developer/Xcode/DerivedData';
  }

  static String get xcodeModuleCacheRoot {
    final String? home = _home;
    if (home == null || home.isEmpty) {
      return '/tmp/XcodeModuleCache';
    }
    return '$home/Library/Developer/Xcode/DerivedData/ModuleCache.noindex';
  }

  static String get flutterPubCacheRoot {
    final String? home = _home;
    if (home == null || home.isEmpty) return '/tmp/.pub-cache';
    return '$home/.pub-cache';
  }

  static String get deleteFixSpaceSafeCacheRoot {
    final String? home = _home;
    if (home == null || home.isEmpty) {
      return '/tmp/DeleteFix/flutter_space_safe_paths';
    }
    return '$home/Library/Caches/DeleteFix/flutter_space_safe_paths';
  }

  /// Queries free space on the volume containing [path] (usually `$HOME`).
  static Future<MacDiskSpaceSnapshot?> queryVolumeForPath(String path) async {
    if (!Platform.isMacOS) return null;
    try {
      final ProcessResult r = await Process.run('df', <String>[
        '-k',
        path,
      ], runInShell: false);
      if (r.exitCode != 0) return null;
      final List<String> lines = r.stdout
          .toString()
          .split('\n')
          .where((String l) => l.trim().isNotEmpty)
          .toList();
      if (lines.length < 2) return null;
      final List<String> parts = lines.last.split(RegExp(r'\s+'));
      if (parts.length < 6) return null;
      final int totalK = int.tryParse(parts[1]) ?? 0;
      final int usedK = int.tryParse(parts[2]) ?? 0;
      final int availK = int.tryParse(parts[3]) ?? 0;
      final String mount = parts.last;
      return MacDiskSpaceSnapshot(
        mountPoint: mount,
        totalBytes: totalK * 1024,
        usedBytes: usedK * 1024,
        availableBytes: availK * 1024,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<MacDiskSpaceSnapshot?> queryHomeVolume() async {
    final String? home = _home;
    if (home == null || home.isEmpty) {
      return queryVolumeForPath('/');
    }
    return queryVolumeForPath(home);
  }

  /// Whether Delete Fix should run cache cleanup + retry after an iOS build or
  /// `pod install` failure.
  static Future<bool> shouldAttemptIosDiskRecovery(String logText) async {
    if (failureLogLooksLikeDiskFull(logText)) return true;
    if (!failureLogLooksLikeSwiftModuleDependencyCascade(logText)) {
      return false;
    }
    final MacDiskSpaceSnapshot? snap = await queryHomeVolume();
    if (snap == null) return true;
    return snap.availableBytes < recommendedBytesForIosBuild;
  }

  static String formatBytesKo(int bytes) {
    if (bytes < 0) return '?';
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  /// Logs current free space; runs [runDeveloperCacheCleanup] when below
  /// [minimumBytesForIosBuild]. Returns false only when still critically low.
  static Future<bool> ensureSpaceForIosBuild({
    required void Function(String line) log,
    String? projectBuildRoot,
  }) async {
    if (!Platform.isMacOS) return true;

    await MacStorageHogs.runAutoCleanIfEnabled(
      log: log,
      preserveSpaceSafeMirrorRoot: projectBuildRoot,
    );

    MacDiskSpaceSnapshot? snap = await queryHomeVolume();
    if (snap == null) {
      log('▌ ⚠ 디스크 여유를 확인하지 못했습니다 — 빌드를 계속합니다.');
      return true;
    }
    log(
      '▌ 디스크 여유 (${snap.mountPoint}): **${formatBytesKo(snap.availableBytes)}** '
      '(iOS/Xcode 권장 ${formatBytesKo(recommendedBytesForIosBuild)} 이상)',
    );
    if (snap.availableBytes >= recommendedBytesForIosBuild) {
      return true;
    }
    if (snap.availableBytes >= minimumBytesForIosBuild) {
      log('▌ ⚠ 여유 공간이 적습니다. 빌드 중 DerivedData·ModuleCache 가 커질 수 있어요.');
      return true;
    }

    log(
      '▌ ⚠ 디스크가 거의 찼습니다 (${formatBytesKo(snap.availableBytes)}). '
      '빌드 전에 개발 캐시를 자동 정리합니다…',
    );
    final MacDiskCleanupResult cleaned = await runDeveloperCacheCleanup(
      log: log,
      projectBuildRoot: projectBuildRoot,
    );
    snap = cleaned.snapshotAfter ?? await queryHomeVolume();
    if (snap != null && snap.availableBytes >= minimumBytesForIosBuild) {
      log(
        '▌ ✓ 정리 후 여유: **${formatBytesKo(snap.availableBytes)}** '
        '(약 ${formatBytesKo(cleaned.bytesFreed)} 확보)',
      );
      return true;
    }
    log(
      '▌ ✗ 정리 후에도 공간이 부족합니다. '
      '「디스크 공간 확보」를 다시 누르거나, Mac 저장 공간을 직접 비운 뒤 재설치하세요.',
    );
    return false;
  }

  /// Deletes safe-to-regenerate developer caches (DerivedData, ModuleCache,
  /// Flutter temp, Delete Fix rsync mirrors).
  static Future<MacDiskCleanupResult> runDeveloperCacheCleanup({
    required void Function(String line) log,
    String? projectBuildRoot,
    String? preserveSpaceSafeMirrorRoot,
    bool clearFlutterTemp = true,
    bool clearModuleCache = true,
    bool clearDerivedData = true,
    bool clearDeleteFixMirrors = true,
    bool clearProjectIosBuild = true,
  }) async {
    if (!Platform.isMacOS) {
      return const MacDiskCleanupResult(bytesFreed: 0);
    }

    final MacDiskSpaceSnapshot? before = await queryHomeVolume();
    if (before != null) {
      log(
        '▌ 정리 전 여유: ${formatBytesKo(before.availableBytes)} '
        '(${before.mountPoint})',
      );
    }

    int freed = 0;

    if (clearFlutterTemp) {
      freed += await _clearFlutterToolTempDirs(log);
    }
    if (clearModuleCache) {
      freed += await _clearDirectoryContents(
        xcodeModuleCacheRoot,
        log: log,
        label: 'Xcode ModuleCache',
      );
    }
    if (clearDerivedData) {
      freed += await _clearDirectoryContents(
        xcodeDerivedDataRoot,
        log: log,
        label: 'Xcode DerivedData',
        skipBasenames: const <String>{'ModuleCache.noindex'},
      );
    }
    if (clearDeleteFixMirrors) {
      freed += await _clearDeleteFixSpaceSafeMirrors(
        log,
        preserveRoot: preserveSpaceSafeMirrorRoot,
      );
    }
    if (clearProjectIosBuild &&
        projectBuildRoot != null &&
        projectBuildRoot.trim().isNotEmpty) {
      freed += await _clearProjectIosBuildOutput(projectBuildRoot.trim(), log);
    }

    final MacDiskSpaceSnapshot? after = await queryHomeVolume();
    if (after != null) {
      log('▌ 정리 후 여유: **${formatBytesKo(after.availableBytes)}**');
    }
    if (freed > 0) {
      log('▌ ✓ 개발 캐시 정리 합계(추정): ${formatBytesKo(freed)}');
    } else {
      log('▌ (지울 캐시가 없었거나 이미 비어 있음)');
    }

    return MacDiskCleanupResult(
      bytesFreed: freed,
      snapshotBefore: before,
      snapshotAfter: after,
    );
  }

  static Future<int> _clearFlutterToolTempDirs(
    void Function(String line) log,
  ) async {
    final String tmp = Platform.environment['TMPDIR'] ?? '/tmp';
    final Directory root = Directory(tmp);
    if (!await root.exists()) return 0;

    int freed = 0;
    try {
      await for (final FileSystemEntity e in root.list(followLinks: false)) {
        if (e is! Directory) continue;
        final String base = e.path.split(Platform.pathSeparator).last;
        if (!base.startsWith('flutter_tools.')) continue;
        final int? bytes = await _directorySizeBytes(e.path);
        try {
          await e.delete(recursive: true);
          freed += bytes ?? 0;
          log('▌ ✓ 제거: $base (Flutter 빌드 임시)');
        } catch (err) {
          log('▌ ⚠ $base 제거 실패: $err');
        }
      }
    } catch (e) {
      log('▌ ⚠ Flutter 임시 폴더 목록 실패: $e');
    }
    return freed;
  }

  static Future<int> _clearDeleteFixSpaceSafeMirrors(
    void Function(String line) log, {
    String? preserveRoot,
  }) async {
    final Directory root = Directory(deleteFixSpaceSafeCacheRoot);
    if (!await root.exists()) return 0;

    String? preserveResolved;
    if (preserveRoot != null && preserveRoot.trim().isNotEmpty) {
      try {
        preserveResolved = await Directory(
          preserveRoot.trim(),
        ).resolveSymbolicLinks();
      } catch (_) {
        preserveResolved = preserveRoot.trim();
      }
    }

    int freed = 0;
    try {
      await for (final FileSystemEntity e in root.list(followLinks: false)) {
        if (e is! Directory) continue;
        if (preserveResolved != null) {
          try {
            final String resolved = await e.resolveSymbolicLinks();
            if (resolved == preserveResolved ||
                e.path == preserveRoot?.trim()) {
              log('▌ · 유지: rsync 미러 (현재 빌드)');
              continue;
            }
          } catch (_) {}
        }
        final int? bytes = await _directorySizeBytes(e.path);
        try {
          await e.delete(recursive: true);
          freed += bytes ?? 0;
          final String name = e.path.split(Platform.pathSeparator).last;
          log('▌ ✓ 제거: Delete Fix 미러/$name');
        } catch (err) {
          log('▌ ⚠ 미러 제거 실패: $err');
        }
      }
    } catch (e) {
      log('▌ ⚠ Delete Fix 캐시 목록 실패: $e');
    }
    if (preserveResolved != null && freed == 0) {
      log(
        '▌ · 경로 미러는 유지했습니다. 공간이 부족하면 Finder → '
        '이 Mac 저장 공간을 확인하세요.',
      );
    }
    return freed;
  }

  static Future<int> _clearProjectIosBuildOutput(
    String projectRoot,
    void Function(String line) log,
  ) async {
    final Directory iosBuild = Directory('$projectRoot/build/ios');
    if (!await iosBuild.exists()) return 0;
    final bool hasOpenFiles = await _hasOpenFiles(iosBuild.path);
    final bool queuedForInstall = await _containsQueuedInstallCandidate(
      iosBuild.path,
    );
    if (!canRemoveProjectBuildOutput(
      hasOpenFiles: hasOpenFiles,
      queuedForInstall: queuedForInstall,
    )) {
      log('▌ · 유지: 프로젝트 build/ios (열린 파일 또는 설치 큐에서 사용 중)');
      return 0;
    }
    final int? bytes = await _directorySizeBytes(iosBuild.path);
    try {
      await iosBuild.delete(recursive: true);
      log('▌ ✓ 제거: 프로젝트 build/ios');
      return bytes ?? 0;
    } catch (e) {
      log('▌ ⚠ build/ios 제거 실패: $e');
      return 0;
    }
  }

  static bool canRemoveProjectBuildOutput({
    required bool hasOpenFiles,
    required bool queuedForInstall,
  }) => !hasOpenFiles && !queuedForInstall;

  static Future<bool> _hasOpenFiles(String path) async {
    try {
      final ProcessResult result = await Process.run('lsof', <String>[
        '-t',
        '+D',
        path,
      ]).timeout(const Duration(seconds: 10));
      return result.exitCode != 1 ||
          result.stdout.toString().trim().isNotEmpty ||
          result.stderr.toString().trim().isNotEmpty;
    } catch (_) {
      return true;
    }
  }

  static Future<bool> _containsQueuedInstallCandidate(String path) async {
    final String? home = _home;
    if (home == null || home.isEmpty) return true;
    final File queueFile = File('$home/.deletefix/install-queue.json');
    if (!await queueFile.exists()) return false;
    try {
      final Object? decoded = jsonDecode(await queueFile.readAsString());
      if (decoded is! Map) return true;
      final String root = await Directory(path).resolveSymbolicLinks();
      for (final Object? value in decoded.values) {
        if (value is! Map) continue;
        if (value['state'] == 'installed') continue;
        final Object? rawApp = value['app'];
        if (rawApp is! String || rawApp.isEmpty) continue;
        final FileSystemEntityType type = await FileSystemEntity.type(
          rawApp,
          followLinks: false,
        );
        if (type == FileSystemEntityType.notFound) continue;
        final String candidate = await Directory(rawApp).resolveSymbolicLinks();
        if (candidate == root ||
            candidate.startsWith('$root${Platform.pathSeparator}')) {
          return true;
        }
      }
      return false;
    } catch (_) {
      return true;
    }
  }

  static Future<int> _clearDirectoryContents(
    String dirPath, {
    required void Function(String line) log,
    required String label,
    Set<String> skipBasenames = const <String>{},
  }) async {
    final Directory root = Directory(dirPath);
    if (!await root.exists()) return 0;

    int freed = 0;
    try {
      await for (final FileSystemEntity e in root.list(followLinks: false)) {
        final String base = e.path.split(Platform.pathSeparator).last;
        if (skipBasenames.contains(base)) continue;
        final int? bytes = await _directorySizeBytes(e.path);
        try {
          await e.delete(recursive: true);
          freed += bytes ?? 0;
          log('▌ ✓ 제거: $label/$base');
        } catch (err) {
          log('▌ ⚠ $label/$base 제거 실패: $err');
        }
      }
    } catch (e) {
      log('▌ ⚠ $label 정리 실패: $e');
    }
    return freed;
  }

  /// Largest safe-to-delete folders on this Mac (for UI + job logs).
  static Future<List<MacStorageInventoryItem>> scanDeveloperCacheSizes() async {
    if (!Platform.isMacOS) return const <MacStorageInventoryItem>[];
    final List<MacStorageInventoryItem> items = <MacStorageInventoryItem>[];
    Future<void> add(String label, String path) async {
      final int? bytes = await _directorySizeBytes(path);
      if (bytes == null || bytes <= 0) return;
      items.add(
        MacStorageInventoryItem(label: label, path: path, bytes: bytes),
      );
    }

    await add('Xcode DerivedData', xcodeDerivedDataRoot);
    await add('Xcode ModuleCache', xcodeModuleCacheRoot);
    await add('Delete Fix rsync 미러', deleteFixSpaceSafeCacheRoot);
    await add('Flutter pub-cache', flutterPubCacheRoot);
    final String tmp = Platform.environment['TMPDIR'] ?? '/tmp';
    int flutterTmp = 0;
    try {
      final Directory root = Directory(tmp);
      if (await root.exists()) {
        await for (final FileSystemEntity e in root.list(followLinks: false)) {
          if (e is! Directory) continue;
          if (!e.path
              .split(Platform.pathSeparator)
              .last
              .startsWith('flutter_tools.')) {
            continue;
          }
          flutterTmp += await _directorySizeBytes(e.path) ?? 0;
        }
      }
    } catch (_) {}
    if (flutterTmp > 0) {
      items.add(
        MacStorageInventoryItem(
          label: 'Flutter 빌드 임시',
          path: tmp,
          bytes: flutterTmp,
        ),
      );
    }
    items.sort(
      (MacStorageInventoryItem a, MacStorageInventoryItem b) =>
          b.bytes.compareTo(a.bytes),
    );
    return items;
  }

  /// Mac volume + developer cache breakdown (+ optional iPhone section).
  static Future<void> appendStorageContextReport(
    void Function(String line) log, {
    String? deviceId,
  }) async {
    if (!Platform.isMacOS) return;
    log('');
    log('▌ ─── 저장 공간 요약 (이 오류와 관련) ───');
    final MacDiskSpaceSnapshot? mac = await queryHomeVolume();
    if (mac != null) {
      final int usedPct = mac.totalBytes > 0
          ? ((mac.usedBytes / mac.totalBytes) * 100).round()
          : 0;
      log(
        '▌ **Mac** (${mac.mountPoint}): 여유 **${formatBytesKo(mac.availableBytes)}** '
        '/ 전체 ${formatBytesKo(mac.totalBytes)} (약 $usedPct% 사용)',
      );
      if (mac.availableBytes < minimumBytesForIosBuild) {
        log(
          '▌ ⚠ Mac 디스크가 부족합니다 — `pod install`·Xcode·pbxproj 백업이 '
          '**같은 원인**으로 실패할 수 있어요.',
        );
      }
    }
    final List<MacStorageInventoryItem> inv = await scanDeveloperCacheSizes();
    if (inv.isNotEmpty) {
      log('▌ Mac에서 지울 수 있는 **개발 캐시**(Delete Fix 「디스크 공간 확보」):');
      for (final MacStorageInventoryItem item in inv.take(6)) {
        log('▌   · ${item.label}: ${formatBytesKo(item.bytes)}');
      }
    }
    if (deviceId != null && deviceId.trim().isNotEmpty) {
      await IphoneStorageProbe.appendReportToLog(
        log,
        deviceId: deviceId.trim(),
      );
    } else {
      log(
        '▌ iPhone: 재설치 로그에 `--device` UUID가 없어 폰 용량은 건너뜁니다. '
        '진단 시트(폰 탭)에서 확인하세요.',
      );
    }
    log('▌ ─────────────────────────────────────────');
  }

  static Future<int?> _directorySizeBytes(String path) async {
    try {
      final ProcessResult r = await Process.run('du', <String>[
        '-sk',
        path,
      ], runInShell: false);
      if (r.exitCode != 0) return null;
      final String first = r.stdout
          .toString()
          .trim()
          .split(RegExp(r'\s+'))
          .first;
      final int? k = int.tryParse(first);
      if (k == null) return null;
      return k * 1024;
    } catch (_) {
      return null;
    }
  }
}

class MacDiskSpaceSnapshot {
  const MacDiskSpaceSnapshot({
    required this.mountPoint,
    required this.totalBytes,
    required this.usedBytes,
    required this.availableBytes,
  });

  final String mountPoint;
  final int totalBytes;
  final int usedBytes;
  final int availableBytes;
}

class MacDiskCleanupResult {
  const MacDiskCleanupResult({
    required this.bytesFreed,
    this.snapshotBefore,
    this.snapshotAfter,
  });

  final int bytesFreed;
  final MacDiskSpaceSnapshot? snapshotBefore;
  final MacDiskSpaceSnapshot? snapshotAfter;

  int get availableBytesAfter =>
      snapshotAfter?.availableBytes ?? snapshotBefore?.availableBytes ?? 0;
}

class MacStorageInventoryItem {
  const MacStorageInventoryItem({
    required this.label,
    required this.path,
    required this.bytes,
  });

  final String label;
  final String path;
  final int bytes;
}
