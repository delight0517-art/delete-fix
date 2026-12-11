import 'dart:io';

import 'models.dart';
import 'services.dart';

/// Finds Flutter apps under a parent folder (e.g. `6VPN_Image_Blocker/mobile/`).
abstract final class NestedFlutterDiscovery {
  NestedFlutterDiscovery._();

  static const List<String> _hintDirs = <String>[
    'mobile',
    'app',
    'client',
    'flutter',
    'frontend',
  ];

  static const Set<String> _skipDirNames = <String>{
    '.git',
    '.dart_tool',
    'node_modules',
    'Pods',
    'build',
    '.build',
    'DerivedData',
    '.gradle',
    '.idea',
    '.vscode',
    '.cursor',
  };

  /// Returns Flutter projects under [probeRoots] not already in [knownProjects].
  static Future<List<FlutterProject>> mergeMissing({
    required List<FlutterProject> knownProjects,
    required Iterable<String> probeRoots,
    ProjectScanner? scanner,
    bool Function()? shouldCancel,
  }) async {
    final Set<String> known = knownProjects
        .map((FlutterProject p) => p.rootPath)
        .toSet();
    final List<FlutterProject> extra = <FlutterProject>[];
    final ProjectScanner sc = scanner ?? ProjectScanner();

    for (final String root in probeRoots) {
      if (shouldCancel?.call() ?? false) break;
      final Directory dir = Directory(root.trim());
      if (!await dir.exists()) continue;
      if (await File('${dir.path}/pubspec.yaml').exists()) continue;
      await _probeDir(
        dir,
        known,
        extra,
        sc,
        depth: 0,
        shouldCancel: shouldCancel,
      );
    }
    return extra;
  }

  static Future<void> _probeDir(
    Directory dir,
    Set<String> known,
    List<FlutterProject> out,
    ProjectScanner scanner, {
    required int depth,
    int maxDepth = 2,
    bool Function()? shouldCancel,
  }) async {
    if (depth > maxDepth || (shouldCancel?.call() ?? false)) return;
    try {
      await for (final FileSystemEntity entity in dir.list(
        followLinks: false,
      )) {
        if (shouldCancel?.call() ?? false) break;
        if (entity is! Directory) continue;
        final String name = entity.path.split('/').last;
        if (name.startsWith('.') || _skipDirNames.contains(name)) continue;
        if (ProjectScanner.isSkippableFolderPath(entity.path)) continue;
        if (name.endsWith('.xcodeproj') ||
            name.endsWith('.xcworkspace') ||
            name.toLowerCase().endsWith('.app')) {
          continue;
        }

        final File pub = File('${entity.path}/pubspec.yaml');
        if (await pub.exists()) {
          if (known.add(entity.path)) {
            final FlutterProject? p = await scanner.tryParseFlutterRoot(
              entity.path,
            );
            if (p != null) out.add(p);
          }
          continue;
        }

        if (depth == 0) {
          for (final String hint in _hintDirs) {
            final String hintedPath = '${entity.path}/$hint';
            if (!known.contains(hintedPath) &&
                await File('$hintedPath/pubspec.yaml').exists()) {
              if (known.add(hintedPath)) {
                final FlutterProject? p = await scanner.tryParseFlutterRoot(
                  hintedPath,
                );
                if (p != null) out.add(p);
              }
            }
          }
        }

        if (depth < maxDepth) {
          await _probeDir(
            entity,
            known,
            out,
            scanner,
            depth: depth + 1,
            shouldCancel: shouldCancel,
          );
        }
      }
    } on FileSystemException {
      // Unreadable folder — skip.
    }
  }

  /// True when [rootPath] has a direct child with `pubspec.yaml` (wrapper folder).
  static Future<bool> hasDirectChildPubspec(
    String rootPath, {
    bool Function()? shouldCancel,
  }) async {
    if (shouldCancel?.call() ?? false) return false;
    final Directory dir = Directory(rootPath);
    if (!await dir.exists()) return false;
    try {
      await for (final FileSystemEntity entity in dir.list(
        followLinks: false,
      )) {
        if (shouldCancel?.call() ?? false) break;
        if (entity is! Directory) continue;
        final bool hasPubspec = await File(
          '${entity.path}/pubspec.yaml',
        ).exists();
        if (shouldCancel?.call() ?? false) return false;
        if (hasPubspec) return true;
      }
    } on FileSystemException {
      return false;
    }
    return false;
  }
}
