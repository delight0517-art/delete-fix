import 'dart:convert';
import 'dart:io';

import 'auto_debug_model_prefs.dart';

typedef AntigravityProcessRunner =
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
    });

class AntigravityRepairResult {
  const AntigravityRepairResult({
    required this.ok,
    required this.fixed,
    required this.modelUsed,
    required this.fallbackUsed,
    required this.conversationId,
    required this.changedFiles,
    required this.summary,
    required this.appleLoginRequired,
    required this.error,
    required this.reportPath,
    required this.primaryError,
  });

  final bool ok;
  final bool fixed;
  final String modelUsed;
  final bool fallbackUsed;
  final String conversationId;
  final List<String> changedFiles;
  final String summary;
  final bool appleLoginRequired;
  final String error;
  final String reportPath;
  final String primaryError;

  factory AntigravityRepairResult.failure(
    String error, {
    String modelUsed = AntigravityRepairFallback.defaultPrimaryModel,
  }) => AntigravityRepairResult(
    ok: false,
    fixed: false,
    modelUsed: modelUsed,
    fallbackUsed: false,
    conversationId: '',
    changedFiles: const <String>[],
    summary: '',
    appleLoginRequired: false,
    error: error,
    reportPath: '',
    primaryError: '',
  );

  static AntigravityRepairResult? tryParseStdout(String stdout) {
    final List<String> lines = const LineSplitter()
        .convert(stdout)
        .map((String line) => line.trim())
        .where((String line) => line.isNotEmpty)
        .toList(growable: false);
    for (int i = lines.length - 1; i >= 0; i--) {
      final String line = lines[i];
      if (!line.startsWith('{')) continue;
      try {
        final Object? decoded = jsonDecode(line);
        if (decoded is! Map<String, dynamic>) continue;
        final List<dynamic> rawFiles =
            decoded['changedFiles'] as List<dynamic>? ?? const <dynamic>[];
        return AntigravityRepairResult(
          ok: decoded['ok'] == true,
          fixed: decoded['fixed'] == true,
          modelUsed: decoded['modelUsed'] as String? ?? '',
          fallbackUsed: decoded['fallbackUsed'] == true,
          conversationId: decoded['conversationId'] as String? ?? '',
          changedFiles: rawFiles
              .whereType<String>()
              .where((String item) => item.trim().isNotEmpty)
              .toList(growable: false),
          summary: decoded['summary'] as String? ?? '',
          appleLoginRequired: decoded['appleLoginRequired'] == true,
          error: decoded['error'] as String? ?? '',
          reportPath: decoded['reportPath'] as String? ?? '',
          primaryError: decoded['primaryError'] as String? ?? '',
        );
      } on FormatException {
        continue;
      }
    }
    return null;
  }
}

abstract final class AntigravityRepairFallback {
  AntigravityRepairFallback._();

  static const String defaultPrimaryModel =
      AutoDebugModelPrefs.defaultPrimaryModel;
  static const String defaultFallbackModel =
      AutoDebugModelPrefs.defaultFallbackModel;

  static String? resolveScriptPath() {
    final String home = Platform.environment['HOME'] ?? '';
    final List<String> candidates = <String>[];
    if (home.isNotEmpty) {
      final Link dfDeployLink = Link('$home/.local/bin/df-deploy');
      if (dfDeployLink.existsSync()) {
        try {
          final String target = dfDeployLink.resolveSymbolicLinksSync();
          final String sibling =
              '${File(target).parent.path}/antigravity_repair.py';
          candidates.add(sibling);
        } catch (_) {}
      }
      candidates.add(
        '$home/appDev/devtool/17AppDelete/tools/df-deploy/antigravity_repair.py',
      );
    }
    for (final String path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  static String resolvePythonPath() {
    for (final String candidate in const <String>[
      '/opt/homebrew/bin/python3',
      '/usr/local/bin/python3',
      '/usr/bin/python3',
    ]) {
      if (File(candidate).existsSync()) return candidate;
    }
    return 'python3';
  }

  static Future<ProcessResult> _defaultRunner(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  }) => Process.run(executable, arguments, workingDirectory: workingDirectory);

  static Future<AntigravityRepairResult> run({
    required String projectRoot,
    required String jobTitle,
    required String sessionId,
    required String onlyChatError,
    required String initialPrompt,
    String? repairReportPath,
    String? backlogEntryId,
    String primaryModel = defaultPrimaryModel,
    String fallbackModel = defaultFallbackModel,
    Duration timeout = const Duration(minutes: 10),
    AntigravityProcessRunner? processRunner,
    String? scriptPathOverride,
    String? pythonPathOverride,
  }) async {
    final String? scriptPath = scriptPathOverride ?? resolveScriptPath();
    if (scriptPath == null || !File(scriptPath).existsSync()) {
      return AntigravityRepairResult.failure(
        'antigravity_repair.py 스크립트를 찾을 수 없습니다.',
        modelUsed: primaryModel,
      );
    }

    final String pythonPath = pythonPathOverride ?? resolvePythonPath();
    final AntigravityProcessRunner runner = processRunner ?? _defaultRunner;
    File? promptFile;
    try {
      promptFile = File(
        '${Directory.systemTemp.path}/deletefix_agy_prompt_${DateTime.now().microsecondsSinceEpoch}.txt',
      );
      await promptFile.writeAsString(initialPrompt, flush: true);

      final List<String> args = <String>[
        scriptPath,
        'repair-one',
        '--project-root',
        projectRoot,
        '--job-title',
        jobTitle,
        '--session-id',
        sessionId,
        '--error',
        onlyChatError,
        '--prompt-file',
        promptFile.path,
        if (repairReportPath != null && repairReportPath.isNotEmpty) ...<String>[
          '--report-path',
          repairReportPath,
        ],
        if (backlogEntryId != null && backlogEntryId.isNotEmpty) ...<String>[
          '--backlog-entry-id',
          backlogEntryId,
        ],
        '--primary-model',
        primaryModel,
        '--primary-effort',
        (await AutoDebugModelPrefs.load()).primaryEffort,
        '--fallback-model',
        fallbackModel,
        '--no-trigger-build',
        '--json',
      ];

      final ProcessResult result = await runner(
        pythonPath,
        args,
        workingDirectory: projectRoot,
      ).timeout(timeout);

      final AntigravityRepairResult? parsed =
          AntigravityRepairResult.tryParseStdout('${result.stdout}');
      if (parsed != null) return parsed;

      final String stderrText = '${result.stderr}'.trim();
      final String stdoutText = '${result.stdout}'.trim();
      final String detail = stderrText.isNotEmpty
          ? stderrText
          : (stdoutText.isNotEmpty ? stdoutText : 'exit ${result.exitCode}');
      return AntigravityRepairResult.failure(
        'Antigravity 실행 결과를 파싱하지 못했습니다: $detail',
        modelUsed: primaryModel,
      );
    } catch (error) {
      return AntigravityRepairResult.failure(
        'Antigravity 자동 디버깅 실행 실패: $error',
        modelUsed: primaryModel,
      );
    } finally {
      if (promptFile != null) {
        try {
          if (await promptFile.exists()) await promptFile.delete();
        } catch (_) {}
      }
    }
  }
}
