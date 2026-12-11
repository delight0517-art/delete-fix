import 'dart:io';

import '../ai/ai_diag_log.dart';
import '../ai/ai_models.dart';
import '../ai/ai_storage_service.dart';
import 'agent_live_context.dart';
import 'app_build_identity.dart';
import 'crash_session_tracker.dart';
import 'diagnostic_classifier.dart';
import 'failure_log_store.dart';
import 'job_log_persistence.dart';
import 'job_tracer.dart';
import 'jobs.dart';
import 'lag_event_store.dart';
import 'lag_operation_tracker.dart';
import 'root_cause_diagnostic.dart';
import 'silent_log.dart';
import 'ui_responsiveness_monitor.dart';

/// Rich clipboard payload for agents: open failures + log tails + AI summary.
class AgentDiagnosticBundle {
  AgentDiagnosticBundle._();

  static Future<String> buildClipboardBundle({
    bool includeResolvedAndStale = false,
    int errorsLogTailLines = 90,
    int aiLogTailLines = 60,
    int maxChatSessions = 8,
    int maxMessageChars = 500,
    int maxJobs = 14,
    int jobLogTailLines = 45,
  }) async {
    final String failuresBundle = FailureLogStore.instance
        .buildAgentBundle(includeResolvedAndStale: includeResolvedAndStale);
    final String errorsTail =
        await _readTailLines(SilentLog.logFilePath, errorsLogTailLines);
    final String aiTail =
        await _readTailLines(AiDiagLog.logFilePath, aiLogTailLines);
    final String activeJob =
        (await JobLogPersistence.readTail(maxLines: jobLogTailLines)).join('\n');
    final String liveContext = await AgentLiveContext.readGlobalMarkdown();
    final String jobsSection =
        _recentJobsSection(maxJobs: maxJobs, logTailLines: jobLogTailLines);

    final DiagnosticReport diagnosis =
        await DiagnosticClassifier.analyzeFromLiveSources(
      errorsLogTail: errorsTail,
      activeJobLog: activeJob,
      failuresBundle: failuresBundle,
      recentJobsSection: jobsSection,
      aiLogTail: aiTail,
      sessionState: await CrashSessionTracker.instance.readCurrentSession(),
      pendingCrash: CrashSessionTracker.instance.pendingCrashReport,
      openFailureCount: FailureLogStore.instance.openCount,
    );

    final Map<String, dynamic>? pendingCrash =
        CrashSessionTracker.instance.pendingCrashReport;
    String rootCauseSection = '';
    String traceSection = '';
    if (pendingCrash != null) {
      try {
        final RootCauseReport rc =
            await RootCauseDiagnostic.analyze(crashSession: pendingCrash);
        final List<String> traceTail = await JobTracer.readTail(n: 40);
        rootCauseSection = rc.buildAiBundle(
          deleteFixBuildLabel: AppBuildIdentity.instance.versionPlusBuild,
          lastJobLogTail: activeJob.isEmpty ? null : activeJob.split('\n'),
        );
        if (traceTail.isNotEmpty) {
          traceSection = '=== job_trace.csv (tail — 자원 사용 추이) ===\n'
              'path: ${JobTracer.tracePath}\n'
              '${traceTail.join('\n')}\n';
        }
      } catch (_) {
        rootCauseSection = '';
      }
    }

    final StringBuffer buf = StringBuffer();
    if (rootCauseSection.isNotEmpty) {
      buf.writeln(rootCauseSection);
      buf.writeln();
    }
    buf.write(DiagnosticClassifier.formatReportForClipboard(diagnosis));
    buf.writeln('=== Delete Fix — 이 클립보드에 뭐가 들어 있나요? (유저용) ===');
    buf.writeln(
      '아래 순서: (0) **루트 원인** (있으면 맨 위) → (0b) **라이브 컨텍스트** → (1) 자동 분류 → (2) 실패 기록 '
      '→ (3) errors.log → (4) ai.log → (5) AI 대화 → (6) 작업 로그 → (7) 자원 추적.',
    );
    buf.writeln(
      '미해결 실패가 0건이어도 (3)~(7)은 남아 있으면 원인 추적에 도움이 됩니다.',
    );
    buf.writeln();
    if (liveContext.trim().isNotEmpty) {
      buf.writeln('=== agent_live_context.md (Cursor가 읽는 라이브 상태) ===');
      buf.writeln('path: ${AgentLiveContext.globalMarkdownPath}');
      buf.writeln(liveContext);
      buf.writeln();
    }
    buf.writeln(failuresBundle);
    if (traceSection.isNotEmpty) {
      buf.writeln();
      buf.writeln(traceSection);
    }
    buf.writeln();
    buf.writeln('=== errors.log (tail, same folder as internal log) ===');
    buf.writeln('path: ${SilentLog.logFilePath}');
    buf.writeln(errorsTail);
    buf.writeln();
    buf.writeln('=== ai.log (tail — API 호출 메타, 키/본문 없음) ===');
    buf.writeln('path: ${AiDiagLog.logFilePath}');
    buf.writeln(aiTail);
    buf.writeln();
    buf.writeln('=== AI 저장 대화 요약 (기기 로컬, 약 30일) ===');
    buf.writeln(await _buildChatSummary(
      maxSessions: maxChatSessions,
      maxMessageChars: maxMessageChars,
    ));
    buf.writeln();
    buf.writeln('=== 최근 작업 (설치·빌드 등 — 앱 안 작업 창과 동일) ===');
    buf.writeln(jobsSection);
    buf.writeln();
    buf.writeln(
      await LagEventStore.buildClipboardReport(
        openEpisode: UiResponsivenessMonitor.instance.openEpisode,
        activeOps: LagOperationTracker.instance.activeOperations,
      ),
    );
    return buf.toString();
  }

  static String _recentJobsSection({
    required int maxJobs,
    required int logTailLines,
  }) {
    final List<Job> jobs = JobController.instance.jobs;
    if (jobs.isEmpty) {
      return '(아직 이 세션에서 돌린 작업이 없어요. 설치·빌드를 한 번 실행하면 여기에 쌓입니다.)\n';
    }
    final StringBuffer b = StringBuffer();
    final int n = jobs.length > maxJobs ? maxJobs : jobs.length;
    for (var i = 0; i < n; i++) {
      final Job j = jobs[i];
      b.writeln('--- job ${i + 1} ---');
      b.writeln('title: ${j.title}');
      b.writeln('subtitle: ${j.subtitle}');
      b.writeln('status: ${j.status}  started: ${j.startedAt.toIso8601String()}');
      if (j.finishedAt != null) {
        b.writeln('finished: ${j.finishedAt!.toIso8601String()}');
      }
      b.writeln('linesSeen: ${j.linesSeen}');
      b.writeln();
      final List<String> tail = j.log.length <= logTailLines
          ? List<String>.from(j.log)
          : j.log.sublist(j.log.length - logTailLines);
      b.writeln(tail.join('\n'));
      b.writeln();
      b.writeln();
    }
    if (jobs.length > maxJobs) {
      b.writeln('… ${jobs.length - maxJobs} older jobs omitted\n');
    }
    return b.toString();
  }

  static Future<String> _readTailLines(String path, int maxLines) async {
    if (maxLines <= 0) return '(skipped)\n';
    try {
      final File f = File(path);
      if (!await f.exists()) {
        return '(file missing yet — 아직 이 종류의 로그가 없습니다)\n';
      }
      final List<String> lines = await f.readAsLines();
      if (lines.isEmpty) {
        return '(empty)\n';
      }
      final int from = lines.length <= maxLines ? 0 : lines.length - maxLines;
      return lines.sublist(from).join('\n');
    } catch (e) {
      return '(read error: $e)\n';
    }
  }

  static Future<String> _buildChatSummary({
    required int maxSessions,
    required int maxMessageChars,
  }) async {
    try {
      final List<ChatHistoryEntry> all =
          await AiStorageService.instance.loadChatHistory();
      if (all.isEmpty) {
        return '(저장된 AI 대화 없음)\n';
      }
      final StringBuffer b = StringBuffer();
      final int n = all.length > maxSessions ? maxSessions : all.length;
      for (var i = 0; i < n; i++) {
        final ChatHistoryEntry e = all[i];
        b.writeln('--- session ${i + 1} ---');
        b.writeln('title: ${e.promptTitle}');
        b.writeln('model: ${e.modelId}  updated: ${e.updatedAtIso}');
        if (e.categoryLabel != null && e.categoryLabel!.isNotEmpty) {
          b.writeln('project: ${e.categoryLabel}');
        }
        b.writeln('costUsd: ${e.totalCostUsd.toStringAsFixed(4)}  msgs: ${e.messages.length}');
        for (final ChatHistoryMessage m in e.messages) {
          String c = m.content.replaceAll('\r\n', '\n').trim();
          if (c.length > maxMessageChars) {
            c = '${c.substring(0, maxMessageChars)}…';
          }
          b.writeln('[${m.role}] ${m.timeIso}');
          b.writeln(c);
          b.writeln();
        }
        b.writeln();
      }
      if (all.length > maxSessions) {
        b.writeln('… ${all.length - maxSessions} older sessions omitted\n');
      }
      return b.toString();
    } catch (e) {
      return '(AI history read error: $e)\n';
    }
  }
}
