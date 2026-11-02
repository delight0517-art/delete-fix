import 'dart:convert';
import 'dart:io';

enum TestFlightArchiveState {
  unsupported,
  missing,
  unreadable,
  bundleIdRequired,
  wrongBundle,
  signedCandidate,
}

class TestFlightArchivePreflight {
  const TestFlightArchivePreflight({
    required this.state,
    this.archivePath,
    this.bundleId,
    this.version,
    this.build,
  });

  final TestFlightArchiveState state;
  final String? archivePath;
  final String? bundleId;
  final String? version;
  final String? build;
}

TestFlightArchiveState assessTestFlightArchive({
  required String? actualBundleId,
  required String? expectedBundleId,
  required bool signatureValid,
}) {
  if (actualBundleId == null || actualBundleId.isEmpty || !signatureValid) {
    return TestFlightArchiveState.unreadable;
  }
  if (expectedBundleId == null) {
    return TestFlightArchiveState.bundleIdRequired;
  }
  if (actualBundleId != expectedBundleId) {
    return TestFlightArchiveState.wrongBundle;
  }
  return TestFlightArchiveState.signedCandidate;
}

String testFlightAiHandoff({
  required String projectPath,
  required List<String> bundleIds,
  required TestFlightArchivePreflight archive,
}) =>
    'Prepare a TestFlight release for exactly one iOS app. Project: $projectPath. '
    'Known bundle IDs: ${bundleIds.isEmpty ? "unknown" : bundleIds.join(", ")}. '
    'Delete Fix archive check: ${archive.state.name}; '
    'archive: ${archive.archivePath ?? "none"}; '
    'bundle: ${archive.bundleId ?? "unknown"}; '
    'version/build: ${archive.version ?? "?"}+${archive.build ?? "?"}. '
    'First verify source provenance, exact bundle/version, signing, and current '
    'App Store Connect state. Reuse a matching verified artifact; build this '
    'project only if required. Do not build other apps, upload, submit, change '
    'metadata, or spend money without my explicit request. Report each gate separately.';

List<String> testFlightBundleIdsForSelection(
  List<String> bundleIds, {
  String? selectedBundleId,
}) {
  final List<String> choices =
      bundleIds
          .map((String id) => id.trim())
          .where((String id) => id.isNotEmpty)
          .toSet()
          .toList()
        ..sort();
  return selectedBundleId != null && choices.contains(selectedBundleId)
      ? <String>[selectedBundleId]
      : choices;
}

/// Checks the normal Xcode archive location without building or exporting it.
/// A passing result is only a signed, bundle-matched candidate; source freshness
/// and App Store Connect processing still need separate readback.
Future<TestFlightArchivePreflight> inspectTestFlightArchive({
  required String projectPath,
  required String? expectedBundleId,
}) async {
  if (!Platform.isMacOS) {
    return const TestFlightArchivePreflight(
      state: TestFlightArchiveState.unsupported,
    );
  }

  final Directory archiveDirectory = Directory(
    '$projectPath/build/ios/archive',
  );
  if (!await archiveDirectory.exists()) {
    return const TestFlightArchivePreflight(
      state: TestFlightArchiveState.missing,
    );
  }

  final List<FileSystemEntity> archives = await archiveDirectory
      .list(followLinks: false)
      .where(
        (FileSystemEntity entity) =>
            entity is Directory && entity.path.endsWith('.xcarchive'),
      )
      .toList();
  if (archives.isEmpty) {
    return const TestFlightArchivePreflight(
      state: TestFlightArchiveState.missing,
    );
  }
  Future<DateTime> modified(FileSystemEntity entity) async {
    try {
      return (await entity.stat()).modified;
    } on FileSystemException {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
  }

  final Map<FileSystemEntity, DateTime> modifiedTimes =
      <FileSystemEntity, DateTime>{
        for (final FileSystemEntity archive in archives)
          archive: await modified(archive),
      };
  archives.sort(
    (FileSystemEntity a, FileSystemEntity b) =>
        modifiedTimes[b]!.compareTo(modifiedTimes[a]!),
  );
  final String archivePath = archives.first.path;
  final File info = File('$archivePath/Info.plist');
  if (!await info.exists()) {
    return TestFlightArchivePreflight(
      state: TestFlightArchiveState.unreadable,
      archivePath: archivePath,
    );
  }

  try {
    final ProcessResult plist = await Process.run('plutil', <String>[
      '-convert',
      'json',
      '-o',
      '-',
      info.path,
    ]);
    if (plist.exitCode != 0) throw const FormatException();
    final Map<String, dynamic> root =
        jsonDecode(plist.stdout as String) as Map<String, dynamic>;
    final Map<String, dynamic> app =
        root['ApplicationProperties'] as Map<String, dynamic>? ?? const {};
    final String? bundleId = app['CFBundleIdentifier'] as String?;
    final String? appRelativePath = app['ApplicationPath'] as String?;
    final List<String> appPathParts = appRelativePath?.split('/') ?? const [];
    if (bundleId == null ||
        appPathParts.length < 2 ||
        appPathParts.first != 'Applications' ||
        appPathParts.any(
          (String part) => part.isEmpty || part == '.' || part == '..',
        ) ||
        !appPathParts.last.endsWith('.app')) {
      throw const FormatException();
    }
    final ProcessResult signature = await Process.run('codesign', <String>[
      '--verify',
      '--deep',
      '--strict',
      '$archivePath/Products/$appRelativePath',
    ]);
    final TestFlightArchiveState state = assessTestFlightArchive(
      actualBundleId: bundleId,
      expectedBundleId: expectedBundleId,
      signatureValid: signature.exitCode == 0,
    );
    if (state == TestFlightArchiveState.unreadable) {
      return TestFlightArchivePreflight(
        state: state,
        archivePath: archivePath,
        bundleId: bundleId,
      );
    }
    return TestFlightArchivePreflight(
      state: state,
      archivePath: archivePath,
      bundleId: bundleId,
      version: app['CFBundleShortVersionString'] as String?,
      build: app['CFBundleVersion'] as String?,
    );
  } catch (_) {
    return TestFlightArchivePreflight(
      state: TestFlightArchiveState.unreadable,
      archivePath: archivePath,
    );
  }
}
