import 'dart:io';

/// Append-only trace of AI **requests / outcomes** (no API keys, no full
/// prompts). Lives next to [SilentLog] under `~/Library/Logs/Delete Fix/`.
class AiDiagLog {
  AiDiagLog._();

  static const String _folderName = 'Delete Fix';
  static const String _fileName = 'ai.log';

  static String get logFilePath {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/$_folderName/$_fileName';
  }

  /// Never throws.
  static void append(String line) {
    try {
      final Directory dir = Directory(
        '${Platform.environment['HOME'] ?? '/tmp'}/Library/Logs/$_folderName',
      );
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      final File f = File(logFilePath);
      f.writeAsStringSync(
        '${DateTime.now().toIso8601String()} $line\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {}
  }

  static Future<String> readTail(int maxLines) async {
    if (maxLines <= 0) return '';
    try {
      final File f = File(logFilePath);
      if (!await f.exists()) return '';
      final List<String> lines = await f.readAsLines();
      if (lines.length <= maxLines) {
        return lines.join('\n');
      }
      return lines.sublist(lines.length - maxLines).join('\n');
    } catch (_) {
      return '';
    }
  }
}
