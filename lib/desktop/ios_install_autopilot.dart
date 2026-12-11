import 'ios_install_problem_solver.dart';
import 'jobs.dart';

/// Entry point for automatic phone install — delegates to [IosInstallProblemSolver].
class IosInstallAutopilot {
  IosInstallAutopilot._();

  static int get maxInstallAttempts => 7;

  static Future<int> runInstallUntilDone({
    required Job job,
    required String deviceId,
    required String appPath,
    required String? sourceProjectRoot,
    required Duration hardTimeout,
    required String bundleId,
    required String flutterPath,
    String? flutterProjectRoot,
    String? deviceDisplayName,
  }) {
    return IosInstallProblemSolver.solveInstall(
      job: job,
      deviceId: deviceId,
      deviceDisplayName: deviceDisplayName,
      appPath: appPath,
      bundleId: bundleId,
      sourceProjectRoot: sourceProjectRoot,
      flutterProjectRoot: flutterProjectRoot,
      flutterPath: flutterPath,
      hardTimeout: hardTimeout,
    );
  }
}
