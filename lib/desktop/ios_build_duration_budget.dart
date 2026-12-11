import 'dart:io';
import 'dart:math' as math;

import 'ios_device_rebuild_history.dart';
import 'ios_native_dep_tier.dart';

/// Wall-clock budgets for iOS device builds — scales with native stack weight,
/// app extensions, and this project's last successful reinstall.
abstract final class IosBuildDurationBudget {
  IosBuildDurationBudget._();

  static const Duration _extendChunk = Duration(minutes: 15);
  static const Duration _maxTerminalWatchTotal = Duration(hours: 3);

  /// How long Delete Fix waits on Terminal before auto-extending (not failing).
  static Duration terminalAppWaitBudget({
    required IosNativeDepTier tier,
    int? lastSuccessWallSeconds,
    int extensionTargetCount = 0,
  }) {
    int baseMinutes = switch (tier) {
      IosNativeDepTier.light => 45,
      IosNativeDepTier.medium => 60,
      IosNativeDepTier.heavy => 90,
    };
    if (extensionTargetCount >= 2) baseMinutes += 15;
    if (extensionTargetCount >= 4) baseMinutes += 15;

    var seconds = baseMinutes * 60;
    if (lastSuccessWallSeconds != null && lastSuccessWallSeconds > 120) {
      final int scaled =
          (lastSuccessWallSeconds * 2.5).round() + 600; // +10 min headroom
      seconds = math.max(seconds, scaled);
    }
    seconds = math.min(seconds, _maxTerminalWatchTotal.inSeconds);
    return Duration(seconds: seconds);
  }

  /// Terminal bash watchdog: no log + no compile CPU → kill (not hang forever).
  static int watchdogIdleNoCpuSeconds({
    required IosNativeDepTier tier,
    int? lastSuccessWallSeconds,
    int extensionTargetCount = 0,
  }) {
    int base = switch (tier) {
      IosNativeDepTier.light => TerminalBuildWatchdogDefaults.idleNoCpuLight,
      IosNativeDepTier.medium => TerminalBuildWatchdogDefaults.idleNoCpuMedium,
      IosNativeDepTier.heavy => TerminalBuildWatchdogDefaults.idleNoCpuHeavy,
    };
    if (lastSuccessWallSeconds != null && lastSuccessWallSeconds > 600) {
      base = math.max(base, (lastSuccessWallSeconds * 0.45).round());
    }
    if (extensionTargetCount >= 2) base += 300;
    return math.min(base, 3600);
  }

  static int watchdogIdleHardSeconds({
    required IosNativeDepTier tier,
    int? lastSuccessWallSeconds,
  }) {
    int base = switch (tier) {
      IosNativeDepTier.light => TerminalBuildWatchdogDefaults.idleHardLight,
      IosNativeDepTier.medium => TerminalBuildWatchdogDefaults.idleHardMedium,
      IosNativeDepTier.heavy => TerminalBuildWatchdogDefaults.idleHardHeavy,
    };
    if (lastSuccessWallSeconds != null && lastSuccessWallSeconds > 900) {
      base = math.max(base, (lastSuccessWallSeconds * 1.8).round());
    }
    return math.min(base, 7200);
  }

  /// Max seconds to wait for another parallel reinstall before continuing.
  static int parallelInstallWaitMaxSeconds(IosNativeDepTier tier) {
    return switch (tier) {
      IosNativeDepTier.heavy => 360,
      IosNativeDepTier.medium => 240,
      IosNativeDepTier.light => 120,
    };
  }

  static Duration get watchExtendChunk => _extendChunk;
  static Duration get maxTerminalWatchTotal => _maxTerminalWatchTotal;

  static Future<IosBuildDurationBudgetSnapshot> resolve({
    required String projectRoot,
  }) async {
    final String root = projectRoot.trim();
    final IosNativeDepTier tier = await IosNativeDepTierUtil.classify(root);
    final int? lastSec =
        await IosDeviceRebuildHistory.lastSuccessDurationSeconds(root);
    final int extCount = await _countAppExtensionTargets(root);
    return IosBuildDurationBudgetSnapshot(
      tier: tier,
      lastSuccessWallSeconds: lastSec,
      extensionTargetCount: extCount,
      terminalAppWaitBudget: terminalAppWaitBudget(
        tier: tier,
        lastSuccessWallSeconds: lastSec,
        extensionTargetCount: extCount,
      ),
      watchdogIdleNoCpuSeconds: watchdogIdleNoCpuSeconds(
        tier: tier,
        lastSuccessWallSeconds: lastSec,
        extensionTargetCount: extCount,
      ),
      watchdogIdleHardSeconds: watchdogIdleHardSeconds(
        tier: tier,
        lastSuccessWallSeconds: lastSec,
      ),
      parallelInstallWaitMaxSeconds: parallelInstallWaitMaxSeconds(tier),
    );
  }

  static Future<int> _countAppExtensionTargets(String projectRoot) async {
    try {
      final File pbx = File(
        '$projectRoot/ios/Runner.xcodeproj/project.pbxproj',
      );
      if (!await pbx.exists()) return 0;
      final String body = await pbx.readAsString();
      return 'com.apple.product-type.app-extension'.allMatches(body).length;
    } catch (_) {
      return 0;
    }
  }
}

/// Defaults referenced from [IosBuildDurationBudget] (and tests).
abstract final class TerminalBuildWatchdogDefaults {
  static const int idleNoCpuLight = 900;
  static const int idleNoCpuMedium = 1200;
  static const int idleNoCpuHeavy = 1800;
  static const int idleHardLight = 2400;
  static const int idleHardMedium = 3600;
  static const int idleHardHeavy = 5400;
}

class IosBuildDurationBudgetSnapshot {
  const IosBuildDurationBudgetSnapshot({
    required this.tier,
    required this.lastSuccessWallSeconds,
    required this.extensionTargetCount,
    required this.terminalAppWaitBudget,
    required this.watchdogIdleNoCpuSeconds,
    required this.watchdogIdleHardSeconds,
    required this.parallelInstallWaitMaxSeconds,
  });

  final IosNativeDepTier tier;
  final int? lastSuccessWallSeconds;
  final int extensionTargetCount;
  final Duration terminalAppWaitBudget;
  final int watchdogIdleNoCpuSeconds;
  final int watchdogIdleHardSeconds;
  final int parallelInstallWaitMaxSeconds;

  String terminalBudgetLogLineKo() {
    final String tierKo = switch (tier) {
      IosNativeDepTier.heavy => '대형 네이티브(Firebase·gRPC 등)',
      IosNativeDepTier.medium => '중간 네이티브',
      IosNativeDepTier.light => '가벼운 네이티브',
    };
    final String extBit = extensionTargetCount > 0
        ? ' · appex $extensionTargetCount개'
        : '';
    final String histBit = lastSuccessWallSeconds != null
        ? ' · 직전 성공 ${IosDeviceRebuildHistory.formatDurationKo(lastSuccessWallSeconds!)}'
        : '';
    final int watchMin = terminalAppWaitBudget.inMinutes;
    final int idleMin = (watchdogIdleNoCpuSeconds / 60).round();
    return '▌ Delete Fix · **긴 빌드 예산** — $tierKo$extBit$histBit · '
        '앱 대기 **${watchMin}분**(진행 중이면 15분씩 연장) · '
        'Terminal watchdog 무출력 **${idleMin}분**까지 허용';
  }

  Map<String, dynamic> toMetaJson() => <String, dynamic>{
        'nativeTier': tier.name,
        'extensionTargetCount': extensionTargetCount,
        'lastSuccessWallSeconds': lastSuccessWallSeconds,
        'terminalAppWaitBudgetSeconds': terminalAppWaitBudget.inSeconds,
        'watchdogIdleNoCpuSeconds': watchdogIdleNoCpuSeconds,
        'watchdogIdleHardSeconds': watchdogIdleHardSeconds,
      };
}
