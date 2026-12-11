import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_build_identity.dart';
import 'failure_patterns.dart';
import 'internal_error_auto_recovery.dart';
import 'ios_rebuild_crash_immunity.dart';
import 'ios_rebuild_survival.dart';
import 'global_error_debugger.dart';
import 'job_log_persistence.dart';
import 'page_storage_scroll_recovery.dart';
import 'silent_log.dart';

/// Detects abrupt quits (build 중 강제 종료) and surfaces a report on next launch.
class CrashSessionTracker {
  CrashSessionTracker._();
  static final CrashSessionTracker instance = CrashSessionTracker._();

  static const String _folderName = 'Delete Fix';
  static const String _sessionFile = 'session_state.json';
  static const String _pendingCrashFile = 'pending_crash_report.json';

  static String get _logDir {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/$_folderName';
  }

  static String get sessionFilePath => '$_logDir/$_sessionFile';
  static String get pendingCrashFilePath => '$_logDir/$_pendingCrashFile';

  Timer? _heartbeat;
  Map<String, dynamic>? _pendingCrashReport;
  bool _bootstrapped = false;
  int _uncaughtBannerSequence = 0;
  String? _lastBannerFingerprint;
  DateTime? _lastBannerAt;

  final ValueNotifier<GlobalErrorReport?> liveUncaughtError =
      ValueNotifier<GlobalErrorReport?>(null);

  /// Non-null after [bootstrap] if the **previous** run ended uncleanly.
  Map<String, dynamic>? get pendingCrashReport => _pendingCrashReport;

  void clearPendingCrashReport() {
    _pendingCrashReport = null;
    unawaited(_deleteFile(pendingCrashFilePath));
  }

  /// Call once at process start (before [runApp]).
  Future<void> bootstrap() async {
    if (_bootstrapped) return;
    _bootstrapped = true;
    await AppBuildIdentity.instance.ensureLoaded();

    final Map<String, dynamic>? previous = await _readJson(sessionFilePath);

    // Diagnostic: when a newer Delete Fix binary replaced an older running
    // one, log one info line so the user can see it in errors.log but DO
    // NOT treat it as a crash. `previousRunLooksLikeCrash` returns false
    // for this case so the recovery flow is skipped entirely.
    if (previous != null &&
        previousRunLooksLikeBuildVersionReplacement(previous)) {
      await SilentLog.info(
        'crash_session',
        'build_version_replacement '
            'prev=${previous['appBuild']} '
            'cur=${AppBuildIdentity.instance.versionPlusBuild} '
            'prev_phase=${previous['phase']} '
            'prev_job=${previous['activeJobTitle']}',
      );
    }

    if (previous != null && previousRunLooksLikeCrash(previous)) {
      _pendingCrashReport = Map<String, dynamic>.from(previous);
      await _writeJson(pendingCrashFilePath, _pendingCrashReport!);

      final BootRecoveryDecision? bootDecision =
          InternalErrorAutoRecovery.analyzePendingCrash(_pendingCrashReport!);
      final bool scrollOnlyDismiss = bootDecision?.dismissCrashSheet ?? false;

      final bool selfBuildHandoff =
          previousRunLooksLikeSelfBuildHandoff(previous);
      await SilentLog.error(
        'crash_session',
        'previous_run_unclean_exit',
        context: <String, Object?>{
          'phase': previous['phase'],
          'job': previous['activeJobTitle'],
          'project': previous['activeProjectPath'],
          if (scrollOnlyDismiss) 'autoRecovered': 'scroll_storage',
          if (selfBuildHandoff) 'note': 'self_build_handoff',
        },
        pushFailureRecord: !scrollOnlyDismiss && !selfBuildHandoff,
      );
      if (selfBuildHandoff) {
        _pendingCrashReport = null;
        await _deleteFile(pendingCrashFilePath);
      }

      if (bootDecision != null) {
        await InternalErrorAutoRecovery.applyBootRecovery(bootDecision);
        if (scrollOnlyDismiss) {
          _pendingCrashReport = null;
        }
      }

      await IosRebuildCrashImmunity.recordUncleanExit(
        projectPath: previous['activeProjectPath'] as String?,
        phase: previous['phase'] as String?,
      );

      if (_pendingCrashReport != null) {
        await _mergeDiskJobLogIntoPendingCrash(_pendingCrashReport!);
        if (IosRebuildSurvival.looksLikeMacKilledDuringIosRebuild(
          _pendingCrashReport!,
        )) {
          await IosRebuildSurvival.applyBootRecovery(_pendingCrashReport!);
          final Object? tail = _pendingCrashReport!['lastJobLogTail'];
          final int n = tail is List ? tail.length : 0;
          await SilentLog.info(
            'ios_rebuild_survival',
            'recovered_job_log_lines=$n',
          );
        }
      }
    }

    await _startNewSession();
    _heartbeat ??= Timer.periodic(const Duration(seconds: 12), (_) {
      unawaited(heartbeat());
    });
  }

  /// Live session row for the in-app console (not the pending-crash snapshot).
  Future<Map<String, dynamic>?> readCurrentSession() =>
      _readJson(sessionFilePath);

  /// While `build_release.sh` runs, the old process may be replaced — not a crash.
  Future<void> markSelfBuildRunning({String? repoRoot}) async {
    final Map<String, dynamic>? cur = await _readJson(sessionFilePath);
    if (cur != null) {
      cur['selfBuildRunning'] = true;
      if (repoRoot != null) cur['activeProjectPath'] = repoRoot;
      await _writeJson(sessionFilePath, cur);
    }
    await heartbeat(
      phase: 'self_build',
      jobTitle: 'Delete Fix 최신 빌드',
      jobSubtitle: repoRoot?.split('/').last,
      projectPath: repoRoot,
    );
  }

  static bool previousRunLooksLikeSelfBuildHandoff(Map<String, dynamic> prev) {
    final Object? err = prev['lastUncaughtError'];
    if (err != null && err.toString().trim().isNotEmpty) return false;
    final String? title = prev['activeJobTitle'] as String?;
    if (title != 'Delete Fix 최신 빌드') return false;
    if (prev['selfBuildRunning'] == true) return true;
    final Object? tail = prev['lastJobLogTail'];
    if (tail is! List || tail.isEmpty) return false;
    final String joined = tail.map((dynamic e) => e.toString()).join('\n');
    return joined.contains('build_release.sh') ||
        joined.contains('flutter build macos') ||
        joined.contains('opening Delete Fix') ||
        joined.contains('✓ 빌드 완료');
  }

  /// Detects the "new Delete Fix binary replaced the running one" case.
  ///
  /// Signature: previous session's `appBuild` differs from the current
  /// process's `versionPlusBuild`, the previous heartbeat was recent
  /// (within 5 min), and there's no Dart-level error. The user (or
  /// `build_release.sh`) installed a newer Delete Fix build on top of the
  /// running one and macOS replaced the process — not a crash.
  ///
  /// Without this, every time you rebuild Delete Fix while a job is
  /// queued, the next launch records `previous_run_unclean_exit` and
  /// IosRebuildCrashImmunity increments `record_unclean count` on the
  /// wrong project, making the Auto Pilot think a healthy project is
  /// unstable.
  static bool previousRunLooksLikeBuildVersionReplacement(
    Map<String, dynamic> prev,
  ) {
    final Object? err = prev['lastUncaughtError'];
    if (err != null && err.toString().trim().isNotEmpty) return false;
    final String? prevBuild = prev['appBuild'] as String?;
    if (prevBuild == null || prevBuild.trim().isEmpty) return false;
    final String currentBuild = AppBuildIdentity.instance.versionPlusBuild;
    if (currentBuild.isEmpty || currentBuild == prevBuild) return false;
    final String? hb = prev['lastHeartbeat'] as String?;
    if (hb == null) return false;
    try {
      final DateTime last = DateTime.parse(hb);
      final Duration age = DateTime.now().difference(last);
      if (age > const Duration(minutes: 5)) return false;
    } catch (_) {
      return false;
    }
    return true;
  }

  static bool previousRunLooksLikeCrash(
    Map<String, dynamic> prev, {
    DateTime? now,
  }) {
    if (prev['plannedExit'] == true) return false;
    if (prev['cleanExit'] == true) return false;
    if (previousRunLooksLikeSelfBuildHandoff(prev)) return false;
    if (previousRunLooksLikeBuildVersionReplacement(prev)) return false;
    final String? hb = prev['lastHeartbeat'] as String?;
    if (hb == null) return true;
    try {
      final DateTime last = DateTime.parse(hb);
      final Duration age = (now ?? DateTime.now()).difference(last);
      return age < const Duration(days: 7);
    } catch (_) {
      return true;
    }
  }

  static Map<String, dynamic>? plannedExitSession(
    Map<String, dynamic> current,
    String reason, {
    bool onlyWhenIdle = false,
    DateTime? at,
  }) {
    if (current['lastUncaughtError'] != null) return null;
    if (onlyWhenIdle &&
        (current['phase'] != 'idle' || current['activeJobTitle'] != null)) {
      return null;
    }
    return <String, dynamic>{
      ...current,
      'plannedExit': true,
      'plannedExitReason': reason,
      'cleanExit': true,
      'lastHeartbeat': (at ?? DateTime.now()).toIso8601String(),
    };
  }

  Future<void> _startNewSession() async {
    final Map<String, dynamic> session = <String, dynamic>{
      'sessionId': DateTime.now().microsecondsSinceEpoch.toString(),
      'pid': pid,
      'appBuild': AppBuildIdentity.instance.versionPlusBuild,
      'startedAt': DateTime.now().toIso8601String(),
      'lastHeartbeat': DateTime.now().toIso8601String(),
      'cleanExit': false,
      'plannedExit': false,
      'plannedExitReason': null,
      'phase': 'idle',
      'activeJobTitle': null,
      'activeJobSubtitle': null,
      'activeProjectPath': null,
      'activeDeviceId': null,
      'activeBundleId': null,
      'lastJobLogTail': <String>[],
      'lastUncaughtError': null,
    };
    await _writeJson(sessionFilePath, session);
  }

  Future<void> heartbeat({
    String? phase,
    String? jobTitle,
    String? jobSubtitle,
    String? projectPath,
    String? deviceId,
    String? bundleId,
    List<String>? jobLogTail,
  }) async {
    final Map<String, dynamic>? cur = await _readJson(sessionFilePath);
    if (cur == null) return;
    cur['lastHeartbeat'] = DateTime.now().toIso8601String();
    if (phase != null) cur['phase'] = phase;
    if (jobTitle != null) cur['activeJobTitle'] = jobTitle;
    if (jobSubtitle != null) cur['activeJobSubtitle'] = jobSubtitle;
    if (projectPath != null) cur['activeProjectPath'] = projectPath;
    if (deviceId != null) cur['activeDeviceId'] = deviceId;
    if (bundleId != null) cur['activeBundleId'] = bundleId;
    if (jobLogTail != null && jobLogTail.isNotEmpty) {
      cur['lastJobLogTail'] = jobLogTail.length > 80
          ? jobLogTail.sublist(jobLogTail.length - 80)
          : jobLogTail;
    }
    await _writeJson(sessionFilePath, cur);
  }

  Future<void> mergePendingJobLogTail(List<String> lines) async {
    if (_pendingCrashReport == null || lines.isEmpty) return;
    _pendingCrashReport!['lastJobLogTail'] = lines.length > 80
        ? lines.sublist(lines.length - 80)
        : lines;
    await _writeJson(pendingCrashFilePath, _pendingCrashReport!);
  }

  Future<void> jobStarted({
    required String title,
    required String subtitle,
    String? projectPath,
    String? deviceId,
    String? bundleId,
    String phase = 'job_running',
  }) async {
    await heartbeat(
      phase: phase,
      jobTitle: title,
      jobSubtitle: subtitle,
      projectPath: projectPath,
      deviceId: deviceId,
      bundleId: bundleId,
    );
  }

  Future<void> jobLogUpdate(List<String> logLines) async {
    if (logLines.isEmpty) return;
    await heartbeat(jobLogTail: logLines);
    unawaited(JobLogPersistence.flushNow(List<String>.from(logLines)));
  }

  /// Every unclean exit: merge `active_job.log` from disk (Terminal-only runs
  /// used to skip [JobLogPersistence.beginJob] until too late).
  static Future<void> _mergeDiskJobLogIntoPendingCrash(
    Map<String, dynamic> crash,
  ) async {
    final List<String> diskTail =
        await JobLogPersistence.readTail(maxLines: 200);
    crash['recoveredActiveJobLogPath'] = JobLogPersistence.activeLogPath;
    if (diskTail.isNotEmpty) {
      crash['lastJobLogTail'] = diskTail;
      crash.remove('lastJobLogTailEmptyNote');
    } else {
      final Object? memTail = crash['lastJobLogTail'];
      final bool memEmpty = memTail is! List || memTail.isEmpty;
      if (memEmpty) {
        crash['lastJobLogTailEmptyNote'] =
            'active_job.log 가 비어 있거나 아직 디스크에 쓰이지 않았어요 '
            '(Terminal 즉시 실행 · 강제 종료 직후). '
            'errors.log 와 session_state 를 확인하세요.';
      }
    }
    await _writeJson(pendingCrashFilePath, crash);
    await instance.mergePendingJobLogTail(
      diskTail.isNotEmpty
          ? diskTail
          : (crash['lastJobLogTail'] is List
              ? List<String>.from(crash['lastJobLogTail'] as List)
              : const <String>[]),
    );
  }

  Future<void> jobEnded() async {
    await heartbeat(
      phase: 'idle',
      jobTitle: null,
      jobSubtitle: null,
      projectPath: null,
    );
  }

  /// Before [exit] for intentional self-rebuild restart.
  Future<void> markPlannedExit(
    String reason, {
    bool onlyWhenIdle = false,
  }) async {
    try {
      final File file = File(sessionFilePath);
      if (!file.existsSync()) return;
      final Object? decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map) return;
      final Map<String, dynamic>? updated = plannedExitSession(
        Map<String, dynamic>.from(decoded),
        reason,
        onlyWhenIdle: onlyWhenIdle,
      );
      if (updated == null) return;
      _heartbeat?.cancel();
      _heartbeat = null;
      final File temp = File('${file.path}.exit-tmp');
      temp.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(updated),
        flush: true,
      );
      temp.renameSync(file.path);
    } catch (_) {}
  }

  Future<void> recordUncaught(Object error, StackTrace stack) async {
    final bool scrollCorruption =
        failureLogLooksLikeScrollRestoreBoolDoubleCast('$error\n$stack');
    if (scrollCorruption) {
      await PageStorageScrollRecovery.recoverFromUncaught();
      if (InternalErrorAutoRecovery.shouldDebounceScrollUncaught()) {
        return;
      }
    }

    final Map<String, dynamic>? cur = await _readJson(sessionFilePath);
    final String snippet = '$error\n${stack.toString().split('\n').take(12).join('\n')}';
    if (cur != null) {
      cur['lastUncaughtError'] = snippet;
      cur['phase'] = scrollCorruption ? 'scroll_storage_corruption' : 'uncaught_error';
      cur['lastHeartbeat'] = DateTime.now().toIso8601String();
      await _writeJson(sessionFilePath, cur);
    }
    final bool pushFailureRecord =
        !PageStorageScrollRecovery.shouldSuppressFailureRecordLoop(error);
    await SilentLog.error(
      'uncaught',
      error,
      stackTrace: stack,
      pushFailureRecord: pushFailureRecord,
    );

    if (pushFailureRecord) {
      final DateTime now = DateTime.now();
      final String fingerprint =
          '$error\n${stack.toString().split('\n').take(2).join('\n')}';
      final DateTime? lastAt = _lastBannerAt;
      if (fingerprint != _lastBannerFingerprint ||
          lastAt == null ||
          now.difference(lastAt) > const Duration(seconds: 30)) {
        _lastBannerFingerprint = fingerprint;
        _lastBannerAt = now;
        liveUncaughtError.value = GlobalErrorReport(
          id: 'uncaught-${++_uncaughtBannerSequence}',
          title: 'Delete Fix 내부 오류가 기록됐어요',
          message: '실패·오류 기록에서 정확한 로그와 복구 안내를 확인하세요.',
        );
      }
    }
  }

  Future<String> buildCrashReportClipboardText() async {
    final Map<String, dynamic>? crash =
        _pendingCrashReport ?? await _readJson(pendingCrashFilePath);
    final List<String> diskTail = await JobLogPersistence.readTail();
    final StringBuffer buf = StringBuffer();
    buf.writeln('=== Delete Fix — 이전 실행 비정상 종료 리포트 ===');
    buf.writeln(
      'Delete Fix가 예기치 않게 종료된 뒤 다시 켜졌을 때 자동으로 만든 요약입니다.',
    );
    buf.writeln();
    if (crash != null) {
      buf.writeln('--- session_state (이전 실행) ---');
      buf.writeln('appBuild: ${crash['appBuild']}');
      buf.writeln('startedAt: ${crash['startedAt']}');
      buf.writeln('lastHeartbeat: ${crash['lastHeartbeat']}');
      buf.writeln('phase: ${crash['phase']}');
      buf.writeln('job: ${crash['activeJobTitle']} | ${crash['activeJobSubtitle']}');
      buf.writeln('project: ${crash['activeProjectPath']}');
      if (crash['plannedExitReason'] != null) {
        buf.writeln('plannedExitReason: ${crash['plannedExitReason']}');
      }
      final Object? err = crash['lastUncaughtError'];
      if (err != null && err.toString().trim().isNotEmpty) {
        buf.writeln();
        buf.writeln('--- lastUncaughtError ---');
        buf.writeln(err);
      }
      final Object? tail = crash['lastJobLogTail'];
      if (tail is List && tail.isNotEmpty) {
        buf.writeln();
        buf.writeln('--- last job log (session tail) ---');
        for (final Object line in tail) {
          buf.writeln(line);
        }
      }
      final Object? emptyNote = crash['lastJobLogTailEmptyNote'];
      if (emptyNote != null && emptyNote.toString().trim().isNotEmpty) {
        buf.writeln();
        buf.writeln('--- job log note ---');
        buf.writeln(emptyNote);
      }
      buf.writeln();
    } else {
      buf.writeln('(세션 파일 없음)');
    }
    if (diskTail.isNotEmpty) {
      buf.writeln('--- active_job.log (disk, recovered) ---');
      buf.writeln('path: ${JobLogPersistence.activeLogPath}');
      for (final String line in diskTail) {
        buf.writeln(line);
      }
      buf.writeln();
    } else if (crash != null &&
        crash['recoveredActiveJobLogPath'] != null &&
        (crash['lastJobLogTail'] is! List ||
            (crash['lastJobLogTail'] as List).isEmpty)) {
      buf.writeln('--- active_job.log (disk) ---');
      buf.writeln('path: ${JobLogPersistence.activeLogPath}');
      buf.writeln('(파일 없음 또는 읽기 실패 — Terminal-only 작업 직후 강제 종료일 수 있음)');
      buf.writeln();
    }
    buf.writeln('=== errors.log (tail) ===');
    buf.writeln('path: ${SilentLog.logFilePath}');
    buf.writeln(await _readLogTail(SilentLog.logFilePath, 80));
    return buf.toString();
  }

  static Future<void> installGlobalHandlers() async {
    await instance.bootstrap();

    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
      unawaited(
        instance.recordUncaught(
          details.exception,
          details.stack ?? StackTrace.empty,
        ),
      );
    };

    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      unawaited(instance.recordUncaught(error, stack));
      return true;
    };
  }

  static Future<Map<String, dynamic>?> _readJson(String path) async {
    try {
      final File f = File(path);
      if (!await f.exists()) return null;
      final Object? decoded = jsonDecode(await f.readAsString());
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return null;
  }

  static Future<void> _writeJson(String path, Map<String, dynamic> data) async {
    try {
      final File f = File(path);
      await f.parent.create(recursive: true);
      await f.writeAsString(
        const JsonEncoder.withIndent('  ').convert(data),
        flush: true,
      );
    } catch (_) {}
  }

  static Future<void> _deleteFile(String path) async {
    try {
      final File f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  static Future<String> _readLogTail(String path, int maxLines) async {
    try {
      final File f = File(path);
      if (!await f.exists()) return '(파일 없음)\n';
      final List<String> lines = await f.readAsLines();
      final List<String> tail = lines.length <= maxLines
          ? lines
          : lines.sublist(lines.length - maxLines);
      return tail.isEmpty ? '(비어 있음)\n' : '${tail.join('\n')}\n';
    } catch (e) {
      return '(읽기 실패: $e)\n';
    }
  }
}
