import 'dart:io';

import 'flutter_ios_space_safe_build_link.dart';
import 'ios_project_path_risk.dart';
import 'ios_terminal_recipe_guard.dart';

/// Canonical vs safe build roots for **every** Delete Fix Terminal script
/// (iPhone tab, Mac tab, clipboard recipes).
class TerminalBuildPathResolution {
  const TerminalBuildPathResolution({
    required this.canonicalRoot,
    required this.buildRoot,
    required this.usedMirror,
  });

  final String canonicalRoot;
  final String buildRoot;
  final bool usedMirror;

  bool get needsMirror => IosProjectPathRisk.needsSpaceSafeMirror(canonicalRoot);
}

/// Resolves project paths and optional rsync mirrors before Terminal scripts run.
abstract final class TerminalBuildPathResolver {
  TerminalBuildPathResolver._();

  static String _shellSingleQuoted(String s) =>
      "'${s.replaceAll("'", "'\\''")}'";

  static Future<TerminalBuildPathResolution> resolve({
    required String projectRoot,
    void Function(String line)? log,
    bool prepareMirrorIfNeeded = true,
    bool skipRsyncIfFresh = false,
  }) async {
    final String trimmed = projectRoot.trim();
    String canonical = trimmed;
    try {
      canonical = await Directory(trimmed).resolveSymbolicLinks();
    } on FileSystemException {
      canonical = trimmed;
    }

    final bool needsMirror = IosProjectPathRisk.needsSpaceSafeMirror(canonical);
    FlutterIosSpaceSafeBuildSession? session;
    if (needsMirror && prepareMirrorIfNeeded) {
      log?.call(IosProjectPathRisk.describeKo(canonical));
      session = await FlutterIosSpaceSafeBuildLink.prepareSession(
        projectRoot: canonical,
        log: log,
        skipRsyncIfFresh: skipRsyncIfFresh,
      );
    }

    final String buildRoot = session?.safeBuildRoot ?? canonical;
    return TerminalBuildPathResolution(
      canonicalRoot: session?.canonicalRoot ?? canonical,
      buildRoot: buildRoot,
      usedMirror: session != null,
    );
  }

  /// `cd` + path guard (+ mirror auto-fallback when embedded in script).
  static String bashCdAndGuard(TerminalBuildPathResolution resolution) {
    final String qBuild = _shellSingleQuoted(resolution.buildRoot);
    final String qCanon = _shellSingleQuoted(resolution.canonicalRoot);
    final String qMirror = resolution.usedMirror
        ? _shellSingleQuoted(resolution.buildRoot)
        : "''";
    return '''
DELETEFIX_CANONICAL_ROOT=$qCanon
DELETEFIX_MIRROR_ROOT=$qMirror
cd $qBuild
${IosTerminalRecipeGuard.bashPathGuardAfterCd()}
''';
  }
}
