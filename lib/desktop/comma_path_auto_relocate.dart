import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import 'project_store.dart';
import 'silent_log.dart';
import 'source_roots.dart';

/// One-tap "remove commas from the project path" rescue. Renames the highest
/// ancestor segment of [projectRoot] that contains commas, leaves a symlink
/// at the old name (so shell `cd` and Finder bookmarks keep working), and
/// migrates every stored Delete Fix reference to the new path.
///
/// Triggered from the crash recovery sheet when the post-mortem root cause is
/// `comma_path_high_swap` or `comma_path_build_kill` — those crashes have one
/// deterministic fix and this is it.
class CommaPathAutoRelocate {
  CommaPathAutoRelocate._();

  static CommaRelocatePlan? planFor(String projectRoot) {
    final String norm = projectRoot.trim();
    if (norm.isEmpty || !norm.startsWith('/')) return null;
    final List<String> segs = norm.split('/');
    int idx = -1;
    for (int i = 0; i < segs.length; i++) {
      if (segs[i].contains(',')) {
        idx = i;
        break;
      }
    }
    if (idx < 0) return null;
    final String oldName = segs[idx];
    final String newName = _sanitize(oldName);
    if (newName == oldName) return null;
    final List<String> oldPrefixSegs = segs.sublist(0, idx + 1);
    final List<String> newPrefixSegs = List<String>.of(oldPrefixSegs)
      ..[idx] = newName;
    return CommaRelocatePlan(
      oldAncestor: oldPrefixSegs.join('/'),
      newAncestor: newPrefixSegs.join('/'),
      projectRoot: norm,
    );
  }

  static String _sanitize(String name) {
    String s = name.replaceAll(RegExp(r'\s*,\s*'), '-');
    s = s.replaceAll(RegExp(r'-{2,}'), '-');
    s = s.replaceAll(RegExp(r'^-+|-+$'), '');
    return s.isEmpty ? 'folder' : s;
  }

  /// Returns null if the plan is executable, otherwise a Korean error string.
  static Future<String?> preflight(CommaRelocatePlan plan) async {
    if (!await Directory(plan.oldAncestor).exists()) {
      return '원본 폴더가 더 이상 없어요:\n${plan.oldAncestor}';
    }
    final FileSystemEntityType t =
        await FileSystemEntity.type(plan.oldAncestor, followLinks: false);
    if (t == FileSystemEntityType.link) {
      return '원본 폴더가 이미 단축키(심볼릭 링크)예요 — 이미 이동된 상태일 수 있어요.';
    }
    if (await Directory(plan.newAncestor).exists() ||
        await File(plan.newAncestor).exists() ||
        await Link(plan.newAncestor).exists()) {
      return '같은 이름의 폴더가 이미 있어요:\n${plan.newAncestor}';
    }
    return null;
  }

  static Future<CommaRelocateResult> execute(CommaRelocatePlan plan) async {
    final String? gate = await preflight(plan);
    if (gate != null) {
      return CommaRelocateResult(success: false, errorKo: gate, migrated: 0);
    }

    // 1. Rename the folder.
    try {
      await Directory(plan.oldAncestor).rename(plan.newAncestor);
    } catch (e) {
      await SilentLog.error('comma_path_auto_relocate', 'rename_failed: $e');
      return CommaRelocateResult(
        success: false,
        errorKo: '폴더 이름 변경 실패: $e',
        migrated: 0,
      );
    }

    // 2. Symlink old → new so existing bookmarks/aliases still work.
    bool symlinkOk = false;
    try {
      await Link(plan.oldAncestor).create(plan.newAncestor);
      symlinkOk = true;
    } catch (e) {
      await SilentLog.error('comma_path_auto_relocate', 'symlink_failed: $e');
      // Roll back the rename so the user isn't left with a missing folder.
      try {
        await Directory(plan.newAncestor).rename(plan.oldAncestor);
      } catch (_) {}
      return CommaRelocateResult(
        success: false,
        errorKo: '단축키(심볼릭 링크) 생성 실패: $e',
        migrated: 0,
      );
    }

    // 3. Migrate stored references. Each step is best-effort: a failed migration
    // does not undo the rename, since the symlink keeps the old path working.
    int migrated = 0;
    migrated += await _migrateCrashImmunityJson(plan);
    migrated += await _migrateSharedPrefsStrings(plan);
    migrated += await _migrateMacAppsJson(plan);
    await _migrateSourceRoots(plan);

    // 4. Refresh in-memory project list.
    try {
      await ProjectStore.instance.rescan();
    } catch (_) {}

    await SilentLog.info(
      'comma_path_auto_relocate',
      'done old=${plan.oldAncestor} new=${plan.newAncestor} '
      'symlink=$symlinkOk migrated=$migrated',
    );
    return CommaRelocateResult(
      success: true,
      errorKo: null,
      migrated: migrated,
    );
  }

  // ── migration helpers ────────────────────────────────────────────────────

  static Future<int> _migrateCrashImmunityJson(CommaRelocatePlan plan) async {
    try {
      final String home = Platform.environment['HOME'] ?? '';
      final File f = File(
        '$home/Library/Application Support/dev.rogan.deletefix/'
        'ios_rebuild_crash_immunity.json',
      );
      if (!await f.exists()) return 0;
      final String raw = await f.readAsString();
      if (raw.trim().isEmpty) return 0;
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return 0;
      final Map<String, dynamic> all = Map<String, dynamic>.from(decoded);
      int changed = 0;
      final Map<String, dynamic> next = <String, dynamic>{};
      all.forEach((String k, Object? v) {
        final String nk = _rewritePath(k, plan);
        if (nk != k) changed++;
        next[nk] = v;
      });
      if (changed == 0) return 0;
      await f.writeAsString(
        const JsonEncoder.withIndent('  ').convert(next),
      );
      return changed;
    } catch (_) {
      return 0;
    }
  }

  static Future<int> _migrateSharedPrefsStrings(CommaRelocatePlan plan) async {
    int total = 0;
    try {
      final SharedPreferences sp = await SharedPreferences.getInstance();
      for (final String key in sp.getKeys()) {
        final Object? v = sp.get(key);
        if (v is! String) continue;
        if (!v.contains(plan.oldAncestor)) continue;
        final String rewritten = v.replaceAll(plan.oldAncestor, plan.newAncestor);
        if (rewritten == v) continue;
        await sp.setString(key, rewritten);
        total++;
      }
    } catch (_) {}
    return total;
  }

  static Future<int> _migrateMacAppsJson(CommaRelocatePlan plan) async {
    try {
      final String home = Platform.environment['HOME'] ?? '';
      final File f = File(
        '$home/Library/Application Support/dev.rogan.deletefix/mac_apps.json',
      );
      if (!await f.exists()) return 0;
      final String raw = await f.readAsString();
      if (!raw.contains(plan.oldAncestor)) return 0;
      final String next = raw.replaceAll(plan.oldAncestor, plan.newAncestor);
      if (next == raw) return 0;
      await f.writeAsString(next);
      return 1;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> _migrateSourceRoots(CommaRelocatePlan plan) async {
    try {
      await SourceRoots.instance.load();
      final List<String> roots = List<String>.from(SourceRoots.instance.roots);
      for (final String r in roots) {
        if (r == plan.oldAncestor || r.startsWith('${plan.oldAncestor}/')) {
          final String updated = plan.newAncestor + r.substring(plan.oldAncestor.length);
          await SourceRoots.instance.remove(r);
          await SourceRoots.instance.add(updated);
        }
      }
    } catch (_) {}
  }

  static String _rewritePath(String p, CommaRelocatePlan plan) {
    if (p == plan.oldAncestor) return plan.newAncestor;
    if (p.startsWith('${plan.oldAncestor}/')) {
      return plan.newAncestor + p.substring(plan.oldAncestor.length);
    }
    return p;
  }
}

class CommaRelocatePlan {
  const CommaRelocatePlan({
    required this.oldAncestor,
    required this.newAncestor,
    required this.projectRoot,
  });

  /// The deepest ancestor of [projectRoot] whose folder name contains a comma.
  final String oldAncestor;

  /// [oldAncestor] with commas replaced by hyphens.
  final String newAncestor;

  /// The original project root we were asked to fix. The symlink at
  /// [oldAncestor] means this path will continue to resolve after the move.
  final String projectRoot;

  String get newProjectRoot =>
      newAncestor + projectRoot.substring(oldAncestor.length);
}

class CommaRelocateResult {
  const CommaRelocateResult({
    required this.success,
    required this.errorKo,
    required this.migrated,
  });

  final bool success;
  final String? errorKo;
  final int migrated;
}
