import 'dart:io';

/// Read-only snapshot of a project folder for AI context (no writes).
class ProjectContextReader {
  /// Returns markdown-ish text, capped at [maxChars].
  static Future<String> buildSnapshot(
    String rootPath, {
    int maxChars = 48000,
    int maxFileBytes = 12000,
  }) async {
    final Directory root = Directory(rootPath);
    if (!await root.exists()) {
      return '(폴더 없음: $rootPath)';
    }
    final StringBuffer out = StringBuffer()
      ..writeln('# 프로젝트 스냅샷 (읽기 전용)')
      ..writeln('루트: `$rootPath`')
      ..writeln()
      ..writeln('> Delete Fix가 폴더를 읽어 붙인 요약입니다. 파일을 수정하지 않았습니다.')
      ..writeln();

    int used = out.length;

    Future<void> tryFile(String relative) async {
      if (used >= maxChars) return;
      final File f = File('$rootPath/$relative');
      if (!await f.exists()) return;
      final int len = await f.length();
      if (len > maxFileBytes) {
        out.writeln('## $relative (${len} bytes — 앞부분만)');
        try {
          final RandomAccessFile raf = await f.open();
          try {
            final int n = len > maxFileBytes ? maxFileBytes : len;
            final List<int> buf = await raf.read(n);
            out.writeln(String.fromCharCodes(buf));
          } finally {
            await raf.close();
          }
        } catch (e) {
          out.writeln('(읽기 실패: $e)');
        }
      } else {
        out.writeln('## $relative');
        try {
          out.writeln(await f.readAsString());
        } catch (e) {
          out.writeln('(읽기 실패: $e)');
        }
      }
      out.writeln();
      used = out.length;
    }

    await tryFile('pubspec.yaml');
    await tryFile('analysis_options.yaml');
    await tryFile('README.md');
    await tryFile('ios/Podfile');

    if (used >= maxChars) {
      final String s = out.toString();
      return s.length <= maxChars ? s : s.substring(0, maxChars);
    }

    out.writeln('## 최상위 파일·폴더');
    try {
      await for (final FileSystemEntity e in root.list(followLinks: false)) {
        if (used >= maxChars) break;
        final String name = e.path.split(Platform.pathSeparator).last;
        final String kind =
            e is Directory ? 'dir' : (e is File ? 'file' : 'other');
        out.writeln('- `$name` ($kind)');
        used = out.length;
      }
    } catch (e) {
      out.writeln('(목록 실패: $e)');
    }
    out.writeln();

    if (used < maxChars) {
      out.writeln('## ios/ (한 단계)');
      final Directory ios = Directory('$rootPath/ios');
      if (await ios.exists()) {
        try {
          await for (final FileSystemEntity e
              in ios.list(followLinks: false)) {
            if (used >= maxChars) break;
            final String name = e.path.split(Platform.pathSeparator).last;
            out.writeln('- `ios/$name`');
            used = out.length;
          }
        } catch (e) {
          out.writeln('(ios 목록 실패: $e)');
        }
      } else {
        out.writeln('(ios/ 없음)');
      }
      out.writeln();
    }

    final String s = out.toString();
    if (s.length <= maxChars) return s;
    return '${s.substring(0, maxChars)}\n\n…(잘림, maxChars=$maxChars)';
  }
}
