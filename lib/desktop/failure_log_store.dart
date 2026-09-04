import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_build_identity.dart';
import 'failure_patterns.dart';

/// User-visible failure lifecycle. [stale] is set automatically when the app
/// version changes so Agent bundles do not resurrect old problems.
enum FailureRecordStatus { open, resolved, stale }

FailureRecordStatus _statusFromJson(String? s) {
  switch (s) {
    case 'resolved':
      return FailureRecordStatus.resolved;
    case 'stale':
      return FailureRecordStatus.stale;
    default:
      return FailureRecordStatus.open;
  }
}

String _statusToJson(FailureRecordStatus s) {
  switch (s) {
    case FailureRecordStatus.resolved:
      return 'resolved';
    case FailureRecordStatus.stale:
      return 'stale';
    case FailureRecordStatus.open:
      return 'open';
  }
}

@immutable
class FailureRecord {
  const FailureRecord({
    required this.id,
    required this.createdAt,
    required this.title,
    required this.subtitle,
    required this.body,
    required this.source,
    required this.status,
    this.staleNote,
    this.resolvedNote,
    this.appVersionWhenRecorded,
  });

  final String id;
  final DateTime createdAt;
  final String title;
  final String subtitle;
  final String body;
  final String source;
  final FailureRecordStatus status;
  final String? staleNote;
  final String? resolvedNote;
  final String? appVersionWhenRecorded;

  FailureRecord copyWith({
    FailureRecordStatus? status,
    String? staleNote,
    String? resolvedNote,
  }) {
    return FailureRecord(
      id: id,
      createdAt: createdAt,
      title: title,
      subtitle: subtitle,
      body: body,
      source: source,
      status: status ?? this.status,
      staleNote: staleNote ?? this.staleNote,
      resolvedNote: resolvedNote ?? this.resolvedNote,
      appVersionWhenRecorded: appVersionWhenRecorded,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'createdAt': createdAt.toIso8601String(),
        'title': title,
        'subtitle': subtitle,
        'body': body,
        'source': source,
        'status': _statusToJson(status),
        'staleNote': staleNote,
        'resolvedNote': resolvedNote,
        'appVersionWhenRecorded': appVersionWhenRecorded,
      };

  static FailureRecord fromJson(Map<String, dynamic> m) {
    return FailureRecord(
      id: m['id'] as String? ?? '',
      createdAt: DateTime.tryParse(m['createdAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      title: m['title'] as String? ?? '',
      subtitle: m['subtitle'] as String? ?? '',
      body: m['body'] as String? ?? '',
      source: m['source'] as String? ?? 'unknown',
      status: _statusFromJson(m['status'] as String?),
      staleNote: m['staleNote'] as String?,
      resolvedNote: m['resolvedNote'] as String?,
      appVersionWhenRecorded: m['appVersionWhenRecorded'] as String?,
    );
  }

  bool get isActiveForAgentCopy =>
      status == FailureRecordStatus.open;
}

/// Central store for install/build/tool failures so the user can copy one
/// bundle for an LLM agent and mark items resolved or pruned after an app
/// update.
class FailureLogStore extends ChangeNotifier {
  FailureLogStore._();
  static final FailureLogStore instance = FailureLogStore._();

  static const String _prefsVersionKey = 'failure_log_last_seen_app_version';
  static const int _maxRecords = 250;

  final List<FailureRecord> _records = <FailureRecord>[];
  List<FailureRecord> get records => List.unmodifiable(_records);

  int get openCount =>
      _records.where((FailureRecord r) => r.status == FailureRecordStatus.open).length;

  String? _appVersionLabel;

  String get appVersionLabel => _appVersionLabel ?? 'unknown';

  File get _file {
    final home = Platform.environment['HOME'] ?? '/tmp';
    return File(
      '$home/Library/Application Support/Delete Fix/failure_records.json',
    );
  }

  Future<void> init() async {
    try {
      await AppBuildIdentity.instance.ensureLoaded();
      _appVersionLabel = AppBuildIdentity.instance.versionPlusBuild;
    } catch (_) {
      _appVersionLabel = 'unknown';
    }
    await _loadFromDisk();
    await _applyVersionBumpStale();
    await resolveKnownGeneratorFixedFailures();
    await _saveToDisk();
    notifyListeners();
  }

  Future<void> _loadFromDisk() async {
    _records.clear();
    try {
      final f = _file;
      if (!await f.exists()) return;
      final raw = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final list = raw['records'] as List<dynamic>? ?? const [];
      for (final dynamic e in list) {
        if (e is Map<String, dynamic>) {
          _records.add(FailureRecord.fromJson(e));
        }
      }
    } catch (e, st) {
      debugPrint('FailureLogStore load: $e\n$st');
    }
  }

  Future<void> _saveToDisk() async {
    try {
      final dir = _file.parent;
      if (!await dir.exists()) await dir.create(recursive: true);
      final payload = <String, dynamic>{
        'schema': 1,
        'savedAt': DateTime.now().toIso8601String(),
        'records': _records.map((FailureRecord r) => r.toJson()).toList(),
      };
      await _file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(payload),
        flush: true,
      );
    } catch (e, st) {
      debugPrint('FailureLogStore save: $e\n$st');
    }
  }

  /// When Delete Fix itself is updated, open failures from the *previous*
  /// version are unlikely to still be the same product bug — mark [stale]
  /// so they drop out of the default Agent copy bundle.
  Future<void> _applyVersionBumpStale() async {
    final prefs = await SharedPreferences.getInstance();
    final String current = _appVersionLabel ?? 'unknown';
    final String? last = prefs.getString(_prefsVersionKey);
    if (last == null || last == current) {
      await prefs.setString(_prefsVersionKey, current);
      return;
    }
    var touched = false;
    for (var i = 0; i < _records.length; i++) {
      final FailureRecord r = _records[i];
      if (r.status == FailureRecordStatus.open) {
        _records[i] = r.copyWith(
          status: FailureRecordStatus.stale,
          staleNote: 'Delete Fix가 $last → $current 로 올라가며 이전 세션 기록을 '
              '자동으로 만료 처리했어요. (아직 문제면 새로 재현한 뒤 다시 기록됩니다.)',
        );
        touched = true;
      }
    }
    await prefs.setString(_prefsVersionKey, current);
    if (touched) {
      debugPrint(
        'FailureLogStore: marked open failures stale after app update '
        '$last → $current',
      );
    }
  }

  Future<void> recordJobFailure({
    required String jobId,
    required String title,
    required String subtitle,
    required List<String> logLines,
  }) async {
    await record(
      id: 'job_$jobId',
      title: title,
      subtitle: subtitle,
      body: logLines.join('\n'),
      source: 'job',
    );
  }
  Future<void> record({
    required String id,
    required String title,
    required String subtitle,
    required String body,
    required String source,
  }) async {
    await AppBuildIdentity.instance.ensureLoaded();
    final AppBuildIdentity buildId = AppBuildIdentity.instance;
    final String banner = buildId.failureBanner;
    final String recordedAt =
        'recordedAt=${DateTime.now().toIso8601String()} · ${buildId.logStamp}';
    final String augmentedBody = body.startsWith(banner)
        ? body
        : '$banner\n$recordedAt\n\n$body';
    final FailureRecord rec = FailureRecord(
      id: id,
      createdAt: DateTime.now(),
      title: title,
      subtitle: subtitle,
      body: augmentedBody,
      source: source,
      status: FailureRecordStatus.open,
      appVersionWhenRecorded: _appVersionLabel,
    );
    final int existing = _records.indexWhere((FailureRecord r) => r.id == id);
    if (existing >= 0) {
      _records[existing] = rec;
    } else {
      _records.insert(0, rec);
    }
    while (_records.length > _maxRecords) {
      _records.removeLast();
    }
    await _saveToDisk();
    notifyListeners();
  }

  Future<void> recordSilentFailure(
    String tag,
    Object e, {
    StackTrace? stackTrace,
    Map<String, Object?> context = const {},
  }) async {
    const int maxBody = 120000;
    final buf = StringBuffer()
      ..writeln('[$tag] $e')
      ..writeln();
    if (context.isNotEmpty) {
      buf.writeln('context:');
      for (final MapEntry<String, Object?> e in context.entries) {
        buf.writeln('  ${e.key}: ${e.value}');
      }
      buf.writeln();
    }
    if (stackTrace != null) {
      buf.writeln(stackTrace.toString().split('\n').take(24).join('\n'));
    }
    var body = buf.toString();
    if (body.length > maxBody) {
      body = '${body.substring(0, maxBody)}\n\n…(truncated)';
    }
    final String id =
        'silent_${DateTime.now().microsecondsSinceEpoch}_${tag.hashCode}';
    await record(
      id: id,
      title: '내부 오류',
      subtitle: tag,
      body: body,
      source: 'silent_log',
    );
  }

  Future<void> recordToolFailure(String title, String message) async {
    final String sig =
        '$title|${message.length > 500 ? message.substring(0, 500) : message}';
    final String id = 'tool_${sig.hashCode}';
    await record(
      id: id,
      title: title,
      subtitle: '도구 / 기기',
      body: message,
      source: 'tool',
    );
  }

  Future<void> markResolved(String id, {String? note}) async {
    final int i = _records.indexWhere((FailureRecord r) => r.id == id);
    if (i < 0) return;
    _records[i] = _records[i].copyWith(
      status: FailureRecordStatus.resolved,
      resolvedNote: note,
    );
    await _saveToDisk();
    notifyListeners();
  }

  Future<void> markStale(String id, {String? note}) async {
    final int i = _records.indexWhere((FailureRecord r) => r.id == id);
    if (i < 0) return;
    _records[i] = _records[i].copyWith(
      status: FailureRecordStatus.stale,
      staleNote: note,
    );
    await _saveToDisk();
    notifyListeners();
  }

  Future<void> deleteRecord(String id) async {
    _records.removeWhere((FailureRecord r) => r.id == id);
    await _saveToDisk();
    notifyListeners();
  }

  Future<void> deleteResolvedAndStale() async {
    _records.removeWhere(
      (FailureRecord r) =>
          r.status == FailureRecordStatus.resolved ||
          r.status == FailureRecordStatus.stale,
    );
    await _saveToDisk();
    notifyListeners();
  }

  /// Marks open 「내부 오류」 rows from the scroll PageStorage crash loop as resolved.
  Future<int> resolveScrollCorruptionNoise() async {
    int n = 0;
    for (int i = 0; i < _records.length; i++) {
      final FailureRecord r = _records[i];
      if (r.status != FailureRecordStatus.open) continue;
      if (!failureLogLooksLikeScrollRestoreBoolDoubleCast(r.body)) continue;
      _records[i] = r.copyWith(
        status: FailureRecordStatus.resolved,
        resolvedNote: 'Delete Fix가 UI 스크롤 오류를 자동 복구함 (앱 업데이트)',
      );
      n++;
    }
    if (n > 0) {
      await _saveToDisk();
      notifyListeners();
    }
    return n;
  }

  /// Marks open `crash_session :: previous_run_unclean_exit` rows from the
  /// macOS-killed-during-ios_rebuild pattern as resolved. Called once the
  /// auto-resume system actually re-fires the interrupted reinstall.
  Future<int> resolveIosRebuildKillNoise() async {
    int n = 0;
    for (int i = 0; i < _records.length; i++) {
      final FailureRecord r = _records[i];
      if (r.status != FailureRecordStatus.open) continue;
      final String body = r.body;
      final bool isUncleanExit =
          body.contains('crash_session') &&
          body.contains('previous_run_unclean_exit');
      final bool inIosRebuild = body.contains('phase: ios_rebuild') ||
          body.contains('phase=ios_rebuild');
      if (!isUncleanExit || !inIosRebuild) continue;
      _records[i] = r.copyWith(
        status: FailureRecordStatus.resolved,
        resolvedNote:
            'Delete Fix가 iPhone 재설치를 자동 재개함 (auto-resume).',
      );
      n++;
    }
    if (n > 0) {
      await _saveToDisk();
      notifyListeners();
    }
    return n;
  }

  /// Resolves open rows whose root cause is fixed in the current Delete Fix build
  /// (stale Terminal generator artifacts, duplicate preamble, etc.).
  Future<int> resolveKnownGeneratorFixedFailures() async {
    int n = 0;
    for (int i = 0; i < _records.length; i++) {
      final FailureRecord r = _records[i];
      if (r.status != FailureRecordStatus.open) continue;
      final String body = r.body;
      String? note;
      if (failureLogLooksLikeXcodebuildUnknownBuildActionYes(body)) {
        note =
            'Delete Fix가 parallelizeTargets YES 생성기·sanitize·런타임 self-heal로 고침 — '
            '「Terminal에서 빌드」 재실행 또는 캐시 스크립트 재실행';
      } else if (failureLogLooksLikeDuplicateTerminalPreambleBanner(body)) {
        note =
            'Delete Fix가 preamble banner 중복 exec 경로를 고침 — 스크립트 재생성';
      } else if (body.contains('devicectl 시간 초과') &&
          body.contains('앱 목록') &&
          body.contains('캐시된 앱 목록')) {
        note = 'devicectl stall 시 캐시 목록 fallback 적용됨';
      }
      if (note == null) continue;
      _records[i] = r.copyWith(
        status: FailureRecordStatus.resolved,
        resolvedNote: note,
      );
      n++;
    }
    if (n > 0) {
      await _saveToDisk();
      notifyListeners();
    }
    return n;
  }

  /// Text bundle for pasting into an agent. By default only [open] records.
  String buildAgentBundle({bool includeResolvedAndStale = false}) {
    final buf = StringBuffer();
    buf.writeln('=== Delete Fix failure / log bundle ===');
    buf.writeln('Delete Fix version: $appVersionLabel');
    buf.writeln('Generated (local time): ${DateTime.now().toIso8601String()}');
    buf.writeln(
      includeResolvedAndStale
          ? '(includes resolved + stale entries)'
          : '(미해결·open 만 — 해결됨·앱업데이트 만료는 제외)',
    );
    buf.writeln();
    var n = 0;
    for (final FailureRecord r in _records) {
      if (!includeResolvedAndStale && !r.isActiveForAgentCopy) continue;
      n++;
      buf.writeln('--- #$n [${_statusToJson(r.status)}] ${r.title} | ${r.subtitle} ---');
      buf.writeln('source: ${r.source}  id: ${r.id}');
      buf.writeln('when: ${r.createdAt.toIso8601String()}');
      if (r.resolvedNote != null) {
        buf.writeln('resolvedNote: ${r.resolvedNote}');
      }
      if (r.staleNote != null) {
        buf.writeln('staleNote: ${r.staleNote}');
      }
      buf.writeln();
      buf.writeln(r.body.trimRight());
      buf.writeln();
      buf.writeln();
    }
    if (n == 0) {
      buf.writeln('(no matching records)');
    }
    return buf.toString();
  }
}
