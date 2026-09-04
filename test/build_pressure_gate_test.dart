import 'package:app_delete_assistant/desktop/build_pressure_gate.dart';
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
