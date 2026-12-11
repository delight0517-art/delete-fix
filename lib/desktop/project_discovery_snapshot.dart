import 'dart:io';

import 'mac_app_store.dart';
import 'mac_apps.dart';
import 'models.dart';
import 'project_store.dart';
import 'services.dart';
import 'source_roots.dart';

/// Read-only project-scan state supplied to AI only for explicit discovery
/// questions. It never starts a scan, build, install, or project mutation.
abstract final class ProjectDiscoverySnapshot {
  static Future<Map<String, Object?>> read(String query) async {
    await SourceRoots.instance.load();
    final List<FlutterProject> projects = ProjectStore.instance.projects;
    final String q = query.trim().toLowerCase();
    final List<FlutterProject> namedProjects = projects
        .where((p) {
          final List<String> searchable = <String>[
            p.packageName,
            p.productName,
            _leaf(p.rootPath) ?? '',
            ...p.iosBundleIds,
            ...p.macosBundleIds,
          ];
          return q.isNotEmpty &&
              searchable.any(
                (String value) =>
                    value.isNotEmpty && q.contains(value.toLowerCase()),
              );
        })
        .toList(growable: false);
    final List<FlutterProject> displayedProjects =
        (namedProjects.isNotEmpty ? namedProjects : projects)
            .take(12)
            .toList(growable: false);

    final List<Map<String, Object?>> appMatches = <Map<String, Object?>>[];
    for (final MacApp app in MacAppStore.instance.apps) {
      final List<MacAppSourceMatch> matches = matchMacAppToProjects(
        app,
        projects,
      );
      if (matches.isEmpty) continue;
      final MacAppSourceMatch match = matches.first;
      final bool queryMatches =
          q.isEmpty ||
          <String>[
            app.name,
            app.bundleId ?? '',
            match.project.productName,
            match.project.packageName,
            _leaf(match.project.rootPath) ?? '',
          ].any(
            (String value) =>
                value.isNotEmpty && q.contains(value.toLowerCase()),
          );
      if (!queryMatches && namedProjects.isNotEmpty) continue;
      appMatches.add(<String, Object?>{
        'app': app.name,
        'bundleId': app.bundleId,
        'project': match.project.productName,
        'projectRoot': match.project.rootPath,
        'reason': match.reason,
        'confidence': match.confidence,
      });
    }

    Map<String, Object?> rootInfo(String path, String kind) => <String, Object?>{
      'path': path,
      'kind': kind,
      'exists': Directory(path).existsSync(),
    };
    return <String, Object?>{
      'query': query,
      'projectScan': <String, Object?>{
        'state': ProjectStore.instance.scanning
            ? 'running'
            : ProjectStore.instance.scannedAt == null
            ? 'not-run'
            : 'complete',
        'scannedAt': ProjectStore.instance.scannedAt?.toIso8601String(),
        'projectCount': projects.length,
        'foundDuringScan': ProjectStore.instance.foundDuringScan,
        'currentFolder': _leaf(ProjectStore.instance.currentPath),
      },
      'macAppScan': <String, Object?>{
        'state': MacAppStore.instance.scanning
            ? 'running'
            : MacAppStore.instance.scannedAt == null
            ? 'not-run'
            : 'complete',
        'scannedAt': MacAppStore.instance.scannedAt?.toIso8601String(),
        'appCount': MacAppStore.instance.apps.length,
      },
      'searchRoots': <Map<String, Object?>>[
        ...ProjectScanner.defaultSearchRoots().map(
          (Directory directory) => rootInfo(directory.path, 'default'),
        ),
        ...SourceRoots.instance.roots.map(
          (String path) => rootInfo(path, 'user-selected'),
        ),
      ],
      'matchedMacAppCount': appMatches.length,
      'macAppMatches': appMatches.take(12).toList(growable: false),
      'namedProjectMatchCount': namedProjects.length,
      'projects': displayedProjects
          .map(
            (FlutterProject p) => <String, Object?>{
              'name': p.productName,
              'packageName': p.packageName,
              'kind': p.kind.label,
              'root': p.rootPath,
              'iosBundleIds': p.iosBundleIds,
              'macosBundleIds': p.macosBundleIds,
            },
          )
          .toList(growable: false),
    };
  }

  static String? _leaf(String? path) {
    if (path == null) return null;
    final List<String> parts = path
        .split(Platform.pathSeparator)
        .where((String part) => part.isNotEmpty)
        .toList(growable: false);
    return parts.isEmpty ? null : parts.last;
  }
}
