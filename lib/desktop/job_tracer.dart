import 'dart:async';
import 'dart:io';

import 'silent_log.dart';
import 'system_pressure_probe.dart';

/// Periodically writes a CSV row of system pressure into
/// `~/Library/Logs/Delete Fix/job_trace.csv`. Designed to survive Delete Fix
/// being killed (each row is flushed immediately). On the next launch, the
/// [RootCauseDiagnostic] reads the tail to answer "what was happening 30s
/// before we died?".
class JobTracer {
  JobTracer._();

  // Sampling forks vm_stat/top/df/memory_pressure/pgrep on every tick.
  // At 5 s this overlapped xcodebuild's worst memory peaks (linking) and
  // helped push Delete Fix into jetsam. 15 s is still tight enough for the
  // post-mortem to find a usable "30 s before death" trace point.
  static const Duration _interval = Duration(seconds: 15);
  static const int _maxRows = 2000; // keep last ~8h at 15s cadence

  static Timer? _timer;
  static String? _activeJobKind;
  static String? _activeProject;
  static int _writtenRows = 0;
  static String? _ownerToken;

  static String get tracePath {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/Delete Fix/job_trace.csv';
  }

  /// Start tracing for [jobKind] (e.g. `ios_rebuild`). [token] is a per-job
  /// identifier so the same caller can stop only its own trace later.
  static Future<void> start({
    required String jobKind,
    required String token,
    String? project,
  }) async {
    if (_timer != null) {
      // Hand-off: most recent caller becomes the owner so its [stop] wins.
      _ownerToken = token;
      _activeJobKind = jobKind;
      _activeProject = project;
      return;
    }
    _ownerToken = token;
    _activeJobKind = jobKind;
    _activeProject = project;
    _writtenRows = 0;
    await _appendMarker('START', extra: 'job=$jobKind project=${project ?? "-"}');
    await _writeSampleNow();
    _timer = Timer.periodic(_interval, (_) => unawaited(_writeSampleNow()));
    await SilentLog.info(
      'job_tracer',
      'started kind=$jobKind project=${project ?? "-"}',
    );
  }

  /// Called by the same token that started; ignored otherwise.
  static Future<void> stop({
    required String token,
    String? endNote,
  }) async {
    if (_ownerToken != token) return;
    _timer?.cancel();
    _timer = null;
    await _appendMarker('STOP', extra: endNote ?? '');
    _activeJobKind = null;
    _activeProject = null;
    _ownerToken = null;
    await SilentLog.info('job_tracer', 'stopped note=${endNote ?? "-"}');
  }

  /// One-shot probe for the boot-time diagnostic — does not start the timer.
  static Future<void> writeProbeMarker(String note) async {
    await _appendMarker('PROBE', extra: note);
    await _writeSampleNow();
  }

  /// Read the last [n] rows; cheap because the file is bounded.
  static Future<List<String>> readTail({int n = 60}) async {
    final File f = File(tracePath);
    if (!await f.exists()) return const <String>[];
    try {
      final List<String> lines = await f.readAsLines();
      if (lines.length <= n) return lines;
      return lines.sublist(lines.length - n);
    } catch (_) {
      return const <String>[];
    }
  }

  /// True iff the tail looks like the trace was actively running when the
  /// process died (newest row is < [withinSeconds] old).
  static Future<bool> looksLikeKilledWhileTracing({
    int withinSeconds = 30,
  }) async {
    final List<String> tail = await readTail(n: 1);
    if (tail.isEmpty) return false;
    final List<String> parts = tail.last.split(',');
    if (parts.isEmpty) return false;
    final DateTime? t = DateTime.tryParse(parts.first);
    if (t == null) return false;
    return DateTime.now().difference(t).inSeconds <= withinSeconds * 4;
  }

  // ─── private ──────────────────────────────────────────────────────────────

  static Future<void> _writeSampleNow() async {
    try {
      final SystemPressureSnapshot snap =
          await SystemPressureProbe.sample(projectRootForDisk: _activeProject);
      final File f = File(tracePath);
      await f.parent.create(recursive: true);
      if (!await f.exists()) {
        await f.writeAsString('${SystemPressureSnapshot.csvHeader}\n');
      }
      await f.writeAsString(
        '${snap.csvRow()}\n',
        mode: FileMode.append,
        flush: true,
      );
      _writtenRows++;
      if (_writtenRows % 200 == 0) {
        await _trimToMaxRows(f);
      }
    } catch (_) {
      // Tracer must never throw into the job path.
    }
  }

  static Future<void> _appendMarker(String kind, {String extra = ''}) async {
    try {
      final File f = File(tracePath);
      await f.parent.create(recursive: true);
      final String now = DateTime.now().toIso8601String();
      await f.writeAsString(
        '# $now $kind ${_activeJobKind ?? "-"} $extra\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Best-effort.
    }
  }

  static Future<void> _trimToMaxRows(File f) async {
    try {
      final List<String> lines = await f.readAsLines();
      if (lines.length <= _maxRows) return;
      final List<String> keep = lines.sublist(lines.length - _maxRows);
      // Keep CSV header at top.
      await f.writeAsString(
        '${SystemPressureSnapshot.csvHeader}\n${keep.join('\n')}\n',
      );
    } catch (_) {
      // Best-effort.
    }
  }
}
