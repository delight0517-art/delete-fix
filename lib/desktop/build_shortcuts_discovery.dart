import 'dart:io';

import 'models.dart';
import 'nested_flutter_discovery.dart';
import 'project_store.dart';
import 'services.dart';

/// Resolves a dropped folder or known scan entry into a [FlutterProject].
abstract final class BuildShortcutsDiscovery {
  BuildShortcutsDiscovery._();

  static Future<FlutterProject?> resolveProjectFromPath(String rawPath) async {
    final String path = _norm(rawPath);
    if (path.isEmpty || !Directory(path).existsSync()) return null;

    final FlutterProject? fromStore = _fromProjectStore(path);
    if (fromStore != null) return fromStore;

    final ProjectScanner scanner = ProjectScanner();
    if (await File('$path/pubspec.yaml').exists()) {
      return scanner.tryParseFlutterRoot(path);
    }

    final List<FlutterProject> nested = await NestedFlutterDiscovery.mergeMissing(
      knownProjects: ProjectStore.instance.projects,
      probeRoots: <String>[path],
      scanner: scanner,
    );
    if (nested.length == 1) return nested.first;
    if (nested.isNotEmpty) {
      nested.sort(
        (FlutterProject a, FlutterProject b) =>
            b.lastModified.compareTo(a.lastModified),
      );
      return nested.first;
    }

    final List<FlutterProject> scanned = await ProjectScanner(maxDepth: 2).scan(
      roots: <Directory>[Directory(path)],
    );
    if (scanned.length == 1) return scanned.first;
    if (scanned.isNotEmpty) {
      scanned.sort(
        (FlutterProject a, FlutterProject b) =>
            b.lastModified.compareTo(a.lastModified),
      );
      return scanned.first;
    }
    return null;
  }

  static FlutterProject? _fromProjectStore(String path) {
    final String norm = _norm(path);
    for (final FlutterProject p in ProjectStore.instance.projects) {
      if (_norm(p.rootPath) == norm) return p;
    }
    return null;
  }

  static String _norm(String path) {
    try {
      return Directory(path.trim()).resolveSymbolicLinksSync();
    } catch (_) {
      return path.trim();
    }
  }
}
