import 'dart:io';

import 'models.dart';
import 'native_apple_build.dart';
import 'website_project.dart';

/// Detects iOS / macOS / Android targets from disk — not only parsed bundle IDs.
abstract final class DeployPlatformTargets {
  DeployPlatformTargets._();

  static bool projectEligibleForBacklog(FlutterProject p) {
    switch (p.kind) {
      case ProjectKind.flutter:
      case ProjectKind.swiftPm:
      case ProjectKind.xcode:
      case ProjectKind.xcworkspace:
        return true;
      case ProjectKind.unknown:
        return _existsSync('${p.rootPath}/pubspec.yaml') ||
            _dirExists('${p.rootPath}/ios') ||
            _dirExists('${p.rootPath}/macos') ||
            _dirExists('${p.rootPath}/android');
    }
  }

  static Future<bool> hasIos(FlutterProject p) async {
    if (p.iosBundleIds.isNotEmpty) return true;
    if (await _dirExistsAsync('${p.rootPath}/ios')) {
      return _existsSync('${p.rootPath}/ios/Runner.xcodeproj') ||
          _existsSync('${p.rootPath}/ios/Podfile') ||
          await _anyXcodeprojUnder('${p.rootPath}/ios');
    }
    if (p.kind == ProjectKind.xcode || p.kind == ProjectKind.xcworkspace) {
      return p.iosBundleIds.isNotEmpty;
    }
    return false;
  }

  static Future<bool> hasMac(FlutterProject p) async {
    if (p.macosBundleIds.isNotEmpty) return true;
    if (p.recentMacAppPath != null && p.recentMacAppPath!.isNotEmpty) {
      return true;
    }
    if (await _dirExistsAsync('${p.rootPath}/macos')) {
      return _existsSync('${p.rootPath}/macos/Runner.xcodeproj') ||
          _existsSync('${p.rootPath}/macos/Podfile') ||
          await _anyXcodeprojUnder('${p.rootPath}/macos');
    }
    if (p.kind == ProjectKind.xcode ||
        p.kind == ProjectKind.xcworkspace ||
        p.kind == ProjectKind.swiftPm) {
      if (p.macosBundleIds.isNotEmpty || p.recentMacAppPath != null) {
        return true;
      }
      if (await findMacOnlyNativeXcodeProject(p.rootPath) != null) {
        return true;
      }
    }
    return false;
  }

  static Future<bool> hasAndroid(FlutterProject p) async {
    return _dirExists('${p.rootPath}/android');
  }

  static Future<bool> hasWebsite(String rootPath) async {
    return File('$rootPath/package.json').existsSync() &&
        (await websiteProjectFromRoot(rootPath)) != null;
  }

  static bool _existsSync(String path) => File(path).existsSync();

  static bool _dirExists(String path) => Directory(path).existsSync();

  static Future<bool> _dirExistsAsync(String path) async =>
      Directory(path).exists();

  static Future<bool> _anyXcodeprojUnder(String root) async {
    final Directory d = Directory(root);
    if (!await d.exists()) return false;
    try {
      await for (final FileSystemEntity e in d.list(recursive: true)) {
        if (e.path.endsWith('.xcodeproj')) return true;
      }
    } catch (_) {
      return false;
    }
    return false;
  }
}
