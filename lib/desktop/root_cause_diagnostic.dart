import 'dart:async';
import 'dart:io';

import 'ios_project_path_risk.dart';
import 'job_tracer.dart';
import 'silent_log.dart';
import 'system_pressure_probe.dart';

/// Boot-time classifier — given that the previous run died uncleanly during
/// `ios_rebuild`, answer the question "what killed it?" with a concrete root
/// cause that can be displayed to the user *and* pasted into an AI for help.
class RootCauseDiagnostic {
  RootCauseDiagnostic._();

  /// Run the full diagnostic. Cheap — bounded I/O, bounded subprocesses.
  static Future<RootCauseReport> analyze({
    required Map<String, dynamic>? crashSession,
  }) async {
    final List<String> traceTail = await JobTracer.readTail(n: 60);
    final List<String> jetsamLines = await _readJetsamLogTail();
    final SystemPressureSnapshot now =
        await SystemPressureProbe.sample();
    final List<TracePoint> parsed = _parseTraceTail(traceTail);

    final TracePoint? leadingPoint =
        parsed.isEmpty ? null : parsed.last;
    final bool jetsamHit = jetsamLines.any(_lineMentionsDeleteFix);

    final String? projectPath =
        crashSession?['activeProjectPath'] as String?;
    final RootCauseKind kind = _classify(
      crashSession: crashSession,
      projectPath: projectPath,
      now: now,
      leadingPoint: leadingPoint,
      jetsamHit: jetsamHit,
    );

    final String summary = _summary(
      kind: kind,
      now: now,
      leadingPoint: leadingPoint,
      jetsamHit: jetsamHit,
    );

    final List<RemediationAction> remediations = _remediations(kind, now);

    final RootCauseReport report = RootCauseReport(
      kind: kind,
      summaryKo: summary,
      currentState: now,
      leadingTracePoint: leadingPoint,
      jetsamMatched: jetsamHit,
      jetsamLines: jetsamLines.take(8).toList(),
      remediations: remediations,
      generatedAt: DateTime.now(),
    );

    await SilentLog.info(
      'root_cause_diagnostic',
      'kind=${kind.id} ram_free=${now.freeRamMb} press=${now.memPressureLevel?.label} '
          'jetsam=$jetsamHit',
    );
    return report;
  }

  // ─── classification ──────────────────────────────────────────────────────

  static RootCauseKind _classify({
    required Map<String, dynamic>? crashSession,
    required String? projectPath,
    required SystemPressureSnapshot now,
    required TracePoint? leadingPoint,
    required bool jetsamHit,
  }) {
    final String? phase = crashSession?['phase'] as String?;
    final bool iosBuild = phase == 'ios_rebuild' ||
        phase == 'ios_build' ||
        phase == 'ios_terminal' ||
        phase == 'android_apk' ||
        phase == 'android_terminal';
    final bool commaPath = projectPath != null &&
        IosProjectPathRisk.hasComma(projectPath);

    if (jetsamHit) return RootCauseKind.macOsJetsam;
    if (leadingPoint != null) {
      if ((leadingPoint.freeRamMb ?? double.infinity) < 800) {
        return RootCauseKind.lowFreeRamAtCrash;
      }
      if (leadingPoint.memPressure == 'critical' ||
          leadingPoint.memPressure == 'warn') {
        return RootCauseKind.memoryPressureAtCrash;
      }
      if ((leadingPoint.freeDiskGb ?? double.infinity) < 3) {
        return RootCauseKind.diskFullAtCrash;
      }
    }
    if (now.memPressureLevel == MemoryPressureLevel.critical) {
      return RootCauseKind.memoryPressureNow;
    }
    if ((now.freeRamMb ?? double.infinity) < 800) {
      return RootCauseKind.lowFreeRamNow;
    }
    if ((now.freeDiskGb ?? double.infinity) < 3) {
      return RootCauseKind.diskFullNow;
    }
    if (commaPath && iosBuild) {
      if (leadingPoint != null && (leadingPoint.swapMb ?? 0) > 3500) {
        return RootCauseKind.commaPathHighSwapBuildKill;
      }
      return RootCauseKind.commaPathBuildKillRisk;
    }
    if (iosBuild) {
      return RootCauseKind.killedDuringBuildUnknown;
    }
    return RootCauseKind.unknown;
  }

  static String _summary({
    required RootCauseKind kind,
    required SystemPressureSnapshot now,
    required TracePoint? leadingPoint,
    required bool jetsamHit,
  }) {
    final StringBuffer b = StringBuffer();
    b.writeln(kind.koHeadline);
    if (leadingPoint != null) {
      b.writeln(
        '• 죽기 직전 트레이스: 여유 RAM ${_fmtMb(leadingPoint.freeRamMb)} '
        '· 스왑 ${_fmtMb(leadingPoint.swapMb)} '
        '· 압력 ${leadingPoint.memPressure ?? "?"}',
      );
      if (leadingPoint.top1 != null) {
        b.writeln(
          '• 그 순간 RAM 최다 사용: ${leadingPoint.top1} '
          '(${_fmtMb(leadingPoint.top1Mb)})',
        );
      }
    }
    if (jetsamHit) {
      b.writeln(
        '• macOS jetsam 로그에서 Delete Fix가 메모리 부족으로 종료된 흔적을 찾았어요.',
      );
    }
    b.writeln('• 현재 상태: ${now.oneLine()}');
    return b.toString().trimRight();
  }

  static List<RemediationAction> _remediations(
    RootCauseKind kind,
    SystemPressureSnapshot now,
  ) {
    switch (kind) {
      case RootCauseKind.macOsJetsam:
      case RootCauseKind.lowFreeRamAtCrash:
      case RootCauseKind.lowFreeRamNow:
      case RootCauseKind.memoryPressureAtCrash:
      case RootCauseKind.memoryPressureNow:
        return <RemediationAction>[
          const RemediationAction(
            koLabel: 'RAM을 차지하는 다른 앱(Chrome 등)을 닫고 다시 시도',
            kind: RemediationKind.userAction,
          ),
          const RemediationAction(
            koLabel: 'iPhone 재설치를 한 번에 하나만 — 다른 빌드가 끝난 뒤 재시도',
            kind: RemediationKind.userAction,
          ),
          const RemediationAction(
            koLabel: '시스템 메모리 압력이 「정상」으로 떨어지면 「재시도」 활성화',
            kind: RemediationKind.gatedResume,
          ),
        ];
      case RootCauseKind.diskFullAtCrash:
      case RootCauseKind.diskFullNow:
        return <RemediationAction>[
          const RemediationAction(
            koLabel: '디스크 정리 — 「Mac 저장공간 정리」 시트 열기',
            kind: RemediationKind.openDiskCleanup,
          ),
          const RemediationAction(
            koLabel: '빌드 캐시 정리: 프로젝트 폴더에서 flutter clean',
            kind: RemediationKind.userAction,
          ),
        ];
      case RootCauseKind.commaPathBuildKillRisk:
      case RootCauseKind.commaPathHighSwapBuildKill:
        return <RemediationAction>[
          const RemediationAction(
            koLabel: 'Delete Fix 자동 완화 적용 (미러 빌드·메모리 절약·CoreDevice 대기)',
            kind: RemediationKind.applyCommaPathMitigations,
          ),
          const RemediationAction(
            koLabel: '다른 「재설치」 작업을 모두 취소한 뒤 이 프로젝트만 다시 시도',
            kind: RemediationKind.userAction,
          ),
          const RemediationAction(
            koLabel: '장기적으로: 프로젝트를 쉼표 없는 경로로 옮기면 가장 안정적',
            kind: RemediationKind.userAction,
          ),
        ];
      case RootCauseKind.killedDuringBuildUnknown:
      case RootCauseKind.unknown:
        return <RemediationAction>[
          const RemediationAction(
            koLabel: '진단 번들을 복사해서 AI에 붙여넣고 분석 요청',
            kind: RemediationKind.copyDiagnosticToClipboard,
          ),
          const RemediationAction(
            koLabel: 'Delete Fix 자동 완화 적용 (재설치 안정화)',
            kind: RemediationKind.applyCommaPathMitigations,
          ),
        ];
    }
  }

  // ─── jetsam log ──────────────────────────────────────────────────────────

  static Future<List<String>> _readJetsamLogTail() async {
    try {
      final ProcessResult r = await Process.run(
        'log',
        const <String>[
          'show',
          '--last',
          '1h',
          '--predicate',
          'subsystem == "com.apple.kernel" AND eventMessage CONTAINS "memorystatus" '
              'OR eventMessage CONTAINS "jetsam"',
          '--style',
          'compact',
        ],
      ).timeout(const Duration(seconds: 8));
      if (r.exitCode != 0) return const <String>[];
      final List<String> lines = r.stdout.toString().split('\n');
      return lines.where((String l) => l.trim().isNotEmpty).take(40).toList();
    } catch (_) {
      return const <String>[];
    }
  }

  static bool _lineMentionsDeleteFix(String line) {
    final String l = line.toLowerCase();
    return l.contains('delete fix') ||
        l.contains('deletefix') ||
        l.contains('app_delete_assistant') ||
        l.contains('com.deletefix') ||
        l.contains('com.example.app_delete_assistant');
  }

  // ─── trace parse ─────────────────────────────────────────────────────────

  static List<TracePoint> _parseTraceTail(List<String> tail) {
    final List<TracePoint> out = <TracePoint>[];
    for (final String l in tail) {
      if (l.startsWith('#')) continue;
      if (l.startsWith('when,')) continue; // header
      final List<String> parts = l.split(',');
      if (parts.length < 9) continue;
      final DateTime? when = DateTime.tryParse(parts[0]);
      if (when == null) continue;
      out.add(TracePoint(
        when: when,
        freeRamMb: double.tryParse(parts[1]),
        swapMb: double.tryParse(parts[5]),
        memPressure: parts.length > 7 ? parts[7] : null,
        freeDiskGb: parts.length > 8 ? double.tryParse(parts[8]) : null,
        top1: parts.length > 9 && parts[9].isNotEmpty ? parts[9] : null,
        top1Mb: parts.length > 10 ? double.tryParse(parts[10]) : null,
      ));
    }
    return out;
  }
}

class TracePoint {
  TracePoint({
    required this.when,
    this.freeRamMb,
    this.swapMb,
    this.memPressure,
    this.freeDiskGb,
    this.top1,
    this.top1Mb,
  });
  final DateTime when;
  final double? freeRamMb;
  final double? swapMb;
  final String? memPressure;
  final double? freeDiskGb;
  final String? top1;
  final double? top1Mb;
}

enum RootCauseKind {
  macOsJetsam('macos_jetsam', '원인: macOS 메모리 부족 종료 (jetsam) — Mac이 RAM 회수를 위해 Delete Fix를 강제 종료했어요.'),
  lowFreeRamAtCrash('low_free_ram_at_crash', '원인: 종료 직전 여유 RAM이 매우 적었어요 (메모리 압력 추정).'),
  memoryPressureAtCrash('mem_pressure_at_crash', '원인: 종료 직전 macOS 메모리 압력 경고/심각.'),
  diskFullAtCrash('disk_full_at_crash', '원인: 종료 직전 디스크 여유 공간 부족.'),
  lowFreeRamNow('low_free_ram_now', '원인 추정: 지금도 여유 RAM이 부족합니다.'),
  memoryPressureNow('mem_pressure_now', '원인 추정: 지금 메모리 압력이 높습니다.'),
  diskFullNow('disk_full_now', '원인 추정: 디스크 여유 공간 부족.'),
  commaPathBuildKillRisk(
    'comma_path_build_kill',
    '원인: 프로젝트 경로에 **쉼표(,)** 가 있어 Xcode/Flutter define·미러 rsync·'
        'CoreDevice가 겹치며 Delete Fix가 빌드 직후 꺼진 것으로 보입니다.',
  ),
  commaPathHighSwapBuildKill(
    'comma_path_high_swap',
    '원인: **쉼표 경로** + 큰 **스왑 사용** — RAM은 넉넉해 보여도 빌드 순간에 '
        'Mac이 Delete Fix를 종료했을 수 있어요.',
  ),
  killedDuringBuildUnknown(
      'killed_during_build_unknown',
      '원인 미확정: 빌드 도중 종료됐지만 자원 지표는 정상으로 보입니다.'),
  unknown('unknown', '원인 미확정.');

  const RootCauseKind(this.id, this.koHeadline);
  final String id;
  final String koHeadline;
}

enum RemediationKind {
  userAction,
  openDiskCleanup,
  copyDiagnosticToClipboard,
  gatedResume,
  applyCommaPathMitigations,
}

class RemediationAction {
  const RemediationAction({required this.koLabel, required this.kind});
  final String koLabel;
  final RemediationKind kind;
}

class RootCauseReport {
  const RootCauseReport({
    required this.kind,
    required this.summaryKo,
    required this.currentState,
    required this.leadingTracePoint,
    required this.jetsamMatched,
    required this.jetsamLines,
    required this.remediations,
    required this.generatedAt,
  });

  final RootCauseKind kind;
  final String summaryKo;
  final SystemPressureSnapshot currentState;
  final TracePoint? leadingTracePoint;
  final bool jetsamMatched;
  final List<String> jetsamLines;
  final List<RemediationAction> remediations;
  final DateTime generatedAt;

  /// True iff a one-tap Resume is *safe* right now (no current pressure).
  bool get safeForOneTapResume {
    if (kind == RootCauseKind.diskFullNow ||
        kind == RootCauseKind.diskFullAtCrash) {
      return (currentState.freeDiskGb ?? 0) >= 4;
    }
    if (currentState.memPressureLevel == MemoryPressureLevel.critical) {
      return false;
    }
    if (currentState.memPressureLevel == MemoryPressureLevel.warn &&
        (currentState.freeRamMb ?? double.infinity) < 1500) {
      return false;
    }
    if ((currentState.freeRamMb ?? double.infinity) < 1000) return false;
    return true;
  }

  /// AI-ready, single-string report — feed straight into a chat.
  String buildAiBundle({String? deleteFixBuildLabel, List<String>? lastJobLogTail}) {
    final StringBuffer b = StringBuffer();
    b.writeln('=== Delete Fix 자동 진단 (root_cause=${kind.id}) ===');
    b.writeln('생성: ${generatedAt.toIso8601String()}');
    if (deleteFixBuildLabel != null) b.writeln('Delete Fix: $deleteFixBuildLabel');
    b.writeln();
    b.writeln('## 한 줄');
    b.writeln(kind.koHeadline);
    b.writeln();
    b.writeln('## 요약');
    b.writeln(summaryKo);
    b.writeln();
    b.writeln('## 현재 시스템 상태');
    b.writeln(currentState.humanSummaryKo());
    if (leadingTracePoint != null) {
      final TracePoint lp = leadingTracePoint!;
      b.writeln();
      b.writeln('## 죽기 직전 트레이스 (마지막 샘플)');
      b.writeln('- 시각: ${lp.when.toIso8601String()}');
      b.writeln('- 여유 RAM: ${_fmtMb(lp.freeRamMb)}');
      b.writeln('- 스왑: ${_fmtMb(lp.swapMb)}');
      b.writeln('- 메모리 압력: ${lp.memPressure ?? "?"}');
      if (lp.top1 != null) {
        b.writeln('- 최다 사용: ${lp.top1} (${_fmtMb(lp.top1Mb)})');
      }
    }
    if (jetsamLines.isNotEmpty) {
      b.writeln();
      b.writeln('## macOS 메모리 종료 로그 (마지막 1시간)');
      for (final String l in jetsamLines) {
        b.writeln('  $l');
      }
    }
    if (lastJobLogTail != null && lastJobLogTail.isNotEmpty) {
      b.writeln();
      b.writeln('## 마지막 작업 로그 꼬리');
      for (final String l in lastJobLogTail.take(40)) {
        b.writeln('  $l');
      }
    }
    if (remediations.isNotEmpty) {
      b.writeln();
      b.writeln('## 권장 조치');
      for (final RemediationAction r in remediations) {
        b.writeln('  - ${r.koLabel}');
      }
    }
    b.writeln();
    b.writeln('## 안전 재개 (one-tap)?');
    b.writeln(safeForOneTapResume ? '예 (현재 자원 여유 충분)' : '아니오 (지표가 임계 이하)');
    return b.toString();
  }
}

String _fmtMb(double? mb) {
  if (mb == null) return '?';
  if (mb < 1024) return '${mb.toStringAsFixed(0)} MB';
  return '${(mb / 1024).toStringAsFixed(1)} GB';
}
