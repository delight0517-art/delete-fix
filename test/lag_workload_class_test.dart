import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/lag_workload_class.dart';

void main() {
  test('ActiveLagOperation remainingPercent from progress', () {
    final ActiveLagOperation op = ActiveLagOperation(
      id: 't',
      titleKo: '재설치',
      detailKo: 'Xcode 컴파일',
      workloadClass: LagWorkloadClass.expectedHeavy,
      startedAt: DateTime.now().subtract(const Duration(minutes: 2)),
      progress: 0.35,
      platformHint: 'ios',
    );
    expect(op.donePercent, 35);
    expect(op.remainingPercent, 65);
    expect(op.elapsed.inMinutes, greaterThanOrEqualTo(2));
  });

  test('LagEpisode marks legitimate heavy work', () {
    final LagEpisode ep = LagEpisode(
      id: 'e1',
      startedAt: DateTime.now(),
      trigger: 'expected_heavy_work',
      classification: LagWorkloadClass.expectedHeavy,
    );
    expect(ep.isLegitimateHeavy, isTrue);
    expect(ep.isOpen, isTrue);
  });

  test('maintenance workload is not legitimate heavy', () {
    final LagEpisode ep = LagEpisode(
      id: 'e2',
      startedAt: DateTime.now(),
      trigger: 'frame_gap_1200ms',
      classification: LagWorkloadClass.maintenance,
    );
    expect(ep.isLegitimateHeavy, isFalse);
  });
}
