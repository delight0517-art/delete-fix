import 'package:app_delete_assistant/desktop/build_pressure_gate.dart';
import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/system_pressure_probe.dart';
import 'package:app_delete_assistant/desktop/terminal_ram_gate.dart';
import 'package:flutter_test/flutter_test.dart';

SystemPressureSnapshot _snap({double? freeRamMb, double? swapUsedMb}) {
  return SystemPressureSnapshot(
    sampledAt: DateTime.now(),
    freeRamMb: freeRamMb,
    activeRamMb: null,
    wiredRamMb: null,
    compressorRamMb: null,
    swapUsedMb: swapUsedMb,
    pageoutsPerSec: null,
    memPressureLevel: null,
    freeDiskGb: 20,
    totalDiskGb: 500,
    topHogs: const <ProcessHog>[],
    buildProcesses: const <BuildProc>[],
  );
}

void main() {
  test('readyToOpenTerminal false at 82 MB + heavy swap', () {
    expect(
      TerminalRamGate.readyToOpenTerminal(
        _snap(freeRamMb: 82, swapUsedMb: 25874),
      ),
      isFalse,
    );
    expect(
      BuildPressureGate.levelForSnapshot(
        _snap(freeRamMb: 82, swapUsedMb: 25874),
      ),
      BuildPressureVerdictLevel.block,
    );
  });

  test('readyToOpenTerminal true at 2 GB free', () {
    expect(
      TerminalRamGate.readyToOpenTerminal(
        _snap(freeRamMb: 2000, swapUsedMb: 500),
      ),
      isTrue,
    );
  });

  test('failureLogLooksLikeTerminalRamWaitBeforeOpen', () {
    expect(
      failureLogLooksLikeTerminalRamWaitBeforeOpen(
        '▌ RAM 부족 — **Terminal을 열기 전** 메모리가 나올 때까지 대기합니다.',
      ),
      isTrue,
    );
  });
}
