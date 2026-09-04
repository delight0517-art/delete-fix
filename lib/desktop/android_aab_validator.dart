import 'dart:io';

/// Post-build checks for Play Store `.aab` artifacts.
class AndroidAabValidationResult {
  const AndroidAabValidationResult({
    required this.ok,
    required this.summaryKo,
    this.sizeBytes,
    this.bundletoolHint,
  });

  final bool ok;
  final String summaryKo;
  final int? sizeBytes;
  final String? bundletoolHint;
}

abstract final class AndroidAabValidator {
  AndroidAabValidator._();

  static const int _minReasonableBytes = 50 * 1024;

  static Future<AndroidAabValidationResult> validate(String aabPath) async {
    final File f = File(aabPath);
    if (!await f.exists()) {
      return const AndroidAabValidationResult(
        ok: false,
        summaryKo: 'AAB 파일이 없어요.',
      );
    }
    if (!aabPath.toLowerCase().endsWith('.aab')) {
      return const AndroidAabValidationResult(
        ok: false,
        summaryKo: '확장자가 `.aab` 가 아니에요.',
      );
    }

    final int size = await f.length();
    if (size < _minReasonableBytes) {
      return AndroidAabValidationResult(
        ok: false,
        summaryKo: 'AAB 크기가 너무 작아요 ($size bytes) — 빌드가 비어 있을 수 있어요.',
        sizeBytes: size,
      );
    }

    // AAB is a zip archive; quick header check.
    try {
      final RandomAccessFile raf = await f.open();
      final List<int> header = await raf.read(2);
      await raf.close();
      if (header.length < 2 || header[0] != 0x50 || header[1] != 0x4b) {
        return AndroidAabValidationResult(
          ok: false,
          summaryKo: '파일이 ZIP(AAB) 형식이 아니에요 — 손상되었을 수 있어요.',
          sizeBytes: size,
        );
      }
    } on IOException {
      return AndroidAabValidationResult(
        ok: false,
        summaryKo: 'AAB 파일을 읽지 못했어요.',
        sizeBytes: size,
      );
    }

    String? bundletoolHint;
    final ProcessResult which =
        await Process.run('which', <String>['bundletool']);
    if (which.exitCode == 0 && which.stdout.toString().trim().isNotEmpty) {
      final ProcessResult validate = await Process.run(
        'bundletool',
        <String>['validate', '--bundle', aabPath],
        runInShell: false,
      );
      if (validate.exitCode != 0) {
        final String err = '${validate.stdout}${validate.stderr}'.trim();
        return AndroidAabValidationResult(
          ok: false,
          summaryKo: 'bundletool validate 실패 — Play Console 업로드 전에 수정이 필요해요.',
          sizeBytes: size,
          bundletoolHint: err.isEmpty ? null : err,
        );
      }
      bundletoolHint = 'bundletool validate 통과';
    }

    final String sizeMb = (size / (1024 * 1024)).toStringAsFixed(2);
    return AndroidAabValidationResult(
      ok: true,
      summaryKo: 'AAB 검증 OK · ${sizeMb}MB'
          '${bundletoolHint != null ? ' · $bundletoolHint' : ''}',
      sizeBytes: size,
      bundletoolHint: bundletoolHint,
    );
  }
}
