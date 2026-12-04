import 'dart:convert';
import 'dart:io';

/// Only Chat 수리/디버깅 세션의 대화 및 도구 실행 내역을
/// ~/Library/Logs/Delete Fix/only_chat_repairs/ 에 3일간 영구 보존하는 저널러
abstract final class OnlyChatRepairJournal {
  OnlyChatRepairJournal._();

  static Directory get _logsDir {
    final String home = Platform.environment['HOME'] ?? '';
    final Directory dir = Directory('$home/Library/Logs/Delete Fix/only_chat_repairs');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  /// 3일(72시간)이 지난 오래된 수리 세션 로그를 안전하게 자동 정리
  static void purgeOldLogs() {
    try {
      final Directory dir = _logsDir;
      if (!dir.existsSync()) return;
      final DateTime cutoff = DateTime.now().subtract(const Duration(days: 3));
      for (final FileSystemEntity entity in dir.listSync()) {
        if (entity is File && entity.path.endsWith('.json')) {
          try {
            final DateTime modified = entity.lastModifiedSync();
            if (modified.isBefore(cutoff)) {
              entity.deleteSync();
            }
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// 수리 세션 시작 또는 갱신 시 상태를 마크다운 및 JSON 구조로 저장
  static Future<void> saveSessionLog({
    required String sessionId,
    required String jobTitle,
    required String projectRoot,
    required String status,
    required List<Map<String, String>> messages,
    required Set<String> successfulEdits,
    String? failureReason,
  }) async {
    try {
      purgeOldLogs();
      final Directory dir = _logsDir;
      final String safeId = sessionId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final File jsonFile = File('${dir.path}/repair_$safeId.json');
      final File mdFile = File('${dir.path}/repair_$safeId.md');

      final Map<String, dynamic> data = <String, dynamic>{
        'sessionId': sessionId,
        'jobTitle': jobTitle,
        'projectRoot': projectRoot,
        'savedAt': DateTime.now().toIso8601String(),
        'status': status,
        'successfulEdits': successfulEdits.toList(),
        'failureReason': failureReason,
        'messages': messages,
      };

      await jsonFile.writeAsString(const JsonEncoder.withIndent('  ').convert(data), flush: true);

      final StringBuffer md = StringBuffer();
      md.writeln('# Only Chat 수리 디버깅 리포트');
      md.writeln('- **일시**: ${DateTime.now().toLocal()}');
      md.writeln('- **작업**: $jobTitle');
      md.writeln('- **경로**: `$projectRoot`');
      md.writeln('- **세션 ID**: `$sessionId`');
      md.writeln('- **현재 상태**: $status');
      if (successfulEdits.isNotEmpty) {
        md.writeln('- **수정된 파일**: ${successfulEdits.map((e) => '`$e`').join(', ')}');
      }
      if (failureReason != null && failureReason.isNotEmpty) {
        md.writeln('\n### ⚠️ 실패 원인 분석\n```\n$failureReason\n```');
      }
      md.writeln('\n---\n### 💬 대화 및 도구 실행 전체 로그\n');
      for (final Map<String, String> msg in messages) {
        final String role = msg['role'] ?? 'unknown';
        final String text = msg['text'] ?? '';
        final String prefix = role == 'user'
            ? '🧑 **User**'
            : role == 'progress'
                ? '⚙️ **Tool / System**'
                : '🤖 **Only Chat**';
        md.writeln('$prefix:\n$text\n');
      }

      await mdFile.writeAsString(md.toString(), flush: true);
    } catch (_) {}
  }

  static String reportFilePathForSession(
    String sessionId, {
    Directory? logsDirOverride,
  }) {
    final String home = Platform.environment['HOME'] ?? '';
    final Directory logsDir =
        logsDirOverride ?? Directory('$home/Library/Logs/Delete Fix');
    final String safeId = sessionId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return '${logsDir.path}/only_chat_repairs/repair_$safeId.md';
  }

  /// 요청 실패가 발생하면 디버깅 대기열(`~/.deletefix/debug_backlog.json` 및
  /// `~/Library/Logs/Delete Fix/debug_backlog.md`)에 자동 등록한다.
  static Future<File?> recordDebugBacklogFailure({
    required String sessionId,
    required String jobTitle,
    required String projectRoot,
    required String error,
    String? stackTrace,
    String? entryId,
    String? failureKind,
    String? jobId,
    Directory? backlogDirOverride,
    Directory? logsDirOverride,
  }) async {
    try {
      final String home = Platform.environment['HOME'] ?? '';
      final Directory backlogDir =
          backlogDirOverride ?? Directory('$home/.deletefix');
      if (!backlogDir.existsSync()) {
        backlogDir.createSync(recursive: true);
      }
      final Directory logsDir =
          logsDirOverride ?? Directory('$home/Library/Logs/Delete Fix');
      if (!logsDir.existsSync()) {
        logsDir.createSync(recursive: true);
      }

      final String reportPath = reportFilePathForSession(
        sessionId,
        logsDirOverride: logsDir,
      );
      final DateTime now = DateTime.now();
      final String clippedTrace = stackTrace == null
          ? ''
          : (stackTrace.length > 1500
              ? stackTrace.substring(0, 1500)
              : stackTrace);

      final File jsonFile = File('${backlogDir.path}/debug_backlog.json');
      List<dynamic> entries = <dynamic>[];
      if (jsonFile.existsSync()) {
        try {
          final Object? parsed = jsonDecode(await jsonFile.readAsString());
          if (parsed is List<dynamic>) {
            entries = List<dynamic>.from(parsed);
          }
        } catch (_) {}
      }

      entries.add(<String, dynamic>{
        'id': entryId ?? 'dbg_${now.microsecondsSinceEpoch}',
        'recordedAt': now.toIso8601String(),
        'source': 'delete_fix_only_chat_repair',
        'status': 'pending_debug',
        if (failureKind != null && failureKind.isNotEmpty)
          'failureKind': failureKind,
        if (jobId != null && jobId.isNotEmpty) 'jobId': jobId,
        'sessionId': sessionId,
        'jobTitle': jobTitle,
        'projectRoot': projectRoot,
        'error': error,
        'stackTrace': clippedTrace,
        'repairReportPath': reportPath,
      });
      if (entries.length > 100) {
        entries = entries.sublist(entries.length - 100);
      }
      await jsonFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(entries),
        flush: true,
      );

      final File mdFile = File('${logsDir.path}/debug_backlog.md');
      final String singleLineError =
          error.replaceAll(RegExp(r'\s+'), ' ').trim();
      final String line =
          '- [ ] ${now.toIso8601String()} | $jobTitle | $projectRoot | $singleLineError | report: $reportPath\n';
      await mdFile.writeAsString(line, mode: FileMode.append, flush: true);
      return jsonFile;
    } catch (_) {
      return null;
    }
  }
}
