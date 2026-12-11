import 'dart:io';

import 'package:flutter/foundation.dart';

import 'dart_go_router_context_autofix.dart';
import 'dart_material_icon_autofix.dart';
import 'dart_missing_file_autofix.dart';
import 'failure_patterns.dart';
import 'flutter_ios_space_safe_build_link.dart';
import 'silent_log.dart';

/// One analyzer/compiler diagnostic extracted from build log text.
class DartCompileDiagnostic {
  const DartCompileDiagnostic({
    required this.filePath,
    required this.line,
    required this.column,
    required this.message,
  });

  final String filePath;
  final int line;
  final int column;
  final String message;
}

/// Result of applying safe source patches for known Dart type errors.
class DartCompileAutofixResult {
  const DartCompileAutofixResult({
    required this.changed,
    this.filesTouched = const <String>[],
    this.fixesApplied = const <String>[],
  });

  final bool changed;
  final List<String> filesTouched;
  final List<String> fixesApplied;
}

/// Rule-based Dart compile auto-repair (no API key).
///
/// Today:
///   · **nullable → non-nullable assignment** (`String` → `String?`)
///   · **shell `$(…)` in Dart strings** (`$(find` → `\$(find`)
///   · **missing Material icon** (`Icons.headphones_off` → `Icons.headset_off`)
abstract final class DartCompileAutofix {
  DartCompileAutofix._();

  static final RegExp _logLineRe = RegExp(
    r'^([^:\s]+\.dart):(\d+):(\d+):\s*Error:\s*(.+)$',
    multiLine: true,
  );

  static final RegExp _nullableToNonNullableRe = RegExp(
    r"A value of type '([^']+)' can't be assigned to a variable of type '([^']+)'\.",
  );

  static final RegExp _unescapedDollarParenRe = RegExp(r'(?<!\\)\$\(');

  static bool isEligible(String logText) =>
      failureLogLooksLikeFlutterDartCompileError(logText) &&
      (failureLogLooksLikeDartNullableTypeMismatch(logText) ||
          failureLogLooksLikeDartStringDollarEscape(logText) ||
          failureLogLooksLikeDartMissingMaterialIcon(logText) ||
          failureLogLooksLikeDartMissingImportFile(logText) ||
          failureLogLooksLikeDartGoRouterContextExtension(logText));

  /// Parses diagnostics, patches [projectRoot]/lib when safe, returns true if
  /// anything changed (caller should re-run analyze / build).
  static Future<bool> attemptRecovery({
    required String projectRoot,
    required String logText,
    required void Function(String line) log,
    int maxFiles = 4,
  }) async {
    if (DartMissingFileAutofix.isEligible(logText)) {
      final ({bool changed, List<String> fixes}) missing =
          await DartMissingFileAutofix.attemptAll(
        projectRoot: projectRoot,
        logText: logText,
        log: log,
      );
      if (missing.changed) {
        for (final String fix in missing.fixes) {
          log('▌   · $fix');
        }
        await _syncMirrorLibAfterCanonicalEdit(
          projectRoot: projectRoot,
          log: log,
        );
        log('▌ ↻ 파일 수리됨 — **재설치/Terminal 빌드**를 한 번 더 시도하세요.');
        return true;
      }
    }

    if (DartGoRouterContextAutofix.isEligible(logText)) {
      final bool routerFixed = await DartGoRouterContextAutofix.attempt(
        projectRoot: projectRoot,
        logText: logText,
        log: log,
      );
      if (routerFixed) {
        log('▌ ↻ go_router / Navigation 래퍼 수리됨 — **Terminal 빌드**를 한 번 더 시도하세요.');
        return true;
      }
    }

    final DartCompileAutofixResult r = await applyFixes(
      projectRoot: projectRoot,
      logText: logText,
      maxFiles: maxFiles,
    );
    if (!r.changed) {
      log(
        '▌ 자동 코딩 수리: 적용할 수 있는 안전한 패치가 없었어요 '
        '(수동으로 `flutter analyze` 후 수정).',
      );
      return false;
    }
    log('▌ ─── Delete Fix 자동 코딩 수리 ───');
    for (final String fix in r.fixesApplied) {
      log('▌   · $fix');
    }
    for (final String f in r.filesTouched.take(6)) {
      log('▌   · $f');
    }
    log(
      '▌ ${r.filesTouched.length}개 파일 수정 — '
      '**빌드를 한 번 더** 시도합니다.',
    );
    await SilentLog.info(
      'dart_compile_autofix',
      'patched files=${r.filesTouched.length} fixes=${r.fixesApplied.length}',
    );
    return true;
  }

  @visibleForTesting
  static List<DartCompileDiagnostic> parseDiagnostics(String logText) {
    final List<DartCompileDiagnostic> out = <DartCompileDiagnostic>[];
    for (final RegExpMatch m in _logLineRe.allMatches(logText)) {
      final String? path = m.group(1);
      final String? lineStr = m.group(2);
      final String? colStr = m.group(3);
      final String? msg = m.group(4);
      if (path == null ||
          lineStr == null ||
          colStr == null ||
          msg == null ||
          msg.trim().isEmpty) {
        continue;
      }
      out.add(
        DartCompileDiagnostic(
          filePath: path,
          line: int.tryParse(lineStr) ?? 0,
          column: int.tryParse(colStr) ?? 0,
          message: msg.trim(),
        ),
      );
    }
    return out;
  }

  @visibleForTesting
  static String? patchLineForUnescapedDollarParen(String line) {
    if (!_unescapedDollarParenRe.hasMatch(line)) return null;
    final String next = line.replaceAll(_unescapedDollarParenRe, r'\$(');
    return next == line ? null : next;
  }

  @visibleForTesting
  static String? patchLineForNullableMismatch({
    required String line,
    required String declaredType,
  }) {
    if (!line.contains('=')) return null;
    if (line.contains('$declaredType?')) return null;

    final String escaped = RegExp.escape(declaredType);
    final RegExp typeToken = RegExp('(?<![\\w?])$escaped(?![\\w?.])');
    if (!typeToken.hasMatch(line)) return null;

    final String next = line.replaceFirst(typeToken, '$declaredType?');
    return next == line ? null : next;
  }

  static Future<DartCompileAutofixResult> applyFixes({
    required String projectRoot,
    required String logText,
    int maxFiles = 4,
  }) async {
    final List<DartCompileDiagnostic> diags = parseDiagnostics(logText);
    if (diags.isEmpty) {
      return const DartCompileAutofixResult(changed: false);
    }

    final List<String> touched = <String>[];
    final List<String> fixes = <String>[];
    final Set<String> editedFiles = <String>{};

    for (final DartCompileDiagnostic d in diags) {
      if (editedFiles.length >= maxFiles) break;

      final String? iconReplacement =
          DartMaterialIconAutofix.replacementForMessage(d.message);
      if (iconReplacement != null) {
        final RegExpMatch? mm = RegExp(
          r"Member not found: '([^']+)'",
        ).firstMatch(d.message);
        final String? missing = mm?.group(1);
        if (missing != null) {
          final File f = _resolveFile(projectRoot, d.filePath);
          if (!await f.exists()) continue;
          if (!f.path.contains(
            '${Platform.pathSeparator}lib${Platform.pathSeparator}',
          )) {
            continue;
          }
          final List<String> lines = await f.readAsString().then(
                (String s) => s.split('\n'),
              );
          final int idx = d.line - 1;
          if (idx < 0 || idx >= lines.length) continue;
          final String? patched = DartMaterialIconAutofix.patchLineForMissingIcon(
            line: lines[idx],
            missingName: missing,
            replacementName: iconReplacement,
          );
          if (patched == null) continue;
          lines[idx] = patched;
          await f.writeAsString(lines.join('\n'));
          editedFiles.add(f.path);
          fixes.add(
            'Icons.$missing → Icons.$iconReplacement @ ${d.filePath}:${d.line}',
          );
          if (!touched.contains(d.filePath)) {
            touched.add(d.filePath);
          }
          continue;
        }
      }

      if (failureLogLooksLikeDartStringDollarEscape(d.message)) {
        final File f = _resolveFile(projectRoot, d.filePath);
        if (!await f.exists()) continue;
        if (!f.path.contains('${Platform.pathSeparator}lib${Platform.pathSeparator}')) {
          continue;
        }
        final List<String> lines = await f.readAsString().then(
              (String s) => s.split('\n'),
            );
        final int idx = d.line - 1;
        if (idx < 0 || idx >= lines.length) continue;
        final String? patched = patchLineForUnescapedDollarParen(lines[idx]);
        if (patched == null) continue;
        lines[idx] = patched;
        await f.writeAsString(lines.join('\n'));
        editedFiles.add(f.path);
        fixes.add('escaped shell dollar-paren @ ${d.filePath}:${d.line}');
        if (!touched.contains(d.filePath)) {
          touched.add(d.filePath);
        }
        continue;
      }

      final RegExpMatch? mm = _nullableToNonNullableRe.firstMatch(d.message);
      if (mm == null) continue;
      final String? fromType = mm.group(1);
      final String? toType = mm.group(2);
      if (fromType == null || toType == null) continue;
      if (!fromType.endsWith('?')) continue;
      if (toType.endsWith('?')) continue;
      final String baseType = toType;

      final File f = _resolveFile(projectRoot, d.filePath);
      if (!await f.exists()) continue;
      if (!f.path.contains('${Platform.pathSeparator}lib${Platform.pathSeparator}')) {
        continue;
      }

      final List<String> lines = await f.readAsString().then(
            (String s) => s.split('\n'),
          );
      final int idx = d.line - 1;
      if (idx < 0 || idx >= lines.length) continue;

      final String? patched = patchLineForNullableMismatch(
        line: lines[idx],
        declaredType: baseType,
      );
      if (patched == null) continue;

      lines[idx] = patched;
      await f.writeAsString(lines.join('\n'));
      editedFiles.add(f.path);
      fixes.add('$baseType → $baseType? @ ${d.filePath}:${d.line}');
      if (!touched.contains(d.filePath)) {
        touched.add(d.filePath);
      }
    }

    return DartCompileAutofixResult(
      changed: editedFiles.isNotEmpty,
      filesTouched: touched,
      fixesApplied: fixes,
    );
  }

  static Future<void> _syncMirrorLibAfterCanonicalEdit({
    required String projectRoot,
    required void Function(String line) log,
  }) async {
    if (!FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild(
      projectRoot,
    )) {
      return;
    }
    try {
      final String canonical =
          await Directory(projectRoot.trim()).resolveSymbolicLinks();
      final String mirrorPath =
          await FlutterIosSpaceSafeBuildLink.mirrorPathForCanonical(canonical);
      final Directory mirrorDir = Directory(mirrorPath);
      if (!await mirrorDir.exists()) return;
      if (mirrorPath == canonical) return;
      await FlutterIosSpaceSafeBuildLink.resyncLibTree(
        canonicalRoot: canonical,
        mirrorRoot: mirrorPath,
        log: log,
      );
    } catch (_) {}
  }

  static File _resolveFile(String projectRoot, String pathInLog) {
    if (pathInLog.startsWith('/')) return File(pathInLog);
    return File('$projectRoot/$pathInLog');
  }
}
