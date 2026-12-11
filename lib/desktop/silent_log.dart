import 'dart:async';
import 'dart:io';

import 'app_activity_console.dart';
import 'app_build_identity.dart';
import 'failure_log_store.dart';

/// Append-only error log at `~/Library/Logs/Delete Fix/errors.log`.
///
/// We never surface raw stack traces or errors to the user (per product
/// guideline: don't embarrass the user with internal failures). Instead we
/// quietly write them to a private log file that the user — or the developer
/// — can open later from the toolbar's More menu.
class SilentLog {
  SilentLog._();

  static const String _folderName = 'Delete Fix';
  static const String _fileName = 'errors.log';

  static String get logFilePath {
    final home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/$_folderName/$_fileName';
  }

  static Future<File> _file() async {
    final f = File(logFilePath);
    if (!await f.parent.exists()) {
      await f.parent.create(recursive: true);
    }
    if (!await f.exists()) {
      await f.create();
    }
    return f;
  }

  /// Non-fatal trail (drop handling, auto-fix paths). Same file as [error],
  /// prefixed with `INFO` — does **not** open a failure-record row.
  static Future<void> info(String tag, String message) async {
    try {
      await AppBuildIdentity.instance.ensureLoaded();
      final String stamp = AppBuildIdentity.instance.logStamp;
      final file = await _file();
      final timestamp = DateTime.now().toIso8601String();
      await file.writeAsString(
        '[$timestamp] INFO $tag :: $message  |  $stamp\n\n',
        mode: FileMode.append,
        flush: false,
      );
      AppActivityConsole.instance.log('$tag :: $message', tag: 'INFO');
    } catch (_) {}
  }

  /// Records an error along with optional context. Never throws.
  ///
  /// When [pushFailureRecord] is false, only the log file is updated — use when
  /// the caller records a richer row via [FailureLogStore.recordToolFailure].
  static Future<void> error(
    String tag,
    Object e, {
    StackTrace? stackTrace,
    Map<String, Object?> context = const {},
    bool pushFailureRecord = true,
  }) async {
    try {
      await AppBuildIdentity.instance.ensureLoaded();
      final String stamp = AppBuildIdentity.instance.logStamp;
      final file = await _file();
      final timestamp = DateTime.now().toIso8601String();
      final ctx = context.entries
          .map((MapEntry<String, Object?> e) => '${e.key}=${e.value}')
          .join(' ');
      final lines = <String>[
        '[$timestamp] $tag :: $e  |  $stamp',
        if (ctx.isNotEmpty) '   ctx  $ctx',
        if (stackTrace != null) '   stack\n${stackTrace.toString().split('\n').take(8).join('\n')}',
        '',
      ];
      await file.writeAsString(lines.join('\n'),
          mode: FileMode.append, flush: false);
      AppActivityConsole.instance.log('$tag :: $e', tag: 'ERR');
      if (pushFailureRecord) {
        unawaited(
          FailureLogStore.instance.recordSilentFailure(
            tag,
            e,
            stackTrace: stackTrace,
            context: context,
          ),
        );
      }
    } catch (_) {
      // Logging itself failed. There's nothing we can do here without
      // breaking the silent-failure invariant.
    }
  }

  /// Runs [action] and silently logs any thrown error. Returns whether the
  /// action succeeded (true) so callers can present a small inline tag if
  /// they want — but we never display the underlying error.
  static Future<bool> run(
    String tag,
    FutureOr<void> Function() action, {
    Map<String, Object?> context = const {},
  }) async {
    try {
      await action();
      return true;
    } catch (e, st) {
      await error(tag, e, stackTrace: st, context: context);
      return false;
    }
  }

  /// Opens the log file in the user's default text editor.
  static Future<void> reveal() async {
    final f = await _file();
    await Process.run('open', <String>['-R', f.path]);
  }
}
