import 'package:app_delete_assistant/desktop/ios_build_duration_budget.dart';
import 'package:app_delete_assistant/desktop/ios_native_dep_tier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('heavy tier with extensions gets longer app watch timeout', () {
    final Duration d = IosBuildDurationBudget.terminalAppWaitBudget(
      tier: IosNativeDepTier.heavy,
      lastSuccessWallSeconds: null,
      extensionTargetCount: 3,
    );
    expect(d.inMinutes, greaterThanOrEqualTo(105));
  });

  test('watchdog idle scales with last success', () {
    expect(
      IosBuildDurationBudget.watchdogIdleNoCpuSeconds(
        tier: IosNativeDepTier.heavy,
        lastSuccessWallSeconds: 1200,
        extensionTargetCount: 0,
      ),
      greaterThanOrEqualTo(540),
    );
  });

  test('parallel install wait is longer for heavy tier', () {
    expect(
      IosBuildDurationBudget.parallelInstallWaitMaxSeconds(
        IosNativeDepTier.heavy,
      ),
      360,
    );
  });

  test('budget log line mentions tier', () {
    final IosBuildDurationBudgetSnapshot snap =
        IosBuildDurationBudgetSnapshot(
      tier: IosNativeDepTier.heavy,
      lastSuccessWallSeconds: 90,
      extensionTargetCount: 2,
      terminalAppWaitBudget: const Duration(minutes: 90),
      watchdogIdleNoCpuSeconds: 1800,
      watchdogIdleHardSeconds: 5400,
      parallelInstallWaitMaxSeconds: 360,
    );
    expect(snap.terminalBudgetLogLineKo(), contains('긴 빌드 예산'));
    expect(snap.terminalBudgetLogLineKo(), contains('appex 2개'));
  });
}
