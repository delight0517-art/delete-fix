import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'app_build_identity.dart';
import 'lag_workload_class.dart';
import 'silent_log.dart';

/// Append-only lag episodes for agents (Cursor / Claude) on the next turn.
abstract final class LagEventStore {
  LagEventStore._();

  static const String _folderName = 'Delete Fix';
  static const String _eventsFile = 'lag_events.jsonl';
  static const String _latestFile = 'lag_report_latest.json';
  static const int _maxJsonlLines = 400;

  static String get _logDir {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/$_folderName';
  }

  static String get eventsPath => '$_logDir/$_eventsFile';
  static String get latestReportPath => '$_logDir/$_latestFile';

  static Future<void> recordEpisode(LagEpisode episode) async {
    try {
      await AppBuildIdentity.instance.ensureLoaded();
      final Map<String, dynamic> row = <String, dynamic>{
        'recordedAt': DateTime.now().toIso8601String(),
        'appBuild': AppBuildIdentity.instance.versionPlusBuild,
        'episode': episode.toJson(),
      };
      final String line = jsonEncode(row);
      final File events = File(eventsPath);
      await events.parent.create(recursive: true);
      await events.writeAsString('$line\n', mode: FileMode.append, flush: true);
      await _trimJsonl(events);
      await File(latestReportPath).writeAsString(
        const JsonEncoder.withIndent('  ').convert(row),
        flush: true,
      );
      await SilentLog.info(
        'ui_lag',
        'episode=${episode.id} '
            'class=${episode.classification.label} '
            'severity=${episode.severity.label} '
            'durationMs=${episode.duration.inMilliseconds} '
            'ops=${episode.activeOperations.length}',
      );
    } catch (_) {
      // Never throw into UI monitor path.
    }
  }

  static Future<void> updateOpenEpisode(LagEpisode episode) async {
    try {
      await AppBuildIdentity.instance.ensureLoaded();
      final Map<String, dynamic> row = <String, dynamic>{
        'recordedAt': DateTime.now().toIso8601String(),
        'appBuild': AppBuildIdentity.instance.versionPlusBuild,
        'episode': episode.toJson(),
        'status': 'open',
      };
      await File(latestReportPath).parent.create(recursive: true);
      await File(latestReportPath).writeAsString(
        const JsonEncoder.withIndent('  ').convert(row),
        flush: true,
      );
    } catch (_) {}
  }

  static Timer? _openWriteCoalesce;
  static LagEpisode? _pendingOpenEpisode;

  /// Batches disk writes — open-episode JSON must not run every frame.
  static void scheduleOpenEpisodeWrite(LagEpisode episode) {
    _pendingOpenEpisode = episode;
    _openWriteCoalesce ??= Timer(const Duration(seconds: 3), () {
      _openWriteCoalesce = null;
      final LagEpisode? ep = _pendingOpenEpisode;
      _pendingOpenEpisode = null;
      if (ep != null) {
        unawaited(updateOpenEpisode(ep));
      }
    });
  }

  static Future<List<Map<String, dynamic>>> readRecentEpisodes({
    int maxLines = 20,
  }) async {
    final File f = File(eventsPath);
    if (!await f.exists()) return const <Map<String, dynamic>>[];
    try {
      final List<String> lines = await f.readAsLines();
      final List<String> tail =
          lines.length <= maxLines ? lines : lines.sublist(lines.length - maxLines);
      final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
      for (final String line in tail) {
        if (line.trim().isEmpty) continue;
        try {
          final Object? decoded = jsonDecode(line);
          if (decoded is Map<String, dynamic>) {
            out.add(decoded);
          } else if (decoded is Map) {
            out.add(Map<String, dynamic>.from(decoded));
          }
        } catch (_) {
          continue;
        }
      }
      return out;
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  static Future<String> buildClipboardReport({
    LagEpisode? openEpisode,
    List<ActiveLagOperation>? activeOps,
    int recentEpisodeLines = 8,
  }) async {
    await AppBuildIdentity.instance.ensureLoaded();
    final StringBuffer buf = StringBuffer();
    buf.writeln('=== Delete Fix — 렉 / UI 응답 지연 리포트 ===');
    buf.writeln(AppBuildIdentity.instance.uiStamp);
    buf.writeln('generated: ${DateTime.now().toIso8601String()}');
    buf.writeln('events: $eventsPath');
    buf.writeln('latest: $latestReportPath');
    buf.writeln();
    buf.writeln(
      '▌ 이 블록을 Cursor·Claude 채팅에 붙여넣으면 어떤 작업이 CPU/렉을 '
      '일으켰는지, 정상 부하인지 UI 버그인지 구분할 수 있어요.',
    );
    buf.writeln(
      '▌ iPhone·Android 실기 테스트 중이면 Mac의 Delete Fix 앱에서 '
      '「복사」 후 Mac Cursor에 붙여넣는 것을 권장합니다.',
    );
    buf.writeln();

    if (openEpisode != null) {
      buf.writeln('--- 진행 중인 에피소드 ---');
      _appendEpisode(buf, openEpisode);
      buf.writeln();
    }

    if (activeOps != null && activeOps.isNotEmpty) {
      buf.writeln('--- 현재 등록된 작업 ---');
      for (final ActiveLagOperation op in activeOps) {
        buf.writeln(
          '• ${op.titleKo} · ${op.workloadClass.badgeKo} · '
          '경과 ${_fmtDuration(op.elapsed)}',
        );
        buf.writeln('  detail: ${op.detailKo}');
        if (op.progress != null) {
          buf.writeln(
            '  progress: ${op.donePercent}% 완료 · 약 ${op.remainingPercent}% 남음',
          );
        }
        if (op.platformHint != null) {
          buf.writeln('  platform: ${op.platformHint}');
        }
        if (op.projectPath != null) {
          buf.writeln('  project: ${op.projectPath}');
        }
      }
      buf.writeln();
    }

    final List<Map<String, dynamic>> recent =
        await readRecentEpisodes(maxLines: recentEpisodeLines);
    if (recent.isNotEmpty) {
      buf.writeln('--- 최근 렉 에피소드 (tail) ---');
      for (final Map<String, dynamic> row in recent) {
        final Object? ep = row['episode'];
        if (ep is! Map) continue;
        final Map<String, dynamic> m = Map<String, dynamic>.from(ep);
        buf.writeln(
          '# ${m['id']} · ${m['classification']} · '
          'severity=${m['severity']} · durationMs=${m['durationMs']}',
        );
        buf.writeln('  started: ${m['startedAt']}');
        buf.writeln('  trigger: ${m['trigger']}');
        final Object? ops = m['activeOperations'];
        if (ops is List && ops.isNotEmpty) {
          for (final Object o in ops.take(3)) {
            if (o is Map) {
              buf.writeln(
                '  op: ${o['titleKo']} (${o['workloadClass']}) · '
                'elapsedMs=${o['elapsedMs']}',
              );
            }
          }
        }
        if (m['peakCpuPercent'] != null) {
          buf.writeln('  peakCpu%: ${m['peakCpuPercent']}');
        }
        if (m['peakFrameMs'] != null) {
          buf.writeln('  peakFrameMs: ${m['peakFrameMs']}');
        }
        buf.writeln();
      }
    }

    return buf.toString().trimRight();
  }

  static void _appendEpisode(StringBuffer buf, LagEpisode ep) {
    buf.writeln('id: ${ep.id}');
    buf.writeln('started: ${ep.startedAt.toIso8601String()}');
    if (ep.endedAt != null) {
      buf.writeln('ended: ${ep.endedAt!.toIso8601String()}');
    }
    buf.writeln('경과: ${_fmtDuration(ep.duration)}');
    buf.writeln(
      '분류: ${ep.classification.headlineKo} (${ep.classification.label})',
    );
    buf.writeln('심각도: ${ep.severity.label}');
    buf.writeln('trigger: ${ep.trigger}');
    if (ep.peakFrameMs != null) {
      buf.writeln('peakFrameMs: ${ep.peakFrameMs}');
    }
    if (ep.peakCpuPercent != null) {
      buf.writeln('peakCpu%: ${ep.peakCpuPercent!.toStringAsFixed(1)}');
    }
    if (ep.frameGapMs != null) {
      buf.writeln('frameGapMs: ${ep.frameGapMs}');
    }
    if (ep.activeOperations.isNotEmpty) {
      buf.writeln('activeOperations:');
      for (final ActiveLagOperation op in ep.activeOperations) {
        buf.writeln('  - ${op.titleKo}: ${op.detailKo}');
      }
    }
  }

  static String _fmtDuration(Duration d) {
    final int s = d.inSeconds;
    if (s < 60) return '${s}초';
    final int m = s ~/ 60;
    final int rem = s % 60;
    if (m < 60) return '$m분 ${rem}초';
    return '${m ~/ 60}시간 ${m % 60}분';
  }

  static Future<void> _trimJsonl(File f) async {
    try {
      final List<String> lines = await f.readAsLines();
      if (lines.length <= _maxJsonlLines) return;
      final List<String> keep = lines.sublist(lines.length - _maxJsonlLines);
      await f.writeAsString('${keep.join('\n')}\n');
    } catch (_) {}
  }

  static Future<void> revealInFinder() async {
    try {
      final String dir = File(eventsPath).parent.path;
      await Process.run('open', <String>[dir]);
    } catch (_) {}
  }
}
