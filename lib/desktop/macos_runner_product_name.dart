import 'dart:io';

/// Resolves the macOS `.app` bundle base name (without `.app`) for a Flutter
/// project — [pubspec.yaml] `name:` and Xcode `PRODUCT_NAME` often differ
/// (e.g. `video_editor_auto_sync` vs `CutSync`).
abstract final class MacosRunnerProductName {
  MacosRunnerProductName._();

  static final RegExp _productNameRe =
      RegExp(r'PRODUCT_NAME\s*=\s*([^;]+);');

  /// Reads `macos/Runner.xcodeproj/project.pbxproj` and returns the most
  /// likely Runner app `PRODUCT_NAME`, or null when only `$(TARGET_NAME)`.
  static Future<String?> fromPbxproj(String projectRoot) async {
    final File pbx = File(
      '$projectRoot/macos/Runner.xcodeproj/project.pbxproj',
    );
    if (!await pbx.exists()) return null;
    try {
      final String text = await pbx.readAsString();
      final Set<String> names = <String>{};
      for (final RegExpMatch m in _productNameRe.allMatches(text)) {
        var name = m.group(1)!.trim();
        name = name.replaceAll('"', '');
        if (name.isEmpty) continue;
        if (name.startsWith(r'$(')) continue;
        if (name.contains('RunnerTests')) continue;
        if (name.endsWith('Tests')) continue;
        names.add(name);
      }
      if (names.isEmpty) return null;
      if (names.length == 1) return names.first;
      // Prefer a name that is not literally "Runner" when multiple exist.
      for (final String n in names) {
        if (n != 'Runner') return n;
      }
      return names.first;
    } on FileSystemException {
      return null;
    }
  }

  /// `macos/Flutter/ephemeral/.app_filename` is written during Xcode embed.
  static Future<String?> fromEphemeralAppFilename(String projectRoot) async {
    final File f = File(
      '$projectRoot/macos/Flutter/ephemeral/.app_filename',
    );
    if (!await f.exists()) return null;
    try {
      final String raw = (await f.readAsString()).trim();
      if (raw.isEmpty) return null;
      return raw.endsWith('.app')
          ? raw.substring(0, raw.length - 4)
          : raw;
    } on FileSystemException {
      return null;
    }
  }

  /// Best guess for Terminal hints and optional `open` preference order.
  static Future<String> resolveDisplayName({
    required String projectRoot,
    required String pubspecPackageName,
  }) async {
    final String? ephemeral = await fromEphemeralAppFilename(projectRoot);
    if (ephemeral != null && ephemeral.isNotEmpty) return ephemeral;
    final String? pbx = await fromPbxproj(projectRoot);
    if (pbx != null && pbx.isNotEmpty) return pbx;
    return pubspecPackageName;
  }
}
