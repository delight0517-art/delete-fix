import 'dart:convert';
import 'dart:io';

import 'package:app_delete_assistant/desktop/antigravity_repair_fallback.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AntigravityRepairResult.tryParseStdout', () {
    test('parses last JSON line even with preceding log noise', () {
      const String stdout = '''
warning: something minor
{"ok":true,"fixed":true,"modelUsed":"gemini-pro-orchestrator-neon","fallbackUsed":false,"conversationId":"conv-123","changedFiles":["project.yml"],"summary":"버전 올림","appleLoginRequired":false,"error":"","reportPath":"/tmp/r.md","primaryError":""}
''';
      final AntigravityRepairResult? parsed =
          AntigravityRepairResult.tryParseStdout(stdout);
      expect(parsed, isNotNull);
      expect(parsed!.ok, isTrue);
      expect(parsed.fixed, isTrue);
      expect(parsed.modelUsed, 'gemini-pro-orchestrator-neon');
      expect(parsed.fallbackUsed, isFalse);
      expect(parsed.conversationId, 'conv-123');
      expect(parsed.changedFiles, <String>['project.yml']);
      expect(parsed.summary, '버전 올림');
    });

    test('parses fallback model metadata accurately', () {
      final String stdout = jsonEncode(<String, Object?>{
        'ok': true,
        'fixed': true,
        'modelUsed': 'gemini-4-hydrogen-high',
        'fallbackUsed': true,
        'conversationId': 'conv-fb',
        'changedFiles': <String>['pubspec.yaml', 'lib/version.dart'],
        'summary': '폴백 모델로 수정 완료',
        'appleLoginRequired': false,
        'error': '',
        'reportPath': '/tmp/r2.md',
        'primaryError': 'quota exhausted',
      });
      final AntigravityRepairResult? parsed =
          AntigravityRepairResult.tryParseStdout(stdout);
      expect(parsed, isNotNull);
      expect(parsed!.fallbackUsed, isTrue);
      expect(parsed.modelUsed, 'gemini-4-hydrogen-high');
      expect(parsed.primaryError, 'quota exhausted');
      expect(parsed.changedFiles, <String>['pubspec.yaml', 'lib/version.dart']);
    });
  });

  group('AntigravityRepairFallback.run', () {
    test('passes expected CLI args and cleans up prompt temp file', () async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'agy_fallback_test_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final File fakeScript = File('${tempDir.path}/antigravity_repair.py')
        ..writeAsStringSync('# fake\n');

      late String capturedExe;
      late List<String> capturedArgs;
      late String capturedPromptContents;

      final AntigravityRepairResult res = await AntigravityRepairFallback.run(
        projectRoot: tempDir.path,
        jobTitle: 'risesync 자동 업데이트',
        sessionId: 'ses_99',
        onlyChatError: 'HTTP 503',
        initialPrompt: 'fix build version',
        repairReportPath: '/tmp/report.md',
        backlogEntryId: 'dbg_99',
        scriptPathOverride: fakeScript.path,
        pythonPathOverride: '/usr/bin/python3',
        processRunner: (
          String executable,
          List<String> arguments, {
          String? workingDirectory,
        }) async {
          capturedExe = executable;
          capturedArgs = arguments;
          final int idx = arguments.indexOf('--prompt-file');
          capturedPromptContents = File(arguments[idx + 1]).readAsStringSync();
          return ProcessResult(
            0,
            0,
            jsonEncode(<String, Object?>{
              'ok': true,
              'fixed': true,
              'modelUsed': AntigravityRepairFallback.defaultPrimaryModel,
              'fallbackUsed': false,
              'conversationId': 'conv-ok',
              'changedFiles': <String>['project.yml'],
              'summary': '수정 완료',
              'appleLoginRequired': false,
              'error': '',
              'reportPath': '/tmp/rep.md',
              'primaryError': '',
            }),
            '',
          );
        },
      );

      expect(capturedExe, '/usr/bin/python3');
      expect(capturedArgs, contains('repair-one'));
      expect(capturedArgs, contains('--no-trigger-build'));
      expect(capturedArgs, contains(AntigravityRepairFallback.defaultPrimaryModel));
      expect(capturedArgs, contains(AntigravityRepairFallback.defaultFallbackModel));
      expect(capturedPromptContents, 'fix build version');

      final int pfIdx = capturedArgs.indexOf('--prompt-file');
      expect(File(capturedArgs[pfIdx + 1]).existsSync(), isFalse);

      expect(res.ok, isTrue);
      expect(res.fixed, isTrue);
      expect(res.changedFiles, <String>['project.yml']);
    });

    test('returns failure result when script is missing', () async {
      final AntigravityRepairResult res = await AntigravityRepairFallback.run(
        projectRoot: '/tmp',
        jobTitle: 'test',
        sessionId: 'ses_missing',
        onlyChatError: 'err',
        initialPrompt: 'prompt',
        scriptPathOverride: '/tmp/nonexistent_antigravity_repair_xyz.py',
      );
      expect(res.ok, isFalse);
      expect(res.fixed, isFalse);
      expect(res.error, contains('antigravity_repair.py'));
    });
  });
}
