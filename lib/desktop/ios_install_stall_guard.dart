import 'dart:math' as math;

import 'failure_patterns.dart';
import 'ios_native_dep_tier.dart';

/// Detects misleading "still building" UX and stuck `devicectl install`.
class IosInstallStallGuard {
  IosInstallStallGuard._();

  /// When install runs longer than this without progress, autopilot should fire.
  static int stallAutopilotSeconds({int? lastSuccessWallSeconds}) {
    if (lastSuccessWallSeconds != null && lastSuccessWallSeconds <= 240) {
      return (lastSuccessWallSeconds * 0.4).clamp(40, 70).toInt();
    }
    return 55;
  }

  /// Max wall time for `devicectl device install` after Xcode already finished.
  ///
  /// Prefers [lastInstallOnlySeconds] (recorded per-project install phase only)
  /// over [lastSuccessTotalSeconds] (full build + install) because it is more
  /// accurate. Falls back to tier-based defaults when neither is available.
  static int tierDefaultInstallTimeoutSeconds(
    IosNativeDepTier tier,
  ) =>
      switch (tier) {
        IosNativeDepTier.heavy => 360,
        IosNativeDepTier.medium => 300,
        IosNativeDepTier.light => 240,
      };

  static int recommendedInstallTimeoutSeconds({
    int? lastInstallOnlySeconds,
    int? lastSuccessTotalSeconds,
    IosNativeDepTier tier = IosNativeDepTier.medium,
  }) {
    if (lastInstallOnlySeconds != null && lastInstallOnlySeconds > 0) {
      // Fast upgrade installs (e.g. 10s) must not shrink the next cap to 90s.
      if (lastInstallOnlySeconds < 60) {
        return tierDefaultInstallTimeoutSeconds(tier);
      }
      // 2.5× recorded install time; floor 180s (real devices often stall >90s).
      return (lastInstallOnlySeconds * 2.5).round().clamp(180, 900);
    }
    int base;
    if (lastSuccessTotalSeconds != null && lastSuccessTotalSeconds < 180) {
      base = (lastSuccessTotalSeconds * 3).clamp(120, 300);
    } else {
      base = switch (tier) {
        IosNativeDepTier.heavy => 420,
        IosNativeDepTier.medium => 300,
        IosNativeDepTier.light => 240,
      };
    }
    if (lastSuccessTotalSeconds != null && lastSuccessTotalSeconds >= 180) {
      base = math.max(
        base,
        (lastSuccessTotalSeconds * 2.5).round().clamp(180, 900),
      );
    }
    return base;
  }

  static bool logLooksLikeStuckInstallMisreportedAsBuild(String log) =>
      failureLogLooksLikeStuckDeviceInstallAfterBuild(log);

  static bool installPhaseRunningTooLong({
    required Duration sinceXcodeBuildDone,
    int? lastSuccessTotalSeconds,
  }) {
    final int limit = stallAutopilotSeconds(
      lastSuccessWallSeconds: lastSuccessTotalSeconds,
    );
    return sinceXcodeBuildDone.inSeconds > limit + 30;
  }
}
