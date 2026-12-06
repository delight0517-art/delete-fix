import 'dart:io';

import '../ai/ai_api_service.dart';
import '../ai/ai_models.dart';
import '../ai/ai_storage_service.dart';

/// Extracts a Swift compiler error location from a raw xcodebuild log line.
class SwiftCompilerError {
  const SwiftCompilerError({
    required this.filePath,
    required this.line,
    required this.column,
    required this.message,
  });

  final String filePath; // absolute path
  final int line;        // 1-based
  final int column;      // 1-based
  final String message;  // human-readable error text

  @override
  String toString() => '$filePath:$line:$column: error: $message';
}

/// Parses **all** `error:` entries from an xcodebuild log and returns the
/// deduplicated list sorted by file + line.
List<SwiftCompilerError> parseSwiftCompilerErrors(String logText) {
  // Matches lines like:
  //   /abs/path/Foo.swift:195:12: error: Type 'X' has no member 'Y'
  // Also the shorter form emitted by Flutter's build wrapper:
  //   Swift Compiler Error (Xcode): Type 'X' has no member 'Y'
  //   /abs/path/Foo.swift:195:12
  final RegExp inlineRe = RegExp(
    r'(/[^\s:]+\.swift):(\d+):(\d+):\s*error:\s*(.+)',
  );
  final RegExp flutterHeaderRe = RegExp(
    r'Swift Compiler Error \(Xcode\):\s*(.+)',
  );
  final RegExp flutterLocRe = RegExp(
    r'^(/[^\s:]+\.swift):(\d+):(\d+)\s*$',
  );

  final Set<String> seen = <String>{};
  final List<SwiftCompilerError> results = <SwiftCompilerError>[];
  final List<String> lines = logText.split('\n');
  String? pendingFlutterMsg;

  void addError(String filePath, int lineNum, int colNum, String message) {
    final String key = '$filePath:$lineNum:$message';
    if (seen.add(key) && lineNum > 0) {
      results.add(SwiftCompilerError(
        filePath: filePath,
        line: lineNum,
        column: colNum,
        message: message,
      ));
    }
  }

  for (final String rawLine in lines) {
    final String line = rawLine.trim();
    final RegExpMatch? m = inlineRe.firstMatch(line);
    if (m != null) {
      pendingFlutterMsg = null;
      addError(
        m.group(1)!,
        int.tryParse(m.group(2)!) ?? 0,
        int.tryParse(m.group(3)!) ?? 0,
        m.group(4)!.trim(),
      );
      continue;
    }

    final RegExpMatch? header = flutterHeaderRe.firstMatch(line);
    if (header != null) {
      pendingFlutterMsg = header.group(1)!.trim();
      continue;
    }

    if (pendingFlutterMsg != null) {
      final RegExpMatch? loc = flutterLocRe.firstMatch(line);
      if (loc != null) {
        addError(
          loc.group(1)!,
          int.tryParse(loc.group(2)!) ?? 0,
          int.tryParse(loc.group(3)!) ?? 0,
          pendingFlutterMsg,
        );
        pendingFlutterMsg = null;
      } else if (line.isEmpty ||
          line.startsWith('Encountered error') ||
          line.startsWith('Failed to build')) {
        pendingFlutterMsg = null;
      } else {
        pendingFlutterMsg = '$pendingFlutterMsg $line';
      }
    }
  }

  results.sort((SwiftCompilerError a, SwiftCompilerError b) {
    final int fc = a.filePath.compareTo(b.filePath);
    if (fc != 0) return fc;
    return a.line.compareTo(b.line);
  });

  return results;
}

/// Reads [contextLines] lines above and below [centerLine] from [filePath].
/// Returns the text and the first-line index (1-based) of the window.
({String snippet, int firstLine, int lastLine}) extractFileContext({
  required String filePath,
  required int centerLine,
  int contextLines = 25,
}) {
  final File f = File(filePath);
  if (!f.existsSync()) {
    return (snippet: '', firstLine: centerLine, lastLine: centerLine);
  }
  final List<String> lines = f.readAsLinesSync();
  final int total = lines.length;
  final int first = (centerLine - 1 - contextLines).clamp(0, total - 1);
  final int last = (centerLine - 1 + contextLines).clamp(0, total - 1);

  final StringBuffer buf = StringBuffer();
  for (int i = first; i <= last; i++) {
    buf.writeln('${i + 1}: ${lines[i]}');
  }
  return (snippet: buf.toString(), firstLine: first + 1, lastLine: last + 1);
}

/// Main entry point called by [BuildAutoFixRegistry].
///
/// Finds Swift compiler errors in [logText], asks the configured AI to fix
/// each one, applies the minimal patch (only the lines that changed), and
/// writes a `.bak` file beside each edited source file.
///
/// Returns `null` on success, or a short failure reason string.
Future<String?> fixSwiftCompilerErrorsWithAi({
  required String logText,
  required String projectRoot,
  void Function(String)? log,
}) async {
  final void Function(String) put = log ?? (_) {};

  // 1. Check if a model + key is configured.
  final bool hasKey = await AiStorageService.instance.hasAnyKey();
  if (!hasKey) {
    put('▌ ℹ AI Swift 자동 수정: AI 설정에 API 키가 없어요. '
        '앱 설정 → AI 탭에서 Anthropic / OpenAI / Google 키를 저장하세요.');
    return 'no_api_key';
  }

  // 2. Parse errors.
  final List<SwiftCompilerError> errors = parseSwiftCompilerErrors(logText);
  if (errors.isEmpty) {
    put('▌ ℹ AI Swift 자동 수정: 로그에서 .swift 컴파일 에러를 찾지 못했어요.');
    return 'no_swift_errors_parsed';
  }

  // Group errors by file so we patch each file once.
  final Map<String, List<SwiftCompilerError>> byFile =
      <String, List<SwiftCompilerError>>{};
  for (final SwiftCompilerError e in errors) {
    (byFile[e.filePath] ??= <SwiftCompilerError>[]).add(e);
  }

  // Prefer the first error's model; fall back to storage default.
  final String model = await AiStorageService.instance.getDefaultModelId();

  int patchedCount = 0;

  for (final MapEntry<String, List<SwiftCompilerError>> entry
      in byFile.entries) {
    final String filePath = entry.key;
    final List<SwiftCompilerError> fileErrors = entry.value;

    // Only proceed if the file exists and is inside the project root (safety).
    if (!filePath.startsWith(projectRoot)) {
      put('▌ ⚠ $filePath — 프로젝트 루트 밖이므로 건너뜁니다.');
      continue;
    }
    final File srcFile = File(filePath);
    if (!srcFile.existsSync()) {
      put('▌ ⚠ $filePath — 파일을 찾지 못했어요.');
      continue;
    }

    // Use the first (usually only) error in this file for context center.
    final SwiftCompilerError primary = fileErrors.first;
    final String shortName = filePath.split('/').last;

    put('▌ 🤖 AI Swift 자동 수정 시작: $shortName:${primary.line}');
    put('▌   에러: ${primary.message}');

    final ({String snippet, int firstLine, int lastLine}) ctx =
        extractFileContext(filePath: filePath, centerLine: primary.line);

    if (ctx.snippet.isEmpty) {
      put('▌ ⚠ 파일을 읽지 못했어요 — 건너뜁니다.');
      continue;
    }

    // Build the prompt.
    final String allErrors = fileErrors
        .map((SwiftCompilerError e) => '  - 줄 ${e.line}: ${e.message}')
        .join('\n');

    final String userMessage = '''
다음 Swift 파일($shortName)에서 xcodebuild 컴파일 에러가 발생했습니다.

[에러 목록]
$allErrors

[코드 컨텍스트 — ${ctx.firstLine}~${ctx.lastLine}번 줄]
```swift
${ctx.snippet}
```

이 코드의 **${ctx.firstLine}~${ctx.lastLine}번 줄 전체** 를 에러가 사라지도록 수정해서,
반드시 ```swift ... ``` 블록 하나로만 응답하세요.
블록 안의 내용은 입력과 **동일한 줄 수와 순서** 를 유지하면서 필요한 부분만 바꿔야 합니다.
설명·주석은 코드 블록 밖에만 적어도 됩니다.
''';

    const String systemPrompt =
        '너는 시니어 iOS/macOS Swift 개발자야. '
        'Apple SDK API 변경, 접근 제어 오류, 타입 불일치 같은 컴파일 에러를 '
        '최소 변경으로 수정하는 전문가야. '
        '절대로 불필요한 리팩터링을 하지 말고, 요청한 코드 블록 범위 내에서만 수정해.';

    put('▌   모델에게 수정 요청 중… ($model)');
    final ApiResponse resp = await AiApiService.instance.sendMessage(
      model: model,
      systemPrompt: systemPrompt,
      messages: <ApiMessage>[ApiMessage(role: 'user', content: userMessage)],
      maxTokens: 2048,
      promptId: 'swift_compiler_ai_fix',
      promptTitle: 'Swift 컴파일 에러 자동 수정',
    );

    if (!resp.success) {
      put('▌ ✗ AI 응답 실패: ${resp.error}');
      continue;
    }

    // Extract the ```swift block from the response.
    final String? fixedSnippet = _extractSwiftBlock(resp.text);
    if (fixedSnippet == null || fixedSnippet.trim().isEmpty) {
      put('▌ ✗ AI가 코드 블록을 반환하지 않았어요. 응답: ${resp.text.substring(0, resp.text.length.clamp(0, 200))}');
      continue;
    }

    // Apply patch: replace lines firstLine..lastLine with the AI's output.
    final bool patched = await _applyLinePatch(
      filePath: filePath,
      firstLine: ctx.firstLine,
      lastLine: ctx.lastLine,
      replacement: fixedSnippet,
      put: put,
    );
    if (patched) {
      patchedCount++;
      put('▌ ✓ $shortName 패치 완료 '
          '(in=${resp.inputTokens} out=${resp.outputTokens} '
          '\$${resp.costUsd.toStringAsFixed(4)})');
    }
  }

  if (patchedCount == 0) {
    return 'ai_produced_no_patches';
  }
  return null; // success
}

/// Replaces lines [firstLine]..[lastLine] (1-based, inclusive) in [filePath]
/// with [replacement] text. Writes a `.bak.<timestamp>` backup first.
Future<bool> _applyLinePatch({
  required String filePath,
  required int firstLine,
  required int lastLine,
  required String replacement,
  required void Function(String) put,
}) async {
  try {
    final File f = File(filePath);
    final String original = await f.readAsString();
    final List<String> lines = original.split('\n');

    // Backup.
    final String bakPath = '$filePath.bak.${DateTime.now().millisecondsSinceEpoch}';
    await File(bakPath).writeAsString(original);
    put('▌   백업: $bakPath');

    // Replace the window (0-based indices).
    final int idx0 = firstLine - 1;
    final int idx1 = lastLine - 1;
    final List<String> replacementLines = replacement.split('\n');

    // Remove trailing empty line that split() adds for content ending in \n.
    if (replacementLines.isNotEmpty && replacementLines.last.isEmpty) {
      replacementLines.removeLast();
    }

    final List<String> newLines = <String>[
      ...lines.sublist(0, idx0),
      ...replacementLines,
      if (idx1 + 1 < lines.length) ...lines.sublist(idx1 + 1),
    ];

    await f.writeAsString(newLines.join('\n'));
    return true;
  } catch (e) {
    put('▌ ✗ 파일 쓰기 실패: $e');
    return false;
  }
}

/// Extracts the content of the first ```swift ... ``` block in [text].
/// Falls back to any ``` ... ``` block if no language tag is present.
String? _extractSwiftBlock(String text) {
  final RegExp tagged = RegExp(r'```swift\s*\n([\s\S]*?)\n```');
  final RegExpMatch? m1 = tagged.firstMatch(text);
  if (m1 != null) return m1.group(1);

  final RegExp plain = RegExp(r'```\s*\n([\s\S]*?)\n```');
  final RegExpMatch? m2 = plain.firstMatch(text);
  if (m2 != null) return m2.group(1);

  return null;
}
