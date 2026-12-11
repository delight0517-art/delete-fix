import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// Persists wall-clock durations for successful Flutter **device** reinstalls
/// (`rebuildAndInstall`) so the next run can show "last time took …".
class IosDeviceRebuildHistory {
  IosDeviceRebuildHistory._();

  static const String _prefsKey = 'deletefix_ios_device_rebuild_v1';

  static String _normKey(String projectRoot) {
    try {
      return Directory(projectRoot.trim()).resolveSymbolicLinksSync();
    } catch (_) {
      return projectRoot.trim();
    }
  }

  /// Korean duration label shared with the job drawer heartbeat.
  static String formatDurationKo(int sec) {
    return _fmtKo(sec);
  }

  static String _fmtKo(int sec) {
    if (sec < 60) return '${sec}초'; // ignore: unnecessary_brace_in_string_interps
    final int m = sec ~/ 60;
    final int s = sec % 60;
    if (m < 60) return '$m분 $s초';
    final int h = m ~/ 60;
    final int m2 = m % 60;
    return '$h시간 $m2분 $s초';
  }

  static String _two(int n) => n < 10 ? '0$n' : '$n';

  static String _shortWhen(DateTime dt) =>
      '${dt.month}/${dt.day} ${_two(dt.hour)}:${_two(dt.minute)}';

  /// One line for the job log before a new build starts (if we have data).
  static Future<void> logLastDurationPreamble(
    void Function(String line) append, {
    required String projectRoot,
  }) async {
    final String? line = await lastSuccessSummaryLine(projectRoot);
    if (line != null) append(line);
  }

  /// Wall-clock seconds of the last successful device reinstall, if any.
  static Future<int?> lastSuccessDurationSeconds(String projectRoot) async {
    try {
      final SharedPreferences sp = await SharedPreferences.getInstance();
      final String? raw = sp.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return null;
      final Map<String, Object?> map =
          Map<String, Object?>.from(jsonDecode(raw) as Map);
      final String key = _normKey(projectRoot);
      final Object? entry = map[key];
      if (entry is! Map) return null;
      final List<Object?> runs =
          List<Object?>.from((entry['runs'] as List?) ?? const <Object>[]);
      if (runs.isEmpty) return null;
      final Map<String, Object?> last =
          Map<String, Object?>.from(runs.last as Map);
      return (last['sec'] as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  static Future<String?> lastSuccessSummaryLine(String projectRoot) async {
    try {
      final SharedPreferences sp = await SharedPreferences.getInstance();
      final String? raw = sp.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return null;
      final Map<String, Object?> map =
          Map<String, Object?>.from(jsonDecode(raw) as Map);
      final String key = _normKey(projectRoot);
      final Object? entry = map[key];
      if (entry is! Map) return null;
      final List<Object?> runs =
          List<Object?>.from((entry['runs'] as List?) ?? const <Object>[]);
      if (runs.isEmpty) return null;
      final Map<String, Object?> last =
          Map<String, Object?>.from(runs.last as Map);
      final int sec = (last['sec'] as num?)?.toInt() ?? 0;
      final String? at = last['at'] as String?;
      final StringBuffer buf = StringBuffer()
        ..write('▌ 이 프로젝트 **직전 성공** 기기 빌드·설치: ')
        ..write(_fmtKo(sec));
      if (at != null) {
        try {
          buf.write(' · ${_shortWhen(DateTime.parse(at))}');
        } catch (_) {/* ignore */}
      }
      return buf.toString();
    } catch (_) {
      return null;
    }
  }

  /// Call after [Job] is marked success; appends summary lines to the log.
  static Future<void> recordSuccessWallClock({
    required String projectRoot,
    required Duration wall,
    required void Function(String line) append,
  }) async {
    try {
      final SharedPreferences sp = await SharedPreferences.getInstance();
      final Map<String, Object?> map = Map<String, Object?>.from(
        jsonDecode(sp.getString(_prefsKey) ?? '{}') as Map,
      );
      final String key = _normKey(projectRoot);
      final Map<String, Object?> entry = Map<String, Object?>.from(
        map[key] is Map ? map[key] as Map : <String, Object?>{},
      );
      final List<Map<String, Object?>> runs = List<Map<String, Object?>>.from(
        (entry['runs'] as List?)
                ?.map((Object? e) => Map<String, Object?>.from(e! as Map))
                .toList() ??
            <Map<String, Object?>>[],
      );
      runs.add(<String, Object?>{
        'sec': wall.inSeconds,
        'at': DateTime.now().toIso8601String(),
      });
      while (runs.length > 15) {
        runs.removeAt(0);
      }
      entry['runs'] = runs;
      entry['folder'] = projectRoot.split(Platform.pathSeparator).last;
      map[key] = entry;
      while (map.length > 48) {
        map.remove(map.keys.first);
      }
      await sp.setString(_prefsKey, jsonEncode(map));
      await _mirrorLastSuccessToProjectLog(projectRoot, wall.inSeconds);

      append('▌ 이번 기기 빌드·설치(이 작업 창 기준): ${_fmtKo(wall.inSeconds)}');
      if (runs.length >= 2) {
        final int prev =
            (runs[runs.length - 2]['sec'] as num?)?.toInt() ?? 0;
        append('▌ 직전 성공: ${_fmtKo(prev)}');
      }
      if (runs.length >= 2) {
        int sum = 0;
        for (final Map<String, Object?> e in runs) {
          sum += (e['sec'] as num?)?.toInt() ?? 0;
        }
        append('▌ 최근 ${runs.length}회 평균: ${_fmtKo(sum ~/ runs.length)}');
      }
    } catch (_) {/* never break the install flow */}
  }

  /// Last install-only wall-clock seconds for [projectRoot], read from
  /// `runtime/logs/iphone_last_install.json` written by terminal scripts.
  /// Returns null when no data exists yet.
  static Future<int?> lastInstallOnlySecondsFromProjectLog(
      String projectRoot) async {
    try {
      final File f = File(
          '${projectRoot.trim()}/runtime/logs/iphone_last_install.json');
      if (!await f.exists()) return null;
      final Map<String, Object?> m = Map<String, Object?>.from(
          jsonDecode(await f.readAsString()) as Map);
      if (m['unreliable'] == true) return null;
      final int? sec = (m['install_sec'] as num?)?.toInt();
      // Sub-minute installs are usually upgrades — misleading for timeout caps.
      if (sec != null && sec > 0 && sec < 60) return null;
      return (sec != null && sec > 0) ? sec : null;
    } catch (_) {
      return null;
    }
  }

  /// Optional mirror for scripts / external tools (`runtime/logs/iphone_last_build.json`).
  static Future<void> _mirrorLastSuccessToProjectLog(
    String projectRoot,
    int seconds,
  ) async {
    try {
      final Directory dir = Directory('$projectRoot/runtime/logs');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final File f = File('${dir.path}/iphone_last_build.json');
      await f.writeAsString(
        jsonEncode(<String, Object?>{
          'sec': seconds,
          'at': DateTime.now().toIso8601String(),
          'source': 'delete_fix',
        }),
        flush: true,
      );
    } catch (_) {}
  }
}
