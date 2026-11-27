import 'dart:convert';
import 'dart:io';

import 'package:app_delete_assistant/desktop/only_chat_job_repair_window.dart';
import 'package:app_delete_assistant/desktop/only_chat_repair_journal.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('appendOnlyChatAssistantDelta', () {
    test('appends first delta safely after user message without RangeError', () {
      final List<OnlyChatRepairMessage> messages = <OnlyChatRepairMessage>[
        const OnlyChatRepairMessage('user', '실패 원인을 고쳐주세요.'),
      ];

      final int idx1 = appendOnlyChatAssistantDelta(messages, null, '안녕');
      expect(idx1, 1);
      expect(messages.length, 2);
      expect(messages[1].role, 'assistant');
      expect(messages[1].text, '안녕');

      final int idx2 = appendOnlyChatAssistantDelta(messages, idx1, '하세요');
      expect(idx2, 1);
      expect(messages.length, 2);
      expect(messages[1].text, '안녕하세요');
    });

    test('creates a new assistant bubble if progress message intervened', () {
      final List<OnlyChatRepairMessage> messages = <OnlyChatRepairMessage>[
        const OnlyChatRepairMessage('user', '프롬프트'),
        const OnlyChatRepairMessage('progress', 'read_file 실행 중'),
      ];

      final int idx = appendOnlyChatAssistantDelta(messages, 1, '분석 결과');
      expect(idx, 2);
      expect(messages.length, 3);
      expect(messages[1].role, 'progress');
      expect(messages[2].role, 'assistant');
      expect(messages[2].text, '분석 결과');
    });

    test('handles out-of-range assistantIndex safely without throwing', () {
      final List<OnlyChatRepairMessage> messages = <OnlyChatRepairMessage>[
        const OnlyChatRepairMessage('user', '프롬프트'),
      ];

      final int idx = appendOnlyChatAssistantDelta(messages, 99, '복구');
      expect(idx, 1);
      expect(messages.length, 2);
      expect(messages[1].text, '복구');

      final int emptyIdx = appendOnlyChatAssistantDelta(messages, idx, '');
      expect(emptyIdx, 1);
      expect(messages[1].text, '복구');
    });
  });

  group('OnlyChatRepairJournal.recordDebugBacklogFailure', () {
    test('records failed requests into debug_backlog.json and debug_backlog.md', () async {
      final Directory tempRoot =
          Directory.systemTemp.createTempSync('only_chat_debug_backlog_');
      addTearDown(() => tempRoot.deleteSync(recursive: true));

      final Directory backlogDir = Directory('${tempRoot.path}/dot_deletefix');
      final Directory logsDir = Directory('${tempRoot.path}/logs');

      final File? written =
          await OnlyChatRepairJournal.recordDebugBacklogFailure(
        sessionId: 'session_123',
        jobTitle: 'Terminal 빌드·설치',
        projectRoot: '/tmp/isle',
        error: 'StateError: Only Chat 응답 실패',
        stackTrace: 'trace line 1\ntrace line 2',
        backlogDirOverride: backlogDir,
        logsDirOverride: logsDir,
      );

      expect(written, isNotNull);
      expect(written!.existsSync(), isTrue);

      final List<dynamic> decoded =
          jsonDecode(written.readAsStringSync()) as List<dynamic>;
      expect(decoded.length, 1);
      final Map<String, dynamic> entry = decoded.first as Map<String, dynamic>;
      expect(entry['status'], 'pending_debug');
      expect(entry['source'], 'delete_fix_only_chat_repair');
      expect(entry['sessionId'], 'session_123');
      expect(entry['jobTitle'], 'Terminal 빌드·설치');
      expect(entry['projectRoot'], '/tmp/isle');
      expect(entry['error'], 'StateError: Only Chat 응답 실패');
      expect(
        entry['repairReportPath'],
        '${logsDir.path}/only_chat_repairs/repair_session_123.md',
      );

      final File mdFile = File('${logsDir.path}/debug_backlog.md');
      expect(mdFile.existsSync(), isTrue);
      final String mdText = mdFile.readAsStringSync();
      expect(mdText, contains('- [ ] '));
      expect(mdText, contains('Terminal 빌드·설치'));
      expect(mdText, contains('StateError: Only Chat 응답 실패'));
    });
  });
}
