import 'dart:io';

import 'source_roots.dart';

/// Locates the Delete Fix **source** checkout (folder containing
/// `scripts/build_release.sh`) without always opening Finder.
///
/// Order: env → walk up from [Platform.resolvedExecutable] → registered
/// [SourceRoots] (shallow) → Spotlight (`mdfind`).
class DeleteFixRepoLocator {
  DeleteFixRepoLocator._();

  static const String _scriptRel = 'scripts/build_release.sh';

  static bool isValidRepo(String? p) {
    if (p == null || p.isEmpty) return false;
    final String n = SourceRoots.normalizeDroppedPath(p);
    return File('$n${Platform.pathSeparator}$_scriptRel').existsSync();
  }

  /// Fast checks (no I/O on huge trees beyond ancestors of the binary).
  static String? discoverSync() {
    for (final String? Function() probe in <String? Function()>[
      _fromEnv,
      _walkFromExecutable,
    ]) {
      final String? r = probe();
      if (isValidRepo(r)) {
        return SourceRoots.normalizeDroppedPath(r!);
      }
    }
    return null;
  }

  /// Heavier: source roots + Spotlight.
  static Future<String?> discoverAsync() async {
    final String? fromRoots = await _walkSourceRoots();
    if (isValidRepo(fromRoots)) {
      return SourceRoots.normalizeDroppedPath(fromRoots!);
    }
    final String? fromMd = await _mdfindRepo();
    if (isValidRepo(fromMd)) {
      return SourceRoots.normalizeDroppedPath(fromMd!);
    }
    return null;
  }

  static String? _fromEnv() {
    for (final String key in <String>[
      'DELETE_FIX_REPO',
      'DELETE_FIX_SOURCE_ROOT',
    ]) {
      final String? v = Platform.environment[key]?.trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  static String? _walkFromExecutable() {
    try {
      final String exe = Platform.resolvedExecutable;
      if (exe.isEmpty) return null;
      Directory dir = File(exe).parent;
      for (var i = 0; i < 22; i++) {
        final String p = dir.path;
        if (isValidRepo(p)) return p;
        final Directory parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    } catch (_) {}
    return null;
  }

  static Future<String?> _walkSourceRoots() async {
    await SourceRoots.instance.load();
    for (final String raw in SourceRoots.instance.roots) {
      final String? hit = _findScriptUnderRoot(
        SourceRoots.normalizeDroppedPath(raw),
      );
      if (hit != null) return hit;
    }
    return null;
  }

  /// Checks [root], its direct children, and grandchildren (covers
  /// `appDev/devtool/17AppDelete` when `appDev` alone is a source root).
  static String? _findScriptUnderRoot(String root) {
    if (isValidRepo(root)) return root;
    try {
      final Directory d = Directory(root);
      if (!d.existsSync()) return null;
      final List<FileSystemEntity> kids = d.listSync(followLinks: false);
      for (final FileSystemEntity e in kids) {
        if (e is! Directory) continue;
        if (isValidRepo(e.path)) return e.path;
      }
      var grandChildBudget = 48;
      for (final FileSystemEntity e in kids) {
        if (e is! Directory) continue;
        if (grandChildBudget <= 0) break;
        try {
          for (final FileSystemEntity e2
              in Directory(e.path).listSync(followLinks: false)) {
            grandChildBudget--;
            if (e2 is Directory && isValidRepo(e2.path)) {
              return e2.path;
            }
            if (grandChildBudget <= 0) break;
          }
        } catch (_) {}
      }
    } catch (_) {}
    return null;
  }

  static Future<String?> _mdfindRepo() async {
    try {
      final ProcessResult r = await Process.run(
        'mdfind',
        <String>["kMDItemFSName == 'build_release.sh'"],
      ).timeout(const Duration(seconds: 8));
      if (r.exitCode != 0) return null;
      final List<String> lines = r.stdout
          .toString()
          .split('\n')
          .map((String s) => s.trim())
          .where((String s) => s.isNotEmpty)
          .toList();
      for (final String scriptPath in lines) {
        if (!scriptPath.endsWith(_scriptRel)) continue;
        final String repo = File(scriptPath).parent.parent.path;
        if (!isValidRepo(repo)) continue;
        try {
          final File pub = File('$repo/pubspec.yaml');
          if (!pub.existsSync()) continue;
          final String yaml = pub.readAsStringSync();
          if (yaml.contains('name: app_delete_assistant')) {
            return repo;
          }
        } catch (_) {}
      }
    } catch (_) {}
    return null;
  }
}
