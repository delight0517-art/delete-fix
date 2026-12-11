import 'dart:io';

import 'source_roots.dart';
import 'website_project.dart';

/// Finds npm website roots under [SourceRoots] (and optional extra roots).
abstract final class WebsiteProjectDiscovery {
  WebsiteProjectDiscovery._();

  static const int _maxDepth = 6;

  static const Set<String> _skipDirNames = <String>{
    'node_modules',
    '.git',
    'build',
    'dist',
    '.dart_tool',
    'Pods',
    '.symlinks',
    'DerivedData',
    '.pub-cache',
    'coverage',
  };

  static Future<List<WebsiteProject>> discover({
    Iterable<String>? extraRoots,
  }) async {
    await SourceRoots.instance.load();
    final Set<String> roots = <String>{
      ...SourceRoots.instance.roots,
      if (extraRoots != null) ...extraRoots,
    };

    final Set<String> seen = <String>{};
    final List<WebsiteProject> out = <WebsiteProject>[];

    for (final String raw in roots) {
      final String root = SourceRoots.normalizeDroppedPath(raw);
      if (!Directory(root).existsSync()) continue;
      await _walk(Directory(root), seen, out, depth: 0);
    }

    out.sort(
      (WebsiteProject a, WebsiteProject b) =>
          a.rootPath.toLowerCase().compareTo(b.rootPath.toLowerCase()),
    );
    return out;
  }

  static Future<void> _walk(
    Directory dir,
    Set<String> seen,
    List<WebsiteProject> out, {
    required int depth,
  }) async {
    if (depth > _maxDepth) return;

    String norm;
    try {
      norm = dir.resolveSymbolicLinksSync();
    } catch (_) {
      norm = dir.path;
    }
    if (seen.contains(norm)) return;

    final WebsiteProject? here = await websiteProjectFromRoot(norm);
    if (here != null) {
      seen.add(norm);
      out.add(here);
      return;
    }

    if (!await dir.exists()) return;

    try {
      await for (final FileSystemEntity e in dir.list(followLinks: false)) {
        if (e is! Directory) continue;
        final String name = e.uri.pathSegments
            .where((String s) => s.isNotEmpty)
            .lastOrNull ??
            '';
        if (_skipDirNames.contains(name)) continue;
        if (name.startsWith('.')) continue;
        await _walk(e, seen, out, depth: depth + 1);
      }
    } catch (_) {
      // permission
    }
  }
}
