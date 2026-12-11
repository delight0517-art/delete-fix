import 'dart:convert';
import 'dart:io';

import 'macos_runner_product_name.dart';

abstract final class ProjectDisplayName {
  ProjectDisplayName._();

  static Future<String> resolveForAndroid(String projectRoot) async {
    return await _readAndroidLabel(projectRoot) ??
        await _readIosDisplayName(projectRoot) ??
        await _readMacosDisplayName(projectRoot) ??
        await _readPubspecName(projectRoot) ??
        _folderName(projectRoot);
  }

  static Future<String> resolveGeneric(String projectRoot) async {
    return await _readIosDisplayName(projectRoot) ??
        await _readMacosDisplayName(projectRoot) ??
        await _readAndroidLabel(projectRoot) ??
        await _readPubspecName(projectRoot) ??
        _folderName(projectRoot);
  }

  /// Memoized [resolveForProject] results — this does a filesystem sweep
  /// (`find` + `plutil` subprocesses) per project, so callers that build a
  /// fresh `Future` inline on every widget rebuild (e.g. `FutureBuilder`'s
  /// `future:` argument) would otherwise re-run the whole sweep dozens of
  /// times a second across a project list, hammering disk access.
  static final Map<String, Future<String>> _resolveCache = <String, Future<String>>{};

  /// Best-effort real name for a project, preferring the **actually built**
  /// `.app` (when known) over the source declaration — native Xcode/SwiftPM
  /// projects often have a stale or placeholder `PRODUCT_NAME` in-source
  /// while the shipped bundle was renamed (e.g. a helper target's project
  /// folder producing a differently-branded main app). Falls back to
  /// [resolveGeneric], and further to a broad `Info.plist` sweep under the
  /// project root for native project kinds with no `Runner`-style layout.
  ///
  /// Cached per `(projectRoot, recentMacAppPath)` — call [clearCache] if a
  /// project's on-disk name may have changed (e.g. after a rebuild).
  static Future<String> resolveForProject({
    required String projectRoot,
    String? recentMacAppPath,
  }) {
    final String cacheKey = '$projectRoot|${recentMacAppPath ?? ''}';
    return _resolveCache.putIfAbsent(
      cacheKey,
      () => _resolveForProjectUncached(
        projectRoot: projectRoot,
        recentMacAppPath: recentMacAppPath,
      ),
    );
  }

  static void clearCache() => _resolveCache.clear();

  static Future<String> _resolveForProjectUncached({
    required String projectRoot,
    String? recentMacAppPath,
  }) async {
    if (recentMacAppPath != null && recentMacAppPath.isNotEmpty) {
      final String? fromBundle = await _readAppBundleDisplayName(
        recentMacAppPath,
      );
      if (fromBundle != null && fromBundle.isNotEmpty) return fromBundle;
    }
    final String generic = await resolveGeneric(projectRoot);
    if (generic != _folderName(projectRoot)) return generic;
    final String? broad = await _readAnyInfoPlistDisplayName(projectRoot);
    if (broad != null && broad.isNotEmpty) return broad;
    final String? fromBuildSettings = await _readAnyPbxprojDisplayName(
      projectRoot,
    );
    return fromBuildSettings ?? generic;
  }

  /// Modern Xcode stores `CFBundleDisplayName` as an
  /// `INFOPLIST_KEY_CFBundleDisplayName` build setting instead of a literal
  /// `Info.plist` entry — this sweeps every `project.pbxproj` under the
  /// project root for that (falling back to `INFOPLIST_KEY_CFBundleName`).
  static Future<String?> _readAnyPbxprojDisplayName(
    String projectRoot,
  ) async {
    try {
      final ProcessResult r = await Process.run('find', <String>[
        projectRoot,
        '-name',
        'project.pbxproj',
        '-not',
        '-path',
        '*/Pods/*',
        '-not',
        '-path',
        '*/build/*',
        '-not',
        '-path',
        '*DerivedData*',
      ]);
      if (r.exitCode != 0) return null;
      final List<String> paths = const LineSplitter()
          .convert(r.stdout.toString())
          .map((String s) => s.trim())
          .where((String s) => s.isNotEmpty)
          .toList();
      for (final String path in paths) {
        final String text = await File(path).readAsString();
        final String? name =
            _pbxBuildSetting(text, 'INFOPLIST_KEY_CFBundleDisplayName') ??
            _pbxBuildSetting(text, 'INFOPLIST_KEY_CFBundleName');
        if (name != null && name.isNotEmpty) return name;
      }
    } catch (_) {
      /* ignore */
    }
    return null;
  }

  static String? _pbxBuildSetting(String pbxprojText, String key) {
    final RegExp re = RegExp('$key\\s*=\\s*([^;]+);');
    for (final RegExpMatch m in re.allMatches(pbxprojText)) {
      String value = m.group(1)!.trim();
      if (value.startsWith('"') && value.endsWith('"')) {
        value = value.substring(1, value.length - 1);
      }
      if (value.isEmpty || value.startsWith(r'$(')) continue;
      if (value.endsWith('Tests')) continue;
      return value;
    }
    return null;
  }

  static Future<String?> _readAppBundleDisplayName(String bundlePath) async {
    final String app = bundlePath.endsWith('.app') ? bundlePath : '$bundlePath.app';
    return _readInfoPlistDisplayName('$app/Contents/Info.plist');
  }

  /// Walks the project tree for any `Info.plist` (skipping build output and
  /// dependency dirs) — a fallback for bare Xcode/SwiftPM layouts where the
  /// app target isn't named `Runner`.
  static Future<String?> _readAnyInfoPlistDisplayName(
    String projectRoot,
  ) async {
    try {
      final ProcessResult r = await Process.run('find', <String>[
        projectRoot,
        '-iname',
        'Info.plist',
        '-not',
        '-path',
        '*/Pods/*',
        '-not',
        '-path',
        '*/build/*',
        '-not',
        '-path',
        '*DerivedData*',
        '-not',
        '-path',
        '*.xcworkspace/*',
      ]);
      if (r.exitCode != 0) return null;
      final List<String> paths = const LineSplitter()
          .convert(r.stdout.toString())
          .map((String s) => s.trim())
          .where((String s) => s.isNotEmpty)
          .toList();
      for (final String path in paths) {
        final String? name = await _readInfoPlistDisplayName(path);
        if (name != null && name.isNotEmpty) return name;
      }
    } catch (_) {
      /* ignore */
    }
    return null;
  }

  static Future<String?> _readInfoPlistDisplayName(String plistPath) async {
    if (!await File(plistPath).exists()) return null;
    try {
      final ProcessResult r = await Process.run('plutil', <String>[
        '-convert',
        'json',
        '-o',
        '-',
        plistPath,
      ]);
      if (r.exitCode != 0) return null;
      final dynamic parsed = jsonDecode(r.stdout.toString());
      if (parsed is! Map<String, dynamic>) return null;
      final String? name = (parsed['CFBundleDisplayName'] as String?) ??
          (parsed['CFBundleName'] as String?);
      if (name == null || name.isEmpty || name.contains(r'$(')) return null;
      return name;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _readAndroidLabel(String projectRoot) async {
    final File manifest = File(
      '$projectRoot/android/app/src/main/AndroidManifest.xml',
    );
    if (!await manifest.exists()) return null;
    final String text = await _safeRead(manifest);
    final RegExpMatch? m = RegExp(
      r'android:label\s*=\s*"([^"]+)"',
    ).firstMatch(text);
    final String? raw = m?.group(1)?.trim();
    if (raw == null || raw.isEmpty) return null;
    if (raw.startsWith('@string/')) {
      final String key = raw.substring('@string/'.length);
      return _readAndroidString(projectRoot, key);
    }
    if (raw.startsWith(r'${')) return null;
    return raw;
  }

  static Future<String?> _readAndroidString(
    String projectRoot,
    String key,
  ) async {
    final List<File> candidates = <File>[
      File('$projectRoot/android/app/src/main/res/values/strings.xml'),
      File('$projectRoot/android/app/src/debug/res/values/strings.xml'),
      File('$projectRoot/android/app/src/profile/res/values/strings.xml'),
      File('$projectRoot/android/app/src/release/res/values/strings.xml'),
    ];
    final RegExp re = RegExp(
      '<string\\s+name="${RegExp.escape(key)}"[^>]*>([^<]+)</string>',
    );
    for (final File file in candidates) {
      if (!await file.exists()) continue;
      final String body = await _safeRead(file);
      final RegExpMatch? m = re.firstMatch(body);
      final String? value = m?.group(1)?.trim();
      if (value != null && value.isNotEmpty) {
        return _xmlUnescape(value);
      }
    }
    return null;
  }

  static Future<String?> _readIosDisplayName(String projectRoot) async {
    final List<File> candidates = <File>[
      File('$projectRoot/ios/Runner/Info.plist'),
      File('$projectRoot/macos/Runner/Info.plist'),
    ];
    for (final File file in candidates) {
      if (!await file.exists()) continue;
      final String text = await _safeRead(file);
      final String? display =
          _plistStringAfterKey(text, 'CFBundleDisplayName') ??
          _plistStringAfterKey(text, 'CFBundleName');
      if (display != null &&
          display.isNotEmpty &&
          !display.contains(r'$(PRODUCT_NAME)')) {
        return display;
      }
    }
    return null;
  }

  static Future<String?> _readMacosDisplayName(String projectRoot) async {
    final String? pubspecName = await _readPubspecName(projectRoot);
    return MacosRunnerProductName.resolveDisplayName(
      projectRoot: projectRoot,
      pubspecPackageName: pubspecName ?? _folderName(projectRoot),
    );
  }

  static Future<String?> _readPubspecName(String projectRoot) async {
    final File pubspec = File('$projectRoot/pubspec.yaml');
    if (!await pubspec.exists()) return null;
    for (final String line in await pubspec.readAsLines()) {
      final String trimmed = line.trimLeft();
      if (!trimmed.startsWith('name:')) continue;
      final String name = trimmed
          .substring(5)
          .trim()
          .replaceAll('"', '')
          .replaceAll("'", '');
      return name.isEmpty ? null : name;
    }
    return null;
  }

  static String? _plistStringAfterKey(String text, String key) {
    final RegExp re = RegExp(
      '<key>${RegExp.escape(key)}</key>\\s*<string>([^<]+)</string>',
    );
    return _xmlUnescape(re.firstMatch(text)?.group(1)?.trim() ?? '');
  }

  static Future<String> _safeRead(File file) async {
    try {
      return await file.readAsString();
    } on FileSystemException {
      return '';
    }
  }

  static String _folderName(String projectRoot) =>
      projectRoot.replaceAll('\\', '/').split('/').last;

  static String _xmlUnescape(String value) {
    if (value.isEmpty) return value;
    return value
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'");
  }
}
