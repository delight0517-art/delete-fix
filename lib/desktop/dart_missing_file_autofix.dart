import 'dart:io';

import 'package:flutter/foundation.dart';

import 'failure_patterns.dart';
import 'silent_log.dart';

/// Recovers `Error when reading '…dart': No such file or directory` when safe.
///
/// This is **not** business-logic repair — only:
///   · same basename exists elsewhere → fix import path
///   · missing file → minimal stub so the user/Cursor can fill in real code
abstract final class DartMissingFileAutofix {
  DartMissingFileAutofix._();

  static final RegExp _missingFileRe = RegExp(
    r"Error when reading '([^']+\.dart)': No such file or directory",
  );

  static final RegExp _importerLineRe = RegExp(
    r'^(lib/[^\s:]+\.dart):(\d+):(\d+):\s*Error:',
    multiLine: true,
  );

  static final RegExp _undefinedGetterRe = RegExp(
    r"The getter '([A-Z][A-Za-z0-9_]*)' isn't defined",
  );

  static bool isEligible(String logText) =>
      failureLogLooksLikeDartMissingImportFile(logText);

  @visibleForTesting
  static String? parseMissingRelativePath(String logText) {
    final RegExpMatch? m = _missingFileRe.firstMatch(logText);
    return m?.group(1)?.trim();
  }

  @visibleForTesting
  static String? parseImporterRelativePath(String logText) {
    for (final RegExpMatch m in _importerLineRe.allMatches(logText)) {
      final String? path = m.group(1);
      if (path == null) continue;
      if (_missingFileRe.hasMatch(logText) &&
          logText.contains("Error when reading '$path'")) {
        continue;
      }
      return path;
    }
    return null;
  }

  static List<String> parseAllMissingRelativePaths(String logText) {
    return _missingFileRe
        .allMatches(logText)
        .map((RegExpMatch m) => m.group(1)?.trim())
        .whereType<String>()
        .toSet()
        .toList();
  }

  @visibleForTesting
  static String? parseImporterForMissing(String logText, String missingRel) {
    final RegExp re = RegExp(
      r"^(lib/[^\s:]+\.dart):\d+:\d+:\s*Error:.*Error when reading '"
      '${RegExp.escape(missingRel)}'
      r"'",
      multiLine: true,
    );
    return re.firstMatch(logText)?.group(1);
  }

  static Future<({bool changed, List<String> fixes})> attempt({
    required String projectRoot,
    required String logText,
    required void Function(String line) log,
  }) async {
    return attemptAll(
      projectRoot: projectRoot,
      logText: logText,
      log: log,
    );
  }

  static Future<({bool changed, List<String> fixes})> attemptAll({
    required String projectRoot,
    required String logText,
    required void Function(String line) log,
    int maxPasses = 8,
  }) async {
    final List<String> fixes = <String>[];
    bool anyChanged = false;
    final List<String> missingPaths =
        parseAllMissingRelativePaths(logText);
    if (missingPaths.isEmpty) {
      return (changed: false, fixes: fixes);
    }

    int passes = 0;
    for (final String missingRel in missingPaths) {
      if (passes >= maxPasses) break;
      passes++;
      final ({bool changed, List<String> fixes}) one = await _attemptOne(
        projectRoot: projectRoot,
        logText: logText,
        missingRel: missingRel,
        log: log,
      );
      if (one.changed) {
        anyChanged = true;
        fixes.addAll(one.fixes);
      }
    }
    return (changed: anyChanged, fixes: fixes);
  }

  static Future<({bool changed, List<String> fixes})> _attemptOne({
    required String projectRoot,
    required String logText,
    required String missingRel,
    required void Function(String line) log,
  }) async {

    final String missingAbs = _resolve(projectRoot, missingRel);
    if (await File(missingAbs).exists()) {
      return (changed: false, fixes: const <String>[]);
    }

    final String basename = missingRel.split('/').last;
    final String? importerRel =
        parseImporterForMissing(logText, missingRel) ??
            parseImporterRelativePath(logText) ??
            _guessImporterFromLog(logText);
    final String? alternate =
        await _findLibFileByBasename(projectRoot, basename);

    final List<String> fixes = <String>[];

    if (alternate != null && importerRel != null) {
      final String? newImport = _relativeImportPath(
        importerFile: _resolve(projectRoot, importerRel),
        targetFile: alternate,
      );
      if (newImport != null) {
        final bool ok = await _patchImportInFile(
          file: File(_resolve(projectRoot, importerRel)),
          oldBasename: basename,
          newImport: newImport,
        );
        if (ok) {
          fixes.add('import 경로 수정: $importerRel → $newImport');
          log(
            '▌ 자동 수리: `$basename` 파일은 다른 위치에 있어요 — import 를 고쳤습니다.',
          );
          await SilentLog.info(
            'dart_missing_file_autofix',
            'import_repath $importerRel -> $newImport',
          );
          return (changed: true, fixes: fixes);
        }
      }
    }

    final Set<String> symbols = _collectStubSymbols(logText);
    final String stubBody = _buildStub(missingRel, symbols);
    final File out = File(missingAbs);
    await out.parent.create(recursive: true);
    await out.writeAsString(stubBody);
    fixes.add('stub 생성: $missingRel');
    log(
      '▌ 자동 수리: 누락된 `$missingRel` 에 **임시 스텁**을 만들었어요. '
      'Cursor에서 실제 구현으로 바꾼 뒤 다시 빌드하세요.',
    );
    log('▌ ⚠ Delete Fix는 앱 비즈니스 로직을 추측하지 않습니다 — 스텁만 넣었어요.');
    await SilentLog.info(
      'dart_missing_file_autofix',
      'stub_created path=$missingRel symbols=${symbols.join(",")}',
    );
    return (changed: true, fixes: fixes);
  }

  static String? _guessImporterFromLog(String logText) {
    final RegExp importHint = RegExp(
      r"^(lib/[^\s:]+\.dart):\d+:\d+: Error:",
      multiLine: true,
    );
    for (final RegExpMatch m in importHint.allMatches(logText)) {
      return m.group(1);
    }
    return null;
  }

  static Set<String> _collectStubSymbols(String logText) {
    final Set<String> out = <String>{};
    for (final RegExpMatch m in _undefinedGetterRe.allMatches(logText)) {
      final String? s = m.group(1);
      if (s != null && s.length > 2) out.add(s);
    }
    final String? base = parseMissingRelativePath(logText);
    if (base != null) {
      final String name = base.split('/').last.replaceAll('.dart', '');
      final String className = _fileBaseToClassName(name);
      out.add(className);
    }
    return out;
  }

  static String _buildStub(String missingRel, Set<String> symbols) {
    final StringBuffer b = StringBuffer();
    b.writeln('// Delete Fix auto-stub — REPLACE with real implementation.');
    b.writeln('// Missing file: $missingRel');
    b.writeln('// Generated: ${DateTime.now().toIso8601String()}');
    b.writeln();

    if (symbols.isEmpty) {
      final String name = missingRel.split('/').last.replaceAll('.dart', '');
      symbols.add(_fileBaseToClassName(name));
    }

    for (final String sym in symbols) {
      if (sym.endsWith('Message') ||
          sym.endsWith('Model') ||
          sym.endsWith('State')) {
        b.writeln('class $sym {');
        b.writeln('  const $sym();');
        b.writeln('}');
        b.writeln();
      } else {
        b.writeln('class $sym {');
        b.writeln('  const $sym();');
        b.writeln('}');
        b.writeln();
      }
    }
    return b.toString();
  }

  static String _fileBaseToClassName(String snake) {
    final List<String> parts = snake.split('_');
    return parts
        .map(
          (String p) => p.isEmpty
              ? ''
              : '${p[0].toUpperCase()}${p.substring(1)}',
        )
        .join();
  }

  static Future<String?> _findLibFileByBasename(
    String projectRoot,
    String basename,
  ) async {
    final Directory lib = Directory('$projectRoot/lib');
    if (!await lib.exists()) return null;
    try {
      await for (final FileSystemEntity e in lib.list(recursive: true)) {
        if (e is! File) continue;
        if (e.uri.pathSegments.last == basename) {
          return e.path;
        }
      }
    } catch (_) {}
    return null;
  }

  static String? _relativeImportPath({
    required String importerFile,
    required String targetFile,
  }) {
    try {
      final String fromDir = File(importerFile).parent.path;
      final String rel = _relativePath(fromDir, targetFile);
      if (!rel.endsWith('.dart')) return null;
      return rel.startsWith('package:') ? null : rel;
    } catch (_) {
      return null;
    }
  }

  static String _relativePath(String fromDir, String toFile) {
    final List<String> from = Directory(fromDir).uri.pathSegments;
    final List<String> to = File(toFile).uri.pathSegments;
    from.removeLast();
    to.removeLast();
    var i = 0;
    while (i < from.length && i < to.length && from[i] == to[i]) {
      i++;
    }
    final int ups = from.length - i;
    final List<String> parts = <String>[
      for (int j = 0; j < ups; j++) '..',
      ...to.sublist(i),
      File(toFile).uri.pathSegments.last,
    ];
    return parts.join('/');
  }

  static Future<bool> _patchImportInFile({
    required File file,
    required String oldBasename,
    required String newImport,
  }) async {
    if (!await file.exists()) return false;
    final String content = await file.readAsString();
    final RegExp importRe = RegExp(
      r"import\s+'[^']*" + RegExp.escape(oldBasename) + r"'",
    );
    if (!importRe.hasMatch(content)) return false;
    final String next = content.replaceFirst(
      importRe,
      "import '$newImport'",
    );
    if (next == content) return false;
    await file.writeAsString(next);
    return true;
  }

  static String _resolve(String projectRoot, String rel) {
    if (rel.startsWith('/')) return rel;
    return '$projectRoot/$rel';
  }
}
