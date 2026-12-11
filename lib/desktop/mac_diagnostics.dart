import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'running_mac_apps.dart';
import 'silent_log.dart';

/// One macOS crash / hang / cpu-spin / fault report on disk.
///
/// Lives under either of two directories (we read both and merge):
///   • `~/Library/Logs/DiagnosticReports/`  (user-scope)
///   • `/Library/Logs/DiagnosticReports/`   (system-scope)
///
/// File extensions we surface as "에러 로그":
///   • `.ips`     — modern crash + diagnostic report (JSON header + body)
///   • `.crash`   — legacy plain-text crash report
///   • `.hang`    — main-thread hang sample
///   • `.spin`    — busy-CPU sample
///   • `.diag`    — system-collected diagnostic (sometimes empty, but
///                  Apple's own daemons use them to flag faults)
@immutable
class MacCrashFile {
  const MacCrashFile({
    required this.path,
    required this.name,
    required this.processName,
    required this.modifiedAt,
    required this.sizeBytes,
    required this.kind,
    required this.scope,
  });

  final String path;
  final String name;

  /// First token of the filename before the first underscore — almost always
  /// the process / executable name on macOS, e.g. `Cursor Helper (Plugin)`.
  final String processName;

  final DateTime modifiedAt;
  final int sizeBytes;

  /// Lower-cased extension without the leading dot. Used for the badge color.
  final String kind;

  /// `user` or `system` — shown as a tiny chip so the user can tell whether
  /// macOS surfaced the issue to them or to the OS team.
  final String scope;

  /// Friendly label for the kind column.
  String get kindLabel {
    switch (kind) {
      case 'ips':
        return '크래시';
      case 'crash':
        return '크래시';
      case 'hang':
        return '응답 없음';
      case 'spin':
        return 'CPU 폭주';
      case 'diag':
        return '진단 리포트';
      default:
        return kind;
    }
  }
}

/// One snapshot of "what is happening on this Mac right now" — mirrors
/// [DiagnosticsSnapshot] for iPhone so the two sheets feel identical.
@immutable
class MacDiagnosticsSnapshot {
  const MacDiagnosticsSnapshot({
    required this.takenAt,
    required this.hostName,
    required this.osVersion,
    required this.runningApps,
    required this.foregroundAppName,
    required this.recentCrashes,
    required this.crashesSince24h,
    required this.errors,
    required this.commandLog,
  });

  factory MacDiagnosticsSnapshot.empty() => MacDiagnosticsSnapshot(
    takenAt: DateTime.now(),
    hostName: null,
    osVersion: null,
    runningApps: const <RunningMacApp>[],
    foregroundAppName: null,
    recentCrashes: const <MacCrashFile>[],
    crashesSince24h: 0,
    errors: const <String>[],
    commandLog: const <String>[],
  );

  final DateTime takenAt;

  final String? hostName;
  final String? osVersion;

  final List<RunningMacApp> runningApps;
  final String? foregroundAppName;

  /// Crash files sorted newest first, capped to keep the UI snappy.
  final List<MacCrashFile> recentCrashes;

  /// Count of crash files from the last 24 hours — surfaced as a single
  /// "최근 24시간 에러" number on the dashboard card.
  final int crashesSince24h;

  /// Soft errors gathered while building this snapshot.
  final List<String> errors;

  /// Shell commands we invoked for transparency.
  final List<String> commandLog;
}

/// Polls macOS for live diagnostics and broadcasts the result. Singleton so
/// the toolbar button can open the sheet anywhere without spinning up a
/// second polling timer.
class MacDiagnosticsService extends ChangeNotifier {
  MacDiagnosticsService._();
  static final MacDiagnosticsService instance = MacDiagnosticsService._();

  Duration interval = const Duration(seconds: 45);
  Timer? _timer;
  bool _busy = false;

  MacDiagnosticsSnapshot? _last;
  MacDiagnosticsSnapshot? get last => _last;

  bool get isPolling => _timer != null;

  /// Cap on how many crash files we keep in the snapshot for UI render.
  /// Anything older is still on disk — just not shown in the snapshot list.
  static const int _crashListCap = 40;

  void start() {
    if (_timer != null) return;
    _refreshNow();
    _timer = Timer.periodic(interval, (_) => _refreshNow());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> refreshOnce() async {
    await _refreshNow();
  }

  Future<void> _refreshNow() async {
    if (_busy) return;
    _busy = true;
    final List<String> errors = <String>[];
    final List<String> commands = <String>[];
    try {
      final String? hostName = await _runCapture(
        commands,
        errors,
        'scutil',
        <String>['--get', 'ComputerName'],
      );
      final String? osVersion = await _readOsVersion(commands, errors);

      // Use the running apps already maintained by RunningAppsService —
      // avoids spawning ps twice and keeps both panels in sync.
      final running = RunningAppsService.instance.apps;
      if (running.isEmpty) {
        // If the singleton hasn't fetched yet, kick it. We don't await its
        // result here because next tick will pick it up.
        unawaited(RunningAppsService.instance.refresh());
      }

      final List<MacCrashFile> crashes = await _collectCrashFiles(
        errors: errors,
        commands: commands,
      );

      final DateTime cutoff = DateTime.now().subtract(
        const Duration(hours: 24),
      );
      final int since24h = crashes
          .where((MacCrashFile c) => c.modifiedAt.isAfter(cutoff))
          .length;

      final foregroundName = await _frontmostAppName(commands, errors);

      _last = MacDiagnosticsSnapshot(
        takenAt: DateTime.now(),
        hostName: hostName,
        osVersion: osVersion,
        runningApps: running,
        foregroundAppName: foregroundName,
        recentCrashes: crashes.take(_crashListCap).toList(),
        crashesSince24h: since24h,
        errors: errors,
        commandLog: commands,
      );
      notifyListeners();
    } catch (e, st) {
      errors.add(e.toString());
      await SilentLog.error('mac_diag_refresh', e, stackTrace: st);
      _last = MacDiagnosticsSnapshot(
        takenAt: DateTime.now(),
        hostName: _last?.hostName,
        osVersion: _last?.osVersion,
        runningApps: _last?.runningApps ?? const <RunningMacApp>[],
        foregroundAppName: _last?.foregroundAppName,
        recentCrashes: _last?.recentCrashes ?? const <MacCrashFile>[],
        crashesSince24h: _last?.crashesSince24h ?? 0,
        errors: errors,
        commandLog: commands,
      );
      notifyListeners();
    } finally {
      _busy = false;
    }
  }

  Future<String?> _runCapture(
    List<String> commands,
    List<String> errors,
    String exe,
    List<String> args,
  ) async {
    commands.add('$exe ${args.join(' ')}');
    try {
      final r = await Process.run(exe, args);
      if (r.exitCode != 0) {
        errors.add('$exe ${args.join(' ')} → exit ${r.exitCode}');
        return null;
      }
      final out = r.stdout.toString().trim();
      return out.isEmpty ? null : out;
    } catch (e) {
      errors.add('$exe ${args.first} → $e');
      return null;
    }
  }

  Future<String?> _readOsVersion(
    List<String> commands,
    List<String> errors,
  ) async {
    final productVersion = await _runCapture(
      commands,
      errors,
      'sw_vers',
      <String>['-productVersion'],
    );
    final buildVersion = await _runCapture(
      commands,
      errors,
      'sw_vers',
      <String>['-buildVersion'],
    );
    if (productVersion == null && buildVersion == null) return null;
    final parts = <String>[
      ?productVersion,
      if (buildVersion != null) '($buildVersion)',
    ];
    return parts.join(' ');
  }

  /// Returns the user-visible name of the frontmost app via AppleScript.
  /// Falls back silently to null if `osascript` can't talk to System Events.
  Future<String?> _frontmostAppName(
    List<String> commands,
    List<String> errors,
  ) async {
    return _runCapture(commands, errors, 'osascript', <String>[
      '-e',
      'tell application "System Events" to get name of first '
          'application process whose frontmost is true',
    ]);
  }

  Future<List<MacCrashFile>> _collectCrashFiles({
    required List<String> errors,
    required List<String> commands,
  }) async {
    final home = Platform.environment['HOME'];
    final List<({String dir, String scope})> roots =
        <({String dir, String scope})>[
          if (home != null)
            (dir: '$home/Library/Logs/DiagnosticReports', scope: 'user'),
          (dir: '/Library/Logs/DiagnosticReports', scope: 'system'),
        ];

    final List<MacCrashFile> out = <MacCrashFile>[];
    for (final r in roots) {
      commands.add('ls ${r.dir}');
      final Directory d = Directory(r.dir);
      if (!await d.exists()) continue;
      try {
        await for (final FileSystemEntity entity in d.list(
          followLinks: false,
        )) {
          if (entity is! File) continue;
          final String base = entity.path.split('/').last;
          // Skip dotfiles and the "Retired" subfolder content.
          if (base.startsWith('.')) continue;

          final String lower = base.toLowerCase();
          String? kind;
          for (final String ext in const <String>[
            '.ips',
            '.crash',
            '.hang',
            '.spin',
            '.diag',
          ]) {
            if (lower.endsWith(ext)) {
              kind = ext.substring(1);
              break;
            }
          }
          if (kind == null) continue;

          try {
            final FileStat stat = await entity.stat();
            out.add(
              MacCrashFile(
                path: entity.path,
                name: base,
                processName: _processFromFilename(base),
                modifiedAt: stat.modified,
                sizeBytes: stat.size,
                kind: kind,
                scope: r.scope,
              ),
            );
          } catch (_) {
            // Per-file stat errors are ignored.
          }
        }
      } on FileSystemException catch (e) {
        // Permission denied on /Library/Logs/DiagnosticReports is common when
        // the user isn't in `_analyticsusers`. Soft-report it once.
        errors.add('${r.dir} 읽기 실패 (권한): ${e.osError?.message ?? e.message}');
      } catch (e, st) {
        errors.add('${r.dir} 읽기 실패: $e');
        await SilentLog.error(
          'mac_diag_crash_list',
          e,
          stackTrace: st,
          context: <String, Object?>{'dir': r.dir},
        );
      }
    }
    out.sort(
      (MacCrashFile a, MacCrashFile b) => b.modifiedAt.compareTo(a.modifiedAt),
    );
    return out;
  }

  /// Crash filenames almost always have the shape
  /// `<process>_<YYYY-MM-DD-HHMMSS>_<Host>.<ext>`. We split on the first
  /// `_<digits>` token so a process name like `Cursor Helper (Plugin)` is
  /// preserved verbatim.
  String _processFromFilename(String fileName) {
    final RegExp re = RegExp(r'(.+?)_\d{4}-\d{2}-\d{2}');
    final m = re.firstMatch(fileName);
    if (m != null) return m.group(1)!;
    // Fall back to "everything before the extension".
    final int dot = fileName.lastIndexOf('.');
    return dot > 0 ? fileName.substring(0, dot) : fileName;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

/// One line emitted by `log show` / `log stream` after our compact-style
/// filter. The view widget renders these as colored rows.
@immutable
class MacLogLine {
  const MacLogLine({
    required this.raw,
    required this.severity,
    required this.timestamp,
    required this.process,
    required this.message,
  });

  final String raw;

  /// `error`, `fault`, or `info` — anything else falls into `info`.
  final String severity;

  final String? timestamp;
  final String? process;

  /// Human-readable message portion. May be the whole raw line if we can't
  /// pull a structured field out (compact format varies between macOS
  /// versions).
  final String message;
}

/// Runs `log show --last <window>` with an Error+Fault predicate for the
/// given process name and returns the parsed result. Capped to [maxLines]
/// so a chatty process doesn't freeze the UI.
///
/// Returns an `_ErrorFetchResult` so the caller can show the command we ran
/// (for trust + transparency), any soft error like "no entries found", and
/// the actual log lines.
class MacLogFetchResult {
  const MacLogFetchResult({
    required this.command,
    required this.lines,
    required this.tookMs,
    required this.error,
    required this.fellBackToAll,
  });

  final String command;
  final List<MacLogLine> lines;
  final int tookMs;

  /// Non-null when the `log` call failed entirely (e.g. predicate rejected).
  final String? error;

  /// True when the strict Error/Fault predicate yielded nothing and we
  /// re-ran without it so the user at least sees recent activity — without
  /// this fall-back, brand-new builds appear "empty" which feels broken.
  final bool fellBackToAll;
}

/// [errorsOnly] keeps only `messageType IN { Error, Fault }`. When false,
/// includes default + info messages too.
///
/// We pass the predicate via the `--predicate` flag, which uses an
/// NSPredicate-like syntax. Quoting matters — keep this string in sync with
/// what the predicate parser expects.
Future<MacLogFetchResult> fetchMacProcessLog({
  required String processName,
  Duration window = const Duration(minutes: 10),
  bool errorsOnly = true,
  int maxLines = 800,
}) async {
  final Stopwatch sw = Stopwatch()..start();
  final String windowSpec = _formatLogWindow(window);
  final String predicate = errorsOnly
      ? 'process == "$processName" && '
            '(messageType == "Error" || messageType == "Fault")'
      : 'process == "$processName"';

  final List<String> args = <String>[
    'show',
    '--last',
    windowSpec,
    '--style',
    'compact',
    '--predicate',
    predicate,
  ];
  final String shownCommand = 'log ${args.join(' ')}';

  try {
    final ProcessResult r = await Process.run('log', args);
    if (r.exitCode != 0) {
      return MacLogFetchResult(
        command: shownCommand,
        lines: const <MacLogLine>[],
        tookMs: sw.elapsedMilliseconds,
        error: 'log show 종료 코드 ${r.exitCode}\n${r.stderr}'.trim(),
        fellBackToAll: false,
      );
    }
    List<MacLogLine> lines = _parseCompactLogOutput(r.stdout.toString());
    bool fellBack = false;
    // If the strict predicate found nothing, retry with the relaxed one so
    // the user always sees *something* recent. This mirrors what the iPhone
    // live-console job does on a brand-new install.
    if (errorsOnly && lines.isEmpty) {
      final ProcessResult r2 = await Process.run('log', <String>[
        'show',
        '--last',
        windowSpec,
        '--style',
        'compact',
        '--predicate',
        'process == "$processName"',
      ]);
      if (r2.exitCode == 0) {
        lines = _parseCompactLogOutput(r2.stdout.toString());
        fellBack = true;
      }
    }
    if (lines.length > maxLines) {
      lines = lines.sublist(lines.length - maxLines);
    }
    return MacLogFetchResult(
      command: shownCommand,
      lines: lines,
      tookMs: sw.elapsedMilliseconds,
      error: null,
      fellBackToAll: fellBack,
    );
  } catch (e, st) {
    await SilentLog.error(
      'mac_log_show',
      e,
      stackTrace: st,
      context: <String, Object?>{'process': processName, 'cmd': shownCommand},
    );
    return MacLogFetchResult(
      command: shownCommand,
      lines: const <MacLogLine>[],
      tookMs: sw.elapsedMilliseconds,
      error: e.toString(),
      fellBackToAll: false,
    );
  }
}

/// Formats a [Duration] into a `--last` value `log` accepts:
/// values like `60s`, `10m`, `2h`, `1d`.
String _formatLogWindow(Duration d) {
  if (d.inDays >= 1) return '${d.inDays}d';
  if (d.inHours >= 1) return '${d.inHours}h';
  if (d.inMinutes >= 1) return '${d.inMinutes}m';
  final int s = d.inSeconds < 1 ? 1 : d.inSeconds;
  return '${s}s';
}

/// Parses `log show --style compact` output, which looks like
/// `2026-05-13 01:42:33.110+0900 E  com.foo.bar  some message…`. The
/// leading severity glyph is one of E/F/Default/I/D so we map that to the
/// severity field; fall back to scanning the message body for the words
/// `error`/`fault` for older macOS variants.
List<MacLogLine> _parseCompactLogOutput(String text) {
  final List<MacLogLine> out = <MacLogLine>[];
  for (final String raw in text.split('\n')) {
    final String line = raw.trimRight();
    if (line.isEmpty) continue;
    // Skip log show's standard header lines.
    if (line.startsWith('Filtering the log data') ||
        line.startsWith('Timestamp') ||
        line.startsWith('---')) {
      continue;
    }

    String severity = 'default';
    String message = line;
    String? timestamp;
    String? process;

    // `log show --style compact` produces lines shaped like
    //   `2026-05-13 02:04:42.939 Df Delete Fix[54901:4d2273] (subsys) body`
    // The 2-char type codes Apple emits are:
    //   E  = Error,  F  = Fault,  Df = Default, Db = Debug,
    //   In = Info,   Ac = Activity, T = Trace.
    // Trailing `[pid:tid]` after the process is optional (depending on
    // macOS version + whether the line came from a daemon).
    final RegExp head = RegExp(
      r'^(\d{4}-\d{2}-\d{2}\s\d{2}:\d{2}:\d{2}\.\d+(?:[+-]\d{4})?)\s+'
      r'([A-Za-z][A-Za-z]?)\s+'
      r'([^\s\[]+(?:\s[^\s\[]+)*?)(?:\[\d+:[0-9a-f]+\])?\s+(.*)$',
    );
    final Match? m = head.firstMatch(line);
    if (m != null) {
      timestamp = m.group(1);
      final String sevTok = m.group(2)!;
      severity = _severityFromTag(sevTok);
      process = m.group(3);
      message = m.group(4)!;
    } else {
      final String low = line.toLowerCase();
      if (low.contains('fault')) {
        severity = 'fault';
      } else if (low.contains('error') || low.contains('exception')) {
        severity = 'error';
      }
    }

    out.add(
      MacLogLine(
        raw: line,
        severity: severity,
        timestamp: timestamp,
        process: process,
        message: message,
      ),
    );
  }
  return out;
}

/// Maps the 1–2 character type tag printed by `log show --style compact` to
/// a stable severity string the UI can color by.
String _severityFromTag(String tag) {
  switch (tag) {
    case 'E':
      return 'error';
    case 'F':
      return 'fault';
    case 'Df':
      return 'default';
    case 'Db':
      return 'debug';
    case 'In':
      return 'info';
    case 'Ac':
      return 'activity';
    case 'T':
      return 'trace';
    default:
      // Some macOS versions render shorter tags (single letter). Fall back
      // to the first character so 'E' / 'F' / 'I' / 'D' still classify.
      if (tag.isEmpty) return 'default';
      switch (tag[0]) {
        case 'E':
          return 'error';
        case 'F':
          return 'fault';
        case 'I':
          return 'info';
        case 'D':
          return 'default';
        default:
          return 'default';
      }
  }
}
