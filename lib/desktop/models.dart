// Pure data classes used by the desktop inspector.

/// How [DeviceCtl.backupAppSandboxToDirectory] completed.
enum AppSandboxBackupMode {
  /// One `devicectl device copy from --source .` succeeded.
  singleDirectoryCopy,

  /// Fell back to listing every file and copying individually.
  perFileCopy,
}

/// Result of pulling an iOS app sandbox onto the Mac.
class AppSandboxBackupResult {
  const AppSandboxBackupResult({
    required this.mode,
    required this.destinationPath,
    this.fileCount,
    this.directoryCopyError,
  });

  final AppSandboxBackupMode mode;
  final String destinationPath;

  /// Set when [mode] is [AppSandboxBackupMode.perFileCopy] (number copied).
  final int? fileCount;

  /// When directory copy failed first, we keep the stderr for diagnostics.
  final String? directoryCopyError;
}

/// What sort of source project we discovered on disk.
///
/// Delete Fix recognises four flavours so the user can keep ALL their work
/// inside one source-folder drop, regardless of whether the project is a
/// pure-Flutter app, a SwiftUI Mac app, an Xcode workspace, or a mix.
enum ProjectKind {
  flutter('Flutter', 'pubspec.yaml 기반 Flutter 프로젝트'),
  swiftPm('SwiftPM', 'Package.swift 기반 Swift Package'),
  xcode('Xcode', '.xcodeproj 단독 프로젝트'),
  xcworkspace('Xcode Workspace', '.xcworkspace 다중 프로젝트'),
  unknown('알 수 없음', '');

  const ProjectKind(this.label, this.hint);
  final String label;
  final String hint;
}

/// One project that Delete Fix discovered while scanning a source root.
///
/// Historically this was Flutter-only (hence the class name we kept for
/// backwards compatibility); today the same class also represents native
/// Apple projects (SwiftPM / Xcode / Workspace).
class FlutterProject {
  final String packageName;
  final String rootPath;

  /// What kind of project this is. Defaults to [ProjectKind.flutter] so
  /// existing callers that only ever produced Flutter projects keep working
  /// without changes.
  final ProjectKind kind;

  /// Human-readable product name. For Flutter this is the `name:` from
  /// `pubspec.yaml`. For SwiftPM it's the `name:` in `Package.swift`. For
  /// Xcode it's the `PRODUCT_NAME` (or the `.xcodeproj`'s basename) so we
  /// can fuzzy-match against an installed Mac app's display name.
  final String productName;

  final List<String> iosBundleIds;
  final List<String> macosBundleIds;

  /// Most recent `.app` we found under typical build output directories
  /// (`build/macos/Build/Products/Release/` for Flutter,
  /// `build/Release/` or DerivedData for native Xcode).
  final String? recentMacAppPath;
  final DateTime lastModified;

  const FlutterProject({
    required this.packageName,
    required this.rootPath,
    required this.iosBundleIds,
    required this.macosBundleIds,
    required this.recentMacAppPath,
    required this.lastModified,
    this.kind = ProjectKind.flutter,
    String? productName,
  }) : productName = productName ?? packageName;

  /// Returns true if any of the project's iOS bundle IDs match the given one.
  bool matchesBundleId(String bundleId) => iosBundleIds.contains(bundleId);

  /// Returns true if any of the project's macOS bundle IDs match the given one.
  bool matchesMacBundleId(String bundleId) => macosBundleIds.contains(bundleId);

  /// Folder name as a user-friendly project label.
  String get folderName => rootPath.split('/').last;
}

class DeviceFile {
  final String name;
  final String relativePath;
  final int sizeBytes;
  final DateTime? lastModified;
  final bool isDirectory;

  const DeviceFile({
    required this.name,
    required this.relativePath,
    required this.sizeBytes,
    required this.lastModified,
    required this.isDirectory,
  });

  factory DeviceFile.fromJson(Map<String, dynamic> json) {
    final metadata = json['metadata'] as Map<String, dynamic>? ?? const {};
    final resources = json['resources'] as Map<String, dynamic>? ?? const {};
    final modString = metadata['lastModDate'] as String?;
    return DeviceFile(
      name: (json['name'] as String?) ?? '',
      relativePath: (json['relativePath'] as String?) ?? '',
      sizeBytes: (metadata['size'] as num?)?.toInt() ?? 0,
      lastModified: modString != null ? DateTime.tryParse(modString) : null,
      isDirectory: (resources['isDirectory'] as bool?) ?? false,
    );
  }
}

/// First-line metadata from an `.ips` crash report.
class CrashHeader {
  final String appName;
  final String? bundleId;
  final String? appVersion;
  final DateTime? timestamp;
  final String? osVersion;
  final String? bugType;

  const CrashHeader({
    required this.appName,
    required this.bundleId,
    required this.appVersion,
    required this.timestamp,
    required this.osVersion,
    required this.bugType,
  });

  factory CrashHeader.fromJson(Map<String, dynamic> json) {
    final tsString = json['timestamp'] as String?;
    DateTime? ts;
    if (tsString != null) {
      ts = DateTime.tryParse(tsString.replaceAll(' ', 'T'));
    }
    return CrashHeader(
      appName: (json['app_name'] as String?) ?? (json['name'] as String?) ?? '',
      bundleId: json['bundleID'] as String?,
      appVersion: json['app_version'] as String?,
      timestamp: ts,
      osVersion: json['os_version'] as String?,
      bugType: json['bug_type'] as String?,
    );
  }
}

/// One installed iOS app row from `devicectl device info apps --json-output`.
class InstalledIosApp {
  final String name;
  final String bundleIdentifier;
  final String version;
  final bool builtByDeveloper;
  final bool removable;

  const InstalledIosApp({
    required this.name,
    required this.bundleIdentifier,
    required this.version,
    required this.builtByDeveloper,
    required this.removable,
  });

  factory InstalledIosApp.fromJson(Map<String, dynamic> json) {
    final String bundle = (json['bundleIdentifier'] as String?) ??
        (json['bundleID'] as String?) ??
        (json['bundle_id'] as String?) ??
        '';
    final String version = (json['version'] as String?) ??
        (json['shortVersion'] as String?) ??
        '?';
    final String? build = json['bundleVersion'] as String?;
    return InstalledIosApp(
      name: (json['name'] as String?) ??
          (json['displayName'] as String?) ??
          (bundle.isNotEmpty ? bundle : '(이름 없음)'),
      bundleIdentifier: bundle,
      version: build == null || build.isEmpty || version.contains('+')
          ? version
          : '$version+$build',
      builtByDeveloper: (json['builtByDeveloper'] as bool?) ?? false,
      removable: (json['removable'] as bool?) ?? true,
    );
  }
}
