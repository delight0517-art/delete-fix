import 'models.dart';
import 'job_retry.dart';

/// Resolve the one freshest discovered project for a bundle.
/// Returns null for missing or tied candidates so retry never guesses.
FlutterProject? latestIosRetrySource(
  Iterable<FlutterProject> projects,
  String bundleId,
) {
  final matches = projects
      .where((FlutterProject project) => project.matchesBundleId(bundleId))
      .toList(growable: false);
  if (matches.isEmpty) return null;
  final latest = matches
      .map((FlutterProject project) => project.lastModified)
      .reduce((a, b) => a.isAfter(b) ? a : b);
  final freshest = matches
      .where((FlutterProject project) => project.lastModified == latest)
      .toList(growable: false);
  return freshest.length == 1 ? freshest.single : null;
}

/// Rebind an iOS retry to the current source snapshot. Non-iOS jobs are
/// returned unchanged; missing or ambiguous iOS candidates refuse the retry.
JobRetrySpec? rebindIosRetryToLatestSource(
  JobRetrySpec spec,
  Iterable<FlutterProject> projects,
) {
  if (spec.kind != JobRetryKind.iosReinstall &&
      spec.kind != JobRetryKind.terminalInstall) {
    return spec;
  }
  final String? bundleId = spec.bundleId;
  if (bundleId == null || bundleId.isEmpty) return null;
  final FlutterProject? project = latestIosRetrySource(projects, bundleId);
  if (project == null) return null;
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
    productNameGuess: spec.productNameGuess,
    nativeIos: spec.nativeIos,
  );
}
