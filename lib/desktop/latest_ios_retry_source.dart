import 'dart:io';

import 'android_project.dart';
import 'models.dart';
import 'job_retry.dart';

/// Resolve the one freshest discovered project for a bundle by source-file
/// modification time. `FlutterProject.lastModified` tracks the discovery
/// marker (usually pubspec.yaml), which can stay old while app code changes.
/// Returns null for missing, unreadable, or tied candidates so retry never
/// falls back to a stale terminal working directory.
Future<FlutterProject?> latestIosRetrySource(
  Iterable<FlutterProject> projects,
  String bundleId,
) async {
  final matches = projects
      .where((FlutterProject project) => project.matchesBundleId(bundleId))
      .toList(growable: false);
  if (matches.isEmpty) return null;

  final List<(FlutterProject, DateTime)> versions =
      <(FlutterProject, DateTime)>[];
  for (final FlutterProject project in matches) {
    final DateTime? modified = await _latestSourceFileModification(
      project.rootPath,
    );
    if (modified == null) return null;
    versions.add((project, modified));
  }
  final DateTime latest = versions
      .map((entry) => entry.$2)
      .reduce((a, b) => a.isAfter(b) ? a : b);
  final List<FlutterProject> freshest = versions
      .where((entry) => entry.$2 == latest)
      .map((entry) => entry.$1)
      .toList(growable: false);
  return freshest.length == 1 ? freshest.single : null;
}

const Set<String> _generatedDirectories = <String>{
  '.dart_tool',
  '.git',
  '.gradle',
  '.symlinks',
  'build',
  'coverage',
  'DerivedData',
  'node_modules',
  'Pods',
};

const Set<String> _sourceExtensions = <String>{
  '.c',
  '.cc',
  '.cpp',
  '.dart',
  '.entitlements',
  '.gradle',
  '.h',
  '.hpp',
  '.html',
  '.java',
  '.js',
  '.json',
  '.jsx',
  '.kt',
  '.m',
  '.mm',
  '.plist',
  '.pbxproj',
  '.py',
  '.rs',
  '.sh',
  '.swift',
  '.toml',
  '.ts',
  '.tsx',
  '.xcconfig',
  '.xml',
  '.yaml',
  '.yml',
};

Future<DateTime?> _latestSourceFileModification(String rootPath) async {
  final Directory root = Directory(rootPath);
  if (!await root.exists()) return null;

  DateTime? latest;
  final List<Directory> pending = <Directory>[root];
  try {
    while (pending.isNotEmpty) {
      final Directory directory = pending.removeLast();
      await for (final FileSystemEntity entity in directory.list(
        followLinks: false,
      )) {
        final String name = entity.uri.pathSegments.lastWhere(
          (String segment) => segment.isNotEmpty,
          orElse: () => '',
        );
        if (entity is Directory) {
          if (!_generatedDirectories.contains(name) && !name.startsWith('.')) {
            pending.add(entity);
          }
          continue;
        }
        if (entity is! File) continue;
        final String fileName = entity.uri.pathSegments.last;
        final int dot = fileName.lastIndexOf('.');
        final String extension = dot < 0
            ? ''
            : fileName.substring(dot).toLowerCase();
        if (!_sourceExtensions.contains(extension) &&
            fileName != 'Podfile' &&
            fileName != 'pubspec') {
          continue;
        }
        final DateTime modified = await entity.lastModified();
        if (latest == null || modified.isAfter(latest)) latest = modified;
      }
    }
  } on FileSystemException {
    return null;
  }
  return latest;
}

/// Rebind an iOS retry to the current source snapshot. Non-iOS jobs are
/// returned unchanged; missing or ambiguous iOS candidates refuse the retry.
Future<JobRetrySpec?> rebindIosRetryToLatestSource(
  JobRetrySpec spec,
  Iterable<FlutterProject> projects,
) async {
  if (spec.kind != JobRetryKind.iosReinstall &&
      spec.kind != JobRetryKind.terminalInstall) {
    return spec;
  }
  final String? bundleId = spec.bundleId;
  if (bundleId == null || bundleId.isEmpty) return null;
  final FlutterProject? project = await latestIosRetrySource(
    projects,
    bundleId,
  );
  if (project == null) return null;
  final bool? nativeIos = switch (project.kind) {
    ProjectKind.xcode || ProjectKind.xcworkspace => true,
    ProjectKind.flutter => false,
    // A Swift package or unknown project is not an installable iOS app
    // source by itself. Refuse instead of inheriting a stale route flag.
    ProjectKind.swiftPm || ProjectKind.unknown => null,
  };
  if (nativeIos == null) return null;
  return JobRetrySpec(
    kind: spec.kind,
    projectRoot: project.rootPath,
    bundleId: bundleId,
    deviceId: spec.deviceId,
    deviceDisplayName: spec.deviceDisplayName,
    wirelessDeploy: spec.wirelessDeploy,
    siblingBundleSuffix: spec.siblingBundleSuffix,
    busyIosBundleId: spec.busyIosBundleId,
    installPath: spec.installPath,
    productNameGuess: nativeIos ? project.productName : null,
    nativeIos: nativeIos,
  );
}

/// Rebind Android and macOS source-build retries by stable app identity.
/// Legacy failed-job records may not contain a bundle ID, so derive it from
/// their saved project only when that exact project is still discovered.
Future<JobRetrySpec?> rebindBuildRetryToLatestSource(
  JobRetrySpec spec,
  Iterable<FlutterProject> projects,
) async {
  if (spec.kind != JobRetryKind.androidApkExport &&
      spec.kind != JobRetryKind.androidAabExport &&
      spec.kind != JobRetryKind.macRebuild) {
    return spec;
  }

  final List<FlutterProject> candidates = projects.toList(growable: false);
  String? identity = spec.bundleId?.trim();
  if (identity == null || identity.isEmpty) {
    if (spec.kind == JobRetryKind.macRebuild) {
      final List<String> ids = candidates
          .where((FlutterProject p) => _samePath(p.rootPath, spec.projectRoot))
          .expand((FlutterProject p) => p.macosBundleIds)
          .toSet()
          .toList(growable: false);
      if (ids.length != 1) return null;
      identity = ids.single;
    } else {
      try {
        identity = await readAndroidApplicationId(spec.projectRoot);
      } on FileSystemException {
        return null;
      }
    }
  }
  if (identity == null || identity.isEmpty) return null;

  final Iterable<FlutterProject> matching = spec.kind == JobRetryKind.macRebuild
      ? candidates.where((FlutterProject p) => p.matchesMacBundleId(identity!))
      : candidates.where((FlutterProject p) => p.kind == ProjectKind.flutter);
  final List<FlutterProject> projectsWithIdentity = <FlutterProject>[];
  for (final FlutterProject project in matching) {
    if (spec.kind != JobRetryKind.macRebuild) {
      try {
        if (await readAndroidApplicationId(project.rootPath) != identity) {
          continue;
        }
      } on FileSystemException {
        return null;
      }
    }
    projectsWithIdentity.add(project);
  }
  final FlutterProject? latest = await _latestUniqueSource(
    projectsWithIdentity,
  );
  if (latest == null) return null;
  return JobRetrySpec(
    kind: spec.kind,
    projectRoot: latest.rootPath,
    bundleId: identity,
  );
}

Future<FlutterProject?> _latestUniqueSource(
  Iterable<FlutterProject> projects,
) async {
  if (projects.isEmpty) return null;
  final List<(FlutterProject, DateTime)> versions =
      <(FlutterProject, DateTime)>[];
  for (final FlutterProject project in projects) {
    final DateTime? modified = await _latestSourceFileModification(
      project.rootPath,
    );
    if (modified == null) return null;
    versions.add((project, modified));
  }
  final DateTime latest = versions
      .map((entry) => entry.$2)
      .reduce((DateTime a, DateTime b) => a.isAfter(b) ? a : b);
  final List<FlutterProject> freshest = versions
      .where((entry) => entry.$2 == latest)
      .map((entry) => entry.$1)
      .toList(growable: false);
  return freshest.length == 1 ? freshest.single : null;
}

bool _samePath(String a, String b) =>
    Directory(a).absolute.uri.normalizePath() ==
    Directory(b).absolute.uri.normalizePath();
