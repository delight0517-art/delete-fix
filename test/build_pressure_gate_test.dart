import 'package:app_delete_assistant/desktop/build_pressure_gate.dart';
import 'package:app_delete_assistant/desktop/mac_disk_space_recovery.dart';
import 'package:app_delete_assistant/desktop/system_pressure_probe.dart';
import 'package:flutter_test/flutter_test.dart';

SystemPressureSnapshot _snap({
  double? freeRamMb,
  double? swapUsedMb,
  MemoryPressureLevel? memPressureLevel,
}) {
  return SystemPressureSnapshot(
    sampledAt: DateTime.now(),
    freeRamMb: freeRamMb,
    activeRamMb: null,
    wiredRamMb: null,
    compressorRamMb: null,
    swapUsedMb: swapUsedMb,
    pageoutsPerSec: null,
    memPressureLevel: memPressureLevel,
    freeDiskGb: 20,
    totalDiskGb: 500,
    topHogs: const <ProcessHog>[],
    buildProcesses: const <BuildProc>[],
  );
}

void main() {
  test('disk gate budgets the operation and preserves post-operation space', () {
    expect(
      MacDiskSpaceRecovery.hasDiskBudget(
        freeGb: 53,
        estimatedOperationGb: 10,
      ),
      isTrue,
    );
    expect(
      MacDiskSpaceRecovery.hasDiskBudget(
        freeGb: 60,
        estimatedOperationGb: 47,
      ),
      isFalse,
    );
    expect(
      MacDiskSpaceRecovery.hasDiskBudget(
        freeGb: 68,
        estimatedOperationGb: 47,
      ),
      isTrue,
    );
  });

  test('parses memory_pressure quick output as available memory', () {
    final parsed = SystemPressureProbe.parseMemoryPressureForTest(
      'The system has 17179869184 (1048576 pages with a page size of 16384).\n'
      'System-wide memory free percentage: 47%',
    );
    expect(parsed?.level, MemoryPressureLevel.normal);
    expect(parsed?.availableMb, closeTo(7700.48, 1));
  });

  test(
    'normal OS pressure is not blocked by vm_stat empty pages or old swap',
    () {
      final SystemPressureSnapshot snapshot = _snap(
        freeRamMb: 7680,
        swapUsedMb: 9700,
        memPressureLevel: MemoryPressureLevel.normal,
      );
      expect(snapshot.likelyToKillIosBuild, isFalse);
      expect(snapshot.shouldPromptUserBeforeHeavyIosBuild, isFalse);
      expect(
        BuildPressureGate.classifyForTest(snapshot),
        BuildPressureVerdictLevel.ok,
      );
    },
  );

  test('blocks jetsam-like 62 MB free + 21 GB swap', () {
    expect(
      BuildPressureGate.classifyForTest(
        _snap(freeRamMb: 62, swapUsedMb: 21000),
      ),
      BuildPressureVerdictLevel.block,
    );
  });

  test('blocks critical pressure under 500 MB free', () {
    expect(
      BuildPressureGate.classifyForTest(
        _snap(
          freeRamMb: 400,
          swapUsedMb: 2000,
          memPressureLevel: MemoryPressureLevel.critical,
        ),
      ),
      BuildPressureVerdictLevel.block,
    );
  });

  test('ok when plenty of RAM', () {
    expect(
      BuildPressureGate.classifyForTest(
        _snap(freeRamMb: 4000, swapUsedMb: 500),
      ),
      BuildPressureVerdictLevel.ok,
    );
  });

  test('caution under 900 MB free', () {
    expect(
      BuildPressureGate.classifyForTest(
        _snap(freeRamMb: 800, swapUsedMb: 3000),
      ),
      BuildPressureVerdictLevel.caution,
    );
  });

  test('4.4 GB free + 13 GB swap is caution (Terminal still allowed)', () {
    expect(
      BuildPressureGate.classifyForTest(
        _snap(freeRamMb: 4467, swapUsedMb: 13069),
      ),
      BuildPressureVerdictLevel.caution,
    );
  });
}
