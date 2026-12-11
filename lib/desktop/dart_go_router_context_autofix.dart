import 'dart:io';

import 'package:flutter/foundation.dart';

import 'dart_compile_autofix.dart';
import 'failure_patterns.dart';
import 'silent_log.dart';

/// Restores `context.push` / `go` / `pop` when [go_router] extension import is
/// missing, or routes via a project `*Navigation.push(..., from: context)` helper
/// (overlay outside GoRouter shell — common in Isle-like apps).
abstract final class DartGoRouterContextAutofix {
  DartGoRouterContextAutofix._();

  static final RegExp _undefinedContextMethodRe = RegExp(
    r"The method '(push|go|pop)' isn't defined for the type 'BuildContext'",
  );

  static final RegExp _contextNavCallRe = RegExp(
    r'context\.(push|go|pop)\(',
  );

  static final RegExp _navWrapperClassRe = RegExp(
    r'class\s+(\w+)\s*\{[\s\S]*?static\s+bool\s+push\s*\(',
  );

  static bool isEligible(String logText) =>
      failureLogLooksLikeDartGoRouterContextExtension(logText);

  static Future<bool> attempt({
    required String projectRoot,
    required String logText,
    required void Function(String line) log,
  }) async {
    if (!isEligible(logText)) return false;

    final List<DartCompileDiagnostic> diags =
        DartCompileAutofix.parseDiagnostics(logText);
    if (diags.isEmpty) return false;

    final bool hasGoRouter = await _pubspecDeclaresGoRouter(projectRoot);
    final _NavWrapper? wrapper =
        hasGoRouter ? await _discoverNavWrapper(projectRoot) : null;

    var changed = false;
    final Set<String> touched = <String>{};

    for (final DartCompileDiagnostic d in diags) {
      if (!_undefinedContextMethodRe.hasMatch(d.message)) continue;
      if (touched.length >= 4) break;

      final File file = _resolve(projectRoot, d.filePath);
      if (!await file.exists()) continue;
      if (!file.path.contains('${Platform.pathSeparator}lib${Platform.pathSeparator}')) {
        continue;
      }

      final List<String> lines = await file.readAsString().then(
            (String s) => s.split('\n'),
          );
      final int idx = d.line - 1;
      if (idx < 0 || idx >= lines.length) continue;
      if (!_contextNavCallRe.hasMatch(lines[idx])) continue;

      String? nextLine;
      String? importToAdd;

      if (wrapper != null) {
        nextLine = _patchLineToNavWrapper(lines[idx], wrapper.className);
        importToAdd = _relativeImportPath(
          importerFile: file.path,
          targetFile: wrapper.absPath,
        );
      } else if (hasGoRouter) {
        nextLine = lines[idx];
        importToAdd = "package:go_router/go_router.dart";
      } else {
        continue;
      }

      if (nextLine == null) continue;

      var content = lines.join('\n');
      if (nextLine != lines[idx]) {
        lines[idx] = nextLine;
        content = lines.join('\n');
      }

      if (importToAdd != null && !_hasImport(content, importToAdd)) {
        content = _insertImport(content, importToAdd);
      }

      if (content == await file.readAsString()) continue;

      await file.writeAsString(content);
      touched.add(d.filePath);
      changed = true;
      log(
        wrapper != null
            ? '▌ 자동 수리: `context.${_methodFromMessage(d.message)}` → '
                '`${wrapper.className}.…(from: context)` @ ${d.filePath}:${d.line}'
            : '▌ 자동 수리: `package:go_router/go_router.dart` import 추가 '
                '@ ${d.filePath}:${d.line}',
      );
    }

    if (changed) {
      await SilentLog.info(
        'dart_go_router_context_autofix',
        'patched files=${touched.join(",")}',
      );
    }
    return changed;
  }

  @visibleForTesting
  static String? patchLineToNavWrapper(String line, String wrapperClass) {
    return _patchLineToNavWrapper(line, wrapperClass);
  }

  static String? _patchLineToNavWrapper(String line, String wrapperClass) {
    final RegExp pushGo = RegExp(r'context\.(push|go)\(([^)]+)\)');
    final RegExpMatch? m = pushGo.firstMatch(line);
    if (m != null) {
      final String method = m.group(1)!;
      final String args = m.group(2)!.trim();
      return line.replaceRange(
        m.start,
        m.end,
        '$wrapperClass.$method($args, from: context)',
      );
    }
    final RegExp pop = RegExp(r'context\.pop\(([^)]*)\)');
    final RegExpMatch? pm = pop.firstMatch(line);
    if (pm != null) {
      final String args = pm.group(1)!.trim();
      if (args.isEmpty) {
        return line.replaceRange(
          pm.start,
          pm.end,
          '$wrapperClass.pop(from: context)',
        );
      }
      return line.replaceRange(
        pm.start,
        pm.end,
        '$wrapperClass.pop($args, from: context)',
      );
    }
    return null;
  }

  static String _methodFromMessage(String message) {
    final RegExpMatch? m = _undefinedContextMethodRe.firstMatch(message);
    return m?.group(1) ?? 'push';
  }

  static Future<bool> _pubspecDeclaresGoRouter(String projectRoot) async {
    final File pubspec = File('$projectRoot/pubspec.yaml');
    if (!await pubspec.exists()) return false;
    final String body = await pubspec.readAsString();
    return body.contains('go_router:');
  }

  static Future<_NavWrapper?> _discoverNavWrapper(String projectRoot) async {
    final Directory lib = Directory('$projectRoot/lib');
    if (!await lib.exists()) return null;
    try {
      await for (final FileSystemEntity e in lib.list(recursive: true)) {
        if (e is! File || !e.path.endsWith('.dart')) continue;
        if (!e.path.contains('${Platform.pathSeparator}navigation${Platform.pathSeparator}')) {
          continue;
        }
        final String content = await e.readAsString();
        if (!content.contains('GoRouter')) continue;
        final RegExpMatch? m = _navWrapperClassRe.firstMatch(content);
        if (m == null) continue;
        return _NavWrapper(className: m.group(1)!, absPath: e.path);
      }
    } catch (_) {}
    return null;
  }

  static bool _hasImport(String content, String importPath) {
    if (importPath.startsWith('package:')) {
      return content.contains("import '$importPath'") ||
          content.contains('import "$importPath"');
    }
    return content.contains("import '$importPath'") ||
        content.contains('import "$importPath"');
  }

  static String _insertImport(String content, String importPath) {
    final String stmt = importPath.startsWith('package:')
        ? "import '$importPath';"
        : "import '$importPath';";
    final RegExp material = RegExp(
      r"^import 'package:flutter/material.dart';$",
      multiLine: true,
    );
    final Match? mm = material.firstMatch(content);
    if (mm != null) {
      return content.replaceRange(mm.end, mm.end, '\n$stmt');
    }
    final int shebang = content.indexOf('\n');
    if (shebang < 0) return '$content\n$stmt\n';
    return '${content.substring(0, shebang + 1)}$stmt\n${content.substring(shebang + 1)}';
  }

  static String _relativeImportPath({
    required String importerFile,
    required String targetFile,
  }) {
    final String fromDir = File(importerFile).parent.path;
    final List<String> from = Directory(fromDir).uri.pathSegments;
    final List<String> to = File(targetFile).uri.pathSegments;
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
      File(targetFile).uri.pathSegments.last,
    ];
    return parts.join('/');
  }

  static File _resolve(String projectRoot, String pathInLog) {
    if (pathInLog.startsWith('/')) return File(pathInLog);
    return File('$projectRoot/$pathInLog');
  }
}

class _NavWrapper {
  const _NavWrapper({required this.className, required this.absPath});

  final String className;
  final String absPath;
}
