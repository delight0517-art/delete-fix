import 'dart:async';
import 'dart:io';

/// Auto-fix for Xcode's `ModuleCache.noindex` corruption — one or more `.pcm`
/// precompiled module files were truncated (usually because the previous build
/// was killed mid-write by jetsam / force-quit). The cure is universally
/// known: nuke the cache directory, let Xcode rebuild it on the next build.
///
/// Safe to run unconditionally: the directory is a *cache*, no source / no
/// settings live there. The only cost is ~30s extra on the next build (Xcode
/// re-bakes the system header modules once).
class XcodeModuleCacheRepair {
  XcodeModuleCacheRepair._();

  static String get _moduleCacheDir {
    final String home = Platform.environment['HOME'] ?? '';
    return '$home/Library/Developer/Xcode/DerivedData/ModuleCache.noindex';
  }

  static String get _projectDerivedDataDir {
    final String home = Platform.environment['HOME'] ?? '';
    return '$home/Library/Developer/Xcode/DerivedData';
  }

  /// True if the cache directory exists on disk (a missing dir means nothing
  /// to repair — Xcode will create a fresh one). Cheap stat.
  static Future<bool> moduleCacheExists() async {
    return Directory(_moduleCacheDir).exists();
  }

  /// Run the repair. Returns a [ModuleCacheRepairResult] with byte-count
  /// freed and a human-readable summary line. Never throws — failure surfaces
  /// in `result.error` so the caller can decide whether to retry the build.
  ///
  /// [perProjectScrub] also drops the per-project `DerivedData/[workspace]/`
  /// Build folder, which is sometimes needed when an Xcode 16 → 26 SDK
  /// transition leaves stale module artifacts behind.
  static Future<ModuleCacheRepairResult> repair({
    void Function(String line)? log,
    bool perProjectScrub = false,
  }) async {
    final void Function(String) put = log ?? ((_) {});

    final DateTime t0 = DateTime.now();
    final Directory mc = Directory(_moduleCacheDir);
    if (!await mc.exists()) {
      put('▌ → ModuleCache.noindex 이미 없음 — 따로 지울 게 없어요.');
      return ModuleCacheRepairResult(
        cleared: false,
        freedBytes: 0,
        durationMs: 0,
        summary: 'cache_missing',
      );
    }

    final int sizeBefore = await _dirSizeBytes(mc);
    put(
      '▌ → ModuleCache 손상 자동 복구: '
      '`~/Library/Developer/Xcode/DerivedData/ModuleCache.noindex` 삭제 '
      '(현재 ${_fmtBytes(sizeBefore)})',
    );
    try {
      await mc.delete(recursive: true);
    } catch (e) {
      put('▌ ✗ ModuleCache 삭제 실패: $e — Xcode가 열려 있다면 닫고 재시도.');
      return ModuleCacheRepairResult(
        cleared: false,
        freedBytes: 0,
        durationMs: DateTime.now().difference(t0).inMilliseconds,
        summary: 'delete_failed',
        error: '$e',
      );
    }

    int freedExtra = 0;
    if (perProjectScrub) {
      // Drop only per-workspace Build/Intermediates.noindex dirs — preserves
      // SwiftPM caches and the user's DerivedData index. We *don't* nuke
      // DerivedData wholesale: that triggers a 10–20min cold rebuild.
      try {
        final Directory dd = Directory(_projectDerivedDataDir);
        if (await dd.exists()) {
          await for (final FileSystemEntity ent
              in dd.list(followLinks: false)) {
            if (ent is! Directory) continue;
            final String name = ent.path.split('/').last;
            if (name == 'ModuleCache.noindex') continue; // already done
            final Directory inter =
                Directory('${ent.path}/Build/Intermediates.noindex');
            if (await inter.exists()) {
              final int sz = await _dirSizeBytes(inter);
              try {
                await inter.delete(recursive: true);
                freedExtra += sz;
                put('▌ → 추가 정리: $name/Build/Intermediates.noindex '
                    '(${_fmtBytes(sz)})');
              } catch (_) {
                // Tolerable — skip.
              }
            }
          }
        }
      } catch (_) {
        // Best-effort; if anything errors we still consider the main repair done.
      }
    }

    final int totalFreed = sizeBefore + freedExtra;
    final int ms = DateTime.now().difference(t0).inMilliseconds;
    put(
      '▌ ✓ ModuleCache 복구 완료 — ${_fmtBytes(totalFreed)} 회수, '
      '소요 ${(ms / 1000).toStringAsFixed(1)}초. Xcode가 다음 빌드에서 새로 만듭니다.',
    );
    return ModuleCacheRepairResult(
      cleared: true,
      freedBytes: totalFreed,
      durationMs: ms,
      summary: perProjectScrub
          ? 'cleared_with_per_project_scrub'
          : 'cleared',
    );
  }

  static Future<int> _dirSizeBytes(Directory dir) async {
    int total = 0;
    try {
      await for (final FileSystemEntity ent
          in dir.list(recursive: true, followLinks: false)) {
        if (ent is File) {
          try {
            total += await ent.length();
          } catch (_) {
            // Skip un-statable files.
          }
        }
      }
    } catch (_) {
      // Directory might be midway-changing — best-effort.
    }
    return total;
  }
}

class ModuleCacheRepairResult {
  const ModuleCacheRepairResult({
    required this.cleared,
    required this.freedBytes,
    required this.durationMs,
    required this.summary,
    this.error,
  });

  final bool cleared;
  final int freedBytes;
  final int durationMs;
  final String summary;
  final String? error;

  String get oneLine =>
      cleared
          ? '✓ cleared ${_fmtBytes(freedBytes)} in ${durationMs}ms ($summary)'
          : '✗ not_cleared ($summary${error == null ? '' : ': $error'})';
}

String _fmtBytes(int b) {
  if (b < 1024) return '${b}B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
  if (b < 1024 * 1024 * 1024) {
    return '${(b / (1024 * 1024)).toStringAsFixed(0)} MB';
  }
  return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}
