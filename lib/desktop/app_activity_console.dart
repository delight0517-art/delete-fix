import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_build_identity.dart';
import 'crash_session_tracker.dart';
import 'diagnostic_classifier.dart';
import 'failure_log_store.dart';
import 'job_log_persistence.dart';
import 'jobs.dart';
import 'lag_event_store.dart';
import 'lag_operation_tracker.dart';
import 'silent_log.dart';
import 'ui_responsiveness_monitor.dart';

/// Live trail of what Delete Fix is doing — shown in the in-app console sheet.
class AppActivityConsole extends ChangeNotifier {
  AppActivityConsole._();
  static final AppActivityConsole instance = AppActivityConsole._();

  static const int _maxFeedLines = 800;
  final List<String> _liveFeed = <String>[];
  int _childLinesSkipped = 0;

  List<String> get liveFeed => List.unmodifiable(_liveFeed);

  void log(String message, {String tag = 'app'}) {
    _push('${_ts()} $tag · $message');
  }

  /// Job stdout/stderr — throttles noisy child streams.
  void logJobOutput(String line, {bool fromChild = false}) {
    if (fromChild) {
      final String t = line.trim();
      final bool interesting = t.contains('▶') ||
          t.contains('▌') ||
          t.contains('✓') ||
          t.contains('✗') ||
          t.contains('error') ||
          t.contains('Error') ||
          t.contains('FAILED') ||
          t.contains('Building') ||
          t.contains('Built ') ||
          t.contains('Resolving dependencies');
      if (!interesting) {
        _childLinesSkipped++;
        if (_childLinesSkipped % 40 != 0) return;
      }
    } else {
      _childLinesSkipped = 0;
    }
    final String oneLine =
        line.replaceAll('\n', ' ').trim();
    if (oneLine.isEmpty) return;
    _push('${_ts()} job · $oneLine');
  }

  void _push(String line) {
    _liveFeed.add(line);
    if (_liveFeed.length > _maxFeedLines) {
      _liveFeed.removeRange(0, _liveFeed.length - _maxFeedLines);
    }
    notifyListeners();
  }

  static String _ts() {
    final DateTime n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '[${two(n.hour)}:${two(n.minute)}:${two(n.second)}]';
  }

  /// Status card + feeds for the console UI and clipboard.
  Future<String> buildFullSnapshot({
    int logTailLines = 120,
    bool includeLagReport = false,
  }) async {
    await AppBuildIdentity.instance.ensureLoaded();
    final String errorsTail =
        await _readFileTail(SilentLog.logFilePath, logTailLines);
    final List<String> activeJobLines =
        await JobLogPersistence.readTail(maxLines: logTailLines);
    final String activeJob = activeJobLines.join('\n');
    final String jobsSection = _jobsSectionForDiagnosis();

    final DiagnosticReport diagnosis =
        await DiagnosticClassifier.analyzeFromLiveSources(
      errorsLogTail: errorsTail,
      activeJobLog: activeJob,
      failuresBundle: '',
      recentJobsSection: jobsSection,
      sessionState: await CrashSessionTracker.instance.readCurrentSession(),
      pendingCrash: CrashSessionTracker.instance.pendingCrashReport,
      openFailureCount: FailureLogStore.instance.openCount,
    );

    final StringBuffer buf = StringBuffer();
    buf.write(DiagnosticClassifier.formatReportForClipboard(diagnosis));
    buf.writeln('=== Delete Fix · 앱 콘솔 ===');
    buf.writeln(AppBuildIdentity.instance.uiStamp);
    buf.writeln('generated: ${DateTime.now().toIso8601String()}');
    buf.writeln();

    final Map<String, dynamic>? session =
        await CrashSessionTracker.instance.readCurrentSession();
    buf.writeln('--- 지금 상태 (session) ---');
    if (session != null) {
      buf.writeln('phase: ${session['phase']}');
      buf.writeln(
        'job: ${session['activeJobTitle']} · ${session['activeJobSubtitle']}',
      );
      buf.writeln('project: ${session['activeProjectPath']}');
      buf.writeln('heartbeat: ${session['lastHeartbeat']}');
    } else {
      buf.writeln('(세션 파일 없음)');
    }
    buf.writeln();

    buf.writeln('--- 작업 창 (이번 실행) ---');
    final List<Job> jobs = JobController.instance.jobs;
    if (jobs.isEmpty) {
      buf.writeln('(아직 작업 없음)');
    } else {
      for (final Job j in jobs.take(6)) {
        buf.writeln(
          '• ${j.title} | ${j.subtitle} | ${j.status.name} | lines=${j.log.length}',
        );
        for (final String line in j.log.reversed.take(25).toList().reversed) {
          buf.writeln('  $line');
        }
        buf.writeln();
      }
    }

    if (_liveFeed.isNotEmpty) {
      buf.writeln('--- 실시간 피드 (앱 내부) ---');
      for (final String line in _liveFeed.reversed.take(logTailLines).toList().reversed) {
        buf.writeln(line);
      }
      buf.writeln();
    }

    if (activeJobLines.isNotEmpty) {
      buf.writeln('--- active_job.log ---');
      buf.writeln('path: ${JobLogPersistence.activeLogPath}');
      for (final String line in activeJobLines) {
        buf.writeln(line);
      }
      buf.writeln();
    }

    buf.writeln('--- errors.log (tail) ---');
    buf.writeln('path: ${SilentLog.logFilePath}');
    buf.writeln(errorsTail);

    if (includeLagReport) {
      final String lagSection = await LagEventStore.buildClipboardReport(
        openEpisode: UiResponsivenessMonitor.instance.openEpisode,
        activeOps: LagOperationTracker.instance.activeOperations,
        recentEpisodeLines: 5,
      );
      buf.writeln();
      buf.writeln(lagSection);
    }
    return buf.toString();
  }

  static Future<String> _readFileTail(String path, int maxLines) async {
    try {
      final File f = File(path);
      if (!await f.exists()) return '(파일 없음)';
      final List<String> lines = await f.readAsLines();
      if (lines.length <= maxLines) return lines.join('\n');
      return lines.sublist(lines.length - maxLines).join('\n');
    } catch (e) {
      return '(읽기 실패: $e)';
    }
  }

  static String _jobsSectionForDiagnosis() {
    final List<Job> jobs = JobController.instance.jobs;
    if (jobs.isEmpty) return '';
    final StringBuffer b = StringBuffer();
    for (final Job j in jobs.take(4)) {
      b.writeln('${j.title} ${j.status.name}');
      b.writeln(j.log.join('\n'));
    }
    return b.toString();
  }

  static Future<String> readErrorsLogFull() async {
    try {
      final File f = File(SilentLog.logFilePath);
      if (!await f.exists()) return '';
      return await f.readAsString();
    } catch (_) {
      return '';
    }
  }

  /// Tail-only read — safe for periodic UI refresh (avoids multi-MB reads).
  static Future<String> readErrorsLogTail({int maxLines = 200}) =>
      _readFileTail(SilentLog.logFilePath, maxLines);
}
