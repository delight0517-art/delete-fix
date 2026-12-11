import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'app_build_identity.dart';
import 'failure_patterns.dart';
import 'jobs.dart';
import 'project_todo_failure_writer.dart';
import 'terminal_build_log_diagnosis.dart';

/// Live markdown + JSON for **Cursor / Claude** — updated while Delete Fix runs.
///
/// Global: `~/Library/Logs/Delete Fix/agent_live_context.md`
/// Per-project: `<flutterRoot>/.deletefix/agent_live_context.md` (gitignore 권장)
abstract final class AgentLiveContext {
  AgentLiveContext._();

  static const String _folderName = 'Delete Fix';
  static const String _mdName = 'agent_live_context.md';
  static const String _jsonName = 'agent_live_context.json';

  static String get _logDir {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/$_folderName';
  }

  static String get globalMarkdownPath => '$_logDir/$_mdName';
  static String get globalJsonPath => '$_logDir/$_jsonName';

  static String projectMarkdownPath(String projectRoot) =>
      '$projectRoot/.deletefix/$_mdName';

  static Timer? _flushCoalesce;
  static _AgentLiveState _state = _AgentLiveState();

  /// Survives across `beginJob` resets — "what's on the phone right now",
  /// independent of whatever job is currently running. Updated on every
  /// successful device install so Claude/Cursor reading this file always
  /// know the installed app's identity **and build mode**, without having
  /// to wait for a crash log to explain a debug-build standalone-launch
  /// failure after the fact.
  static _InstalledAppNote? _installedApp;

  static void noteInstalledApp({
    String? bundleId,
    String? bundleVersion,
    required String buildMode,
    String? deviceLabel,
  }) {
    _installedApp = _InstalledAppNote(
      bundleId: bundleId,
      bundleVersion: bundleVersion,
      buildMode: buildMode,
      deviceLabel: deviceLabel,
      installedAt: DateTime.now(),
    );
    _scheduleFlush();
  }

  static void beginJob(
    Job job, {
    String? terminalLogPath,
    String? projectRoot,
  }) {
    _state = _AgentLiveState(
      phase: 'job_running',
      jobTitle: job.title,
      jobSubtitle: job.subtitle,
      jobStatus: job.status.name,
      startedAt: DateTime.now(),
      terminalLogPath: terminalLogPath,
      projectRoot:
          projectRoot ?? job.canonicalProjectRoot ?? _guessProjectRoot(job.subtitle),
    );
    _scheduleFlush();
  }

  static void updateTerminalLogPath(String path) {
    _state.terminalLogPath = path;
    _scheduleFlush();
  }

  static void noteTerminalLines({
    required List<String> lines,
    String? terminalLogPath,
    String? projectRoot,
  }) {
    if (lines.isEmpty) return;
    if (terminalLogPath != null) _state.terminalLogPath = terminalLogPath;
    if (projectRoot != null) _state.projectRoot = projectRoot;
    _state.phase = 'terminal_build';
    for (final String line in lines) {
      _state.terminalTail.add(line);
      while (_state.terminalTail.length > 200) {
        _state.terminalTail.removeAt(0);
      }
    }
    _scheduleFlush();
  }

  static void beginIphoneLogSession({
    String? bundleId,
    String? projectRoot,
    String? deviceId,
  }) {
    _state.phase = 'iphone_live_log';
    _state.iphoneBundleId = bundleId;
    _state.projectRoot = projectRoot;
    _state.iphoneDeviceId = deviceId;
    _state.iphoneLogTail.clear();
    _scheduleFlush();
  }

  static void noteIphoneLogLines(List<String> lines) {
    if (lines.isEmpty) return;
    _state.phase = 'iphone_live_log';
    for (final String line in lines) {
      _state.iphoneLogTail.add(line);
      while (_state.iphoneLogTail.length > 200) {
        _state.iphoneLogTail.removeAt(0);
      }
    }
    _scheduleFlush();
  }

  static Future<void> finishIphoneLogSession({
    required bool succeeded,
    required List<String> tail,
  }) async {
    _state.phase = succeeded ? 'iphone_log_done' : 'iphone_log_failed';
    if (tail.isNotEmpty) {
      _state.iphoneLogTail
        ..clear()
        ..addAll(tail.length > 200 ? tail.sublist(tail.length - 200) : tail);
    }
    await _flushNow();
  }

  static Future<void> recordTerminalOutcome({
    required Job job,
    required String terminalLogPath,
    required bool succeeded,
    required int exitCode,
    String? projectRoot,
  }) async {
    final String diskLog = await _readFileSafe(terminalLogPath);
    final String corpus =
        diskLog.isNotEmpty ? diskLog : _terminalLinesFromJob(job.log);

    _state.phase = succeeded ? 'terminal_success' : 'terminal_failed';
    _state.jobStatus = job.status.name;
    _state.terminalLogPath = terminalLogPath;
    _state.exitCode = exitCode;
    _state.projectRoot = projectRoot ?? job.canonicalProjectRoot ?? _guessProjectRoot(job.subtitle);
    _state.diagnosis = diagnoseTerminalBuildLog(corpus)?.headlineKo;
    _state.dartMissingFile = failureLogLooksLikeDartMissingImportFile(corpus)
        ? _parseMissingDartPath(corpus)
        : null;
    _state.suggestedCursorActions
      ..clear()
      ..addAll(_buildCursorActions(corpus, _state));

    await _archiveTerminalLog(
      projectLabel: job.subtitle.split('/').last,
      terminalLogPath: terminalLogPath,
      corpus: corpus,
    );
    await _flushNow();

    // 실패 시 대상 프로젝트 자신의 TODO.md에 자동 기록 (2026-08-13, 사용자
    // 요청) — 여기가 Terminal 빌드 결과를 아는 가장 중심 지점이라 배치 큐
    // 바깥의 수동 빌드 실패까지 함께 커버한다.
    if (!succeeded && _state.projectRoot != null && _state.projectRoot!.isNotEmpty) {
      final String tail = corpus.isEmpty
          ? _state.terminalTail.join(' / ')
          : corpus.split('\n').where((String l) => l.trim().isNotEmpty).toList().reversed.take(6).toList().reversed.join(' / ');
      unawaited(
        ProjectTodoFailureWriter.record(
          projectRoot: _state.projectRoot!,
          stepKo: 'Delete Fix Terminal 빌드 (${job.title})',
          exitCode: exitCode,
          diagnosisKo: _state.diagnosis,
          logTail: tail,
        ),
      );
    }
  }

  static Future<String> readGlobalMarkdown() async {
    try {
      final File f = File(globalMarkdownPath);
      if (!await f.exists()) return '';
      return await f.readAsString();
    } catch (_) {
      return '';
    }
  }

  static void _scheduleFlush() {
    _flushCoalesce ??= Timer(const Duration(seconds: 2), () {
      _flushCoalesce = null;
      unawaited(_flushNow());
    });
  }

  static Future<void> _flushNow() async {
    try {
      await AppBuildIdentity.instance.ensureLoaded();
      final String md = _formatMarkdown(_state);
      final Map<String, dynamic> json = _state.toJson()
        ..['installedApp'] = _installedApp?.toJson();

      final Directory logDir = Directory(_logDir);
      await logDir.create(recursive: true);
      await File(globalMarkdownPath).writeAsString(md, flush: true);
      await File(globalJsonPath).writeAsString(
        const JsonEncoder.withIndent('  ').convert(json),
        flush: true,
      );

      final String? root = _state.projectRoot;
      if (root != null && root.isNotEmpty) {
        final Directory df = Directory('$root/.deletefix');
        await df.create(recursive: true);
        await File(projectMarkdownPath(root)).writeAsString(md, flush: true);
      }
    } catch (_) {}
  }

  static String _formatMarkdown(_AgentLiveState s) {
    final StringBuffer b = StringBuffer();
    b.writeln('# Delete Fix → Cursor live context');
    b.writeln();
    b.writeln('> Cursor: 이 파일을 읽으면 Delete Fix가 **지금 무엇을 하고 있는지**,');
    b.writeln('> **어떤 프로젝트**를 빌드했는지, **실패 원인**이 무엇인지 알 수 있습니다.');
    b.writeln('> 경로: `$globalMarkdownPath`');
    b.writeln();
    b.writeln('updated: ${DateTime.now().toIso8601String()}');
    b.writeln('deleteFixBuild: ${AppBuildIdentity.instance.versionPlusBuild}');
    if (_installedApp != null) {
      final _InstalledAppNote a = _installedApp!;
      b.writeln();
      b.writeln('## 현재 폰에 설치된 앱 (마지막 설치 기준)');
      b.writeln('bundleId: ${a.bundleId ?? "?"}');
      b.writeln('version: ${a.bundleVersion ?? "?"}');
      b.writeln('buildMode: ${a.buildMode}');
      if (a.deviceLabel != null) b.writeln('device: ${a.deviceLabel}');
      b.writeln('installedAt: ${a.installedAt.toIso8601String()}');
      if (a.buildMode == 'debug') {
        b.writeln(
          '⚠ **debug 빌드** — Xcode/Flutter 디버거 없이 단독 실행하면 '
          'FlutterEngine 초기화가 거부되어 스플래시 직후 죽습니다. '
          'release/profile로 다시 빌드해야 홈 화면 단독 실행이 됩니다.',
        );
      }
      b.writeln();
    }
    b.writeln('phase: ${s.phase}');
    if (s.jobTitle != null) b.writeln('job: ${s.jobTitle} · ${s.jobSubtitle ?? ""}');
    if (s.jobStatus != null) b.writeln('jobStatus: ${s.jobStatus}');
    if (s.projectRoot != null) b.writeln('projectRoot: ${s.projectRoot}');
    if (s.terminalLogPath != null) {
      b.writeln('terminalLog: ${s.terminalLogPath}');
    }
    if (s.exitCode != null) b.writeln('lastExitCode: ${s.exitCode}');
    if (s.diagnosis != null) b.writeln('diagnosis: ${s.diagnosis}');
    if (s.dartMissingFile != null) {
      b.writeln('missingDartFile: ${s.dartMissingFile}');
    }
    b.writeln();
    if (s.suggestedCursorActions.isNotEmpty) {
      b.writeln('## Cursor에게 (우선 순위)');
      for (final String line in s.suggestedCursorActions) {
        b.writeln('- $line');
      }
      b.writeln();
    }
    if (s.terminalTail.isNotEmpty) {
      b.writeln('## Terminal tail (mirrored live)');
      b.writeln('```');
      for (final String line in s.terminalTail) {
        b.writeln(line);
      }
      b.writeln('```');
      b.writeln();
    }
    if (s.iphoneLogTail.isNotEmpty) {
      b.writeln('## iPhone live log (idevicesyslog tail)');
      if (s.iphoneBundleId != null) {
        b.writeln('bundle: ${s.iphoneBundleId}');
      }
      b.writeln('```');
      for (final String line in s.iphoneLogTail) {
        b.writeln(line);
      }
      b.writeln('```');
      b.writeln();
    }
    b.writeln('## 복사용 전체 진단');
    b.writeln('Delete Fix 앱 → 실패 기록 / 앱 콘솔 → 「에이전트용 복사」');
    return b.toString();
  }

  static List<String> _buildCursorActions(String corpus, _AgentLiveState s) {
    final List<String> out = <String>[];
    if (failureLogLooksLikeDartMissingImportFile(corpus)) {
      out.add(
        '**대상 Flutter 앱** 소스 문제 (Delete Fix 버그 아님). '
        '누락 파일: `${s.dartMissingFile ?? "?"}`.',
      );
      out.add(
        'Cursor에서 해당 `.dart` 를 열어 import 복구 또는 클래스 구현 추가.',
      );
      out.add('`flutter analyze` 후 Delete Fix에서 Terminal 빌드 재시도.');
    } else if (failureLogLooksLikeFlutterDartCompileError(corpus)) {
      out.add('Dart 컴파일 오류 — 로그의 `*.dart:줄:열: Error:` 를 수정.');
    }
    if (s.projectRoot != null) {
      out.add('프로젝트 루트: `${s.projectRoot}`');
    }
    if (s.terminalLogPath != null) {
      out.add('Terminal 로그: `${s.terminalLogPath}` (비어 있으면 아래 tail 참고)');
    }
    out.add('이 파일: `$globalMarkdownPath`');
    return out;
  }

  static String _terminalLinesFromJob(List<String> jobLog) {
    final StringBuffer b = StringBuffer();
    for (final String line in jobLog) {
      if (line.startsWith('│ ')) {
        b.writeln(line.substring(2));
      }
    }
    return b.toString();
  }

  static String? _parseMissingDartPath(String corpus) {
    final RegExp re = RegExp(
      r"Error when reading '([^']+\.dart)': No such file or directory",
    );
    return re.firstMatch(corpus)?.group(1)?.trim();
  }

  static String? _guessProjectRoot(String subtitle) {
    if (subtitle.contains('/') && !subtitle.startsWith('http')) {
      return subtitle;
    }
    return null;
  }

  static Future<String> _readFileSafe(String path) async {
    try {
      final File f = File(path);
      if (!await f.exists()) return '';
      final int len = await f.length();
      if (len == 0) return '';
      if (len > 800000) {
        final RandomAccessFile raf = await f.open();
        try {
          await raf.setPosition(len - 400000);
          final List<int> bytes = await raf.read(400000);
          return utf8.decode(bytes, allowMalformed: true);
        } finally {
          await raf.close();
        }
      }
      return await f.readAsString();
    } catch (_) {
      return '';
    }
  }

  static Future<void> _archiveTerminalLog({
    required String projectLabel,
    required String terminalLogPath,
    required String corpus,
  }) async {
    try {
      final String dir = '$_logDir/terminal_last';
      await Directory(dir).create(recursive: true);
      final String safe =
          projectLabel.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final String path = '$dir/${safe}_last.log';
      final String body = corpus.isNotEmpty
          ? corpus
          : '(disk log empty — mirrored job lines only)\n';
      await File(path).writeAsString(
        '# archived ${DateTime.now().toIso8601String()}\n'
        '# source: $terminalLogPath\n\n$body',
        flush: true,
      );
      _state.archivedLogPath = path;
    } catch (_) {}
  }
}

class _InstalledAppNote {
  _InstalledAppNote({
    required this.bundleId,
    required this.bundleVersion,
    required this.buildMode,
    required this.deviceLabel,
    required this.installedAt,
  });

  final String? bundleId;
  final String? bundleVersion;
  final String buildMode;
  final String? deviceLabel;
  final DateTime installedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'bundleId': bundleId,
        'bundleVersion': bundleVersion,
        'buildMode': buildMode,
        'deviceLabel': deviceLabel,
        'installedAt': installedAt.toIso8601String(),
      };
}

class _AgentLiveState {
  _AgentLiveState({
    this.phase = 'idle',
    this.jobTitle,
    this.jobSubtitle,
    this.jobStatus,
    this.startedAt,
    this.terminalLogPath,
    this.projectRoot,
    this.exitCode,
    this.diagnosis,
    this.dartMissingFile,
    this.iphoneBundleId,
    this.iphoneDeviceId,
    List<String>? terminalTail,
    List<String>? iphoneLogTail,
    this.archivedLogPath,
  })  : terminalTail = terminalTail ?? <String>[],
        iphoneLogTail = iphoneLogTail ?? <String>[];

  String phase;
  String? jobTitle;
  String? jobSubtitle;
  String? jobStatus;
  DateTime? startedAt;
  String? terminalLogPath;
  String? projectRoot;
  int? exitCode;
  String? diagnosis;
  String? dartMissingFile;
  String? iphoneBundleId;
  String? iphoneDeviceId;
  String? archivedLogPath;
  final List<String> terminalTail;
  final List<String> iphoneLogTail;
  final List<String> suggestedCursorActions = <String>[];

  Map<String, dynamic> toJson() => <String, dynamic>{
        'updatedAt': DateTime.now().toIso8601String(),
        'deleteFixBuild': AppBuildIdentity.instance.versionPlusBuild,
        'phase': phase,
        'jobTitle': jobTitle,
        'jobSubtitle': jobSubtitle,
        'jobStatus': jobStatus,
        'startedAt': startedAt?.toIso8601String(),
        'terminalLogPath': terminalLogPath,
        'archivedLogPath': archivedLogPath,
        'projectRoot': projectRoot,
        'exitCode': exitCode,
        'diagnosis': diagnosis,
        'dartMissingFile': dartMissingFile,
        'iphoneBundleId': iphoneBundleId,
        'iphoneDeviceId': iphoneDeviceId,
        'suggestedCursorActions': suggestedCursorActions,
        'terminalTail': terminalTail,
        'iphoneLogTail': iphoneLogTail,
      };
}
