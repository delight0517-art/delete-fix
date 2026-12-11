import 'dart:io';

/// Flutter iOS `flutter build` breaks when the project path contains spaces or
/// commas (`Improperly formatted define flag` in Xcode logs).
///
/// A symlink cwd alone is **not enough**: `flutter pub get` and `pod install`
/// resolve symlinks to the real path (`AI chat, Educate/…`), which breaks
/// `DART_DEFINES` (commas split the list) and pollutes `Pods.xcodeproj`.
///
/// Delete Fix uses an **rsync mirror** under `~/Library/Caches/DeleteFix/…`
/// (no spaces/commas) plus xcconfig path locking before `flutter build`.
class FlutterIosSpaceSafeBuildLink {
  FlutterIosSpaceSafeBuildLink._();

  static String get _cacheRoot {
    final String? home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) {
      return '/tmp/DeleteFix/flutter_space_safe_paths';
    }
    return '$home/Library/Caches/DeleteFix/flutter_space_safe_paths';
  }

  /// True when [path] is likely to trip Flutter/Xcode define flags.
  static bool projectPathNeedsSpaceSafeIosBuild(String path) {
    final String p = path.trim();
    if (p.isEmpty) return false;
    if (p.contains(' ')) return true;
    if (p.contains(',')) return true;
    if (p.contains('\t')) return true;
    return false;
  }

  /// Prepared roots + env overlay for `flutter build ios`.
  /// True when cached mirror matches canonical [pubspec.lock] **and** `lib/`
  /// max mtime (stale mirrors caused Dart compile errors when only lock matched).
  static Future<bool> mirrorLooksFresh(String canonicalRoot) async {
    try {
      final String canonical = await Directory(canonicalRoot.trim())
          .resolveSymbolicLinks();
      final String key = canonical.hashCode.abs().toRadixString(16);
      final Directory mirror = Directory('$_cacheRoot/$key/mirror');
      final File stamp = File('${mirror.path}/.deletefix_mirror_stamp');
      final File lock = File('$canonical/pubspec.lock');
      if (!await mirror.exists() ||
          !await stamp.exists() ||
          !await lock.exists()) {
        return false;
      }
      final String expected = await _mirrorStampValue(canonical);
      return stamp.readAsStringSync().trim() == expected;
    } catch (_) {
      return false;
    }
  }

  /// Writes `.deletefix_mirror_stamp` after rsync (lock mtime + lib tree mtime).
  static Future<void> writeMirrorStamp(String canonicalRoot) async {
    try {
      final String canonical = await Directory(canonicalRoot.trim())
          .resolveSymbolicLinks();
      final String mirrorPath = await _mirrorPathForCanonical(canonical);
      final File stamp = File('$mirrorPath/.deletefix_mirror_stamp');
      await stamp.parent.create(recursive: true);
      await stamp.writeAsString(await _mirrorStampValue(canonical));
    } catch (_) {}
  }

  /// Rsync `lib/` from canonical into an existing mirror (idempotent).
  static Future<bool> resyncLibTree({
    required String canonicalRoot,
    required String mirrorRoot,
    void Function(String line)? log,
  }) async {
    final String canonical = canonicalRoot.trim();
    final String mirror = mirrorRoot.trim();
    if (canonical.isEmpty || mirror.isEmpty || canonical == mirror) {
      return false;
    }
    final Directory lib = Directory('$canonical/lib');
    if (!await lib.exists()) return false;

    log?.call(
      '▌ Delete Fix self-heal: 미러 `lib/` 동기화 — rsync (원본 → 빌드 루트)',
    );
    final ProcessResult rsync = await Process.run(
      'rsync',
      <String>[
        '-a',
        '--delete',
        '${canonical.endsWith(Platform.pathSeparator) ? canonical : '$canonical${Platform.pathSeparator}'}lib${Platform.pathSeparator}',
        '${mirror.endsWith(Platform.pathSeparator) ? mirror : '$mirror${Platform.pathSeparator}'}lib${Platform.pathSeparator}',
      ],
    );
    if (rsync.exitCode != 0) {
      final String err = '${rsync.stderr}${rsync.stdout}'.trim();
      log?.call(
        '▌ ⚠ lib/ rsync 실패 (exit ${rsync.exitCode})'
        '${err.isEmpty ? '' : ': ${err.split('\n').first}'}',
      );
      return false;
    }
    await writeMirrorStamp(canonical);
    log?.call('▌ ✓ 미러 lib/ 동기화 완료');
    return true;
  }

  static Future<String> _mirrorStampValue(String canonicalRoot) async {
    final File lock = File('$canonicalRoot/pubspec.lock');
    final int lockMs = await lock.exists()
        ? (await lock.lastModified()).millisecondsSinceEpoch
        : 0;
    final int libMs = await _libTreeMaxMtimeMs(canonicalRoot);
    return '$lockMs:$libMs';
  }

  static Future<int> _libTreeMaxMtimeMs(String projectRoot) async {
    final Directory lib = Directory('$projectRoot/lib');
    if (!await lib.exists()) return 0;
    int maxMs = 0;
    try {
      await for (final FileSystemEntity entity in lib.list(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final int ms = (await entity.lastModified()).millisecondsSinceEpoch;
        if (ms > maxMs) maxMs = ms;
      }
    } catch (_) {}
    return maxMs;
  }

  static Future<FlutterIosSpaceSafeBuildSession?> prepareSession({
    required String projectRoot,
    void Function(String line)? log,
    bool force = false,
    bool skipRsyncIfFresh = false,
  }) async {
    final String trimmed = projectRoot.trim();
    if (trimmed.isEmpty) return null;
    if (!force && !projectPathNeedsSpaceSafeIosBuild(trimmed)) {
      return null;
    }

    String canonical;
    try {
      canonical = await Directory(trimmed).resolveSymbolicLinks();
    } on FileSystemException {
      canonical = trimmed;
    }

    if (!force && !projectPathNeedsSpaceSafeIosBuild(canonical)) {
      return null;
    }

    final bool reuseMirror =
        skipRsyncIfFresh && await mirrorLooksFresh(canonical);
    final String safeRoot = reuseMirror
        ? await _mirrorPathForCanonical(canonical)
        : await _ensureMirror(
            canonical,
            log: log,
          );
    if (reuseMirror) {
      log?.call(
        '▌ ✓ 경로 미러 **재사용** (pubspec.lock 변경 없음) — rsync 생략',
      );
      log?.call('▌   원본: `$canonical`');
      log?.call('▌   빌드 루트(미러): `$safeRoot`');
    } else {
      log?.call(
        '▌ 경로에 **공백·쉼표**가 있어 Xcode define 플래그가 깨질 수 있습니다. '
        'rsync **미러 복사** + Generated.xcconfig 경로 고정을 적용합니다:',
      );
      log?.call('▌   원본: `$canonical`');
      log?.call('▌   빌드 루트(미러): `$safeRoot`');
    }

    return FlutterIosSpaceSafeBuildSession(
      canonicalRoot: canonical,
      safeBuildRoot: safeRoot,
    );
  }

  /// Returns [projectRoot] when already safe; otherwise session safe root.
  static Future<String> resolveForBuild(
    String projectRoot, {
    void Function(String line)? log,
    bool force = false,
  }) async {
    final FlutterIosSpaceSafeBuildSession? session = await prepareSession(
      projectRoot: projectRoot,
      log: log,
      force: force,
    );
    return session?.safeBuildRoot ?? projectRoot.trim();
  }

  /// Rewrites `FLUTTER_APPLICATION_PATH` (and any embedded unsafe paths) in
  /// `ios/Flutter/*` so Xcode/`xcode_backend.sh` never see commas in defines.
  static Future<int> patchFlutterIosGeneratedPaths(
    FlutterIosSpaceSafeBuildSession session, {
    void Function(String line)? log,
  }) async {
    final Set<String> unsafe = await session.unsafePathVariants();
    final List<String> targets = <String>[
      '${session.safeBuildRoot}/ios/Flutter/Generated.xcconfig',
      '${session.safeBuildRoot}/ios/Flutter/flutter_export_environment.sh',
      '${session.safeBuildRoot}/ios/Flutter/Debug.xcconfig',
      '${session.safeBuildRoot}/ios/Flutter/Release.xcconfig',
    ];
    int patchedFiles = 0;
    for (final String path in targets) {
      final File f = File(path);
      if (!await f.exists()) continue;
      try {
        String text = await f.readAsString();
        final String before = text;
        for (final String bad in unsafe) {
          if (bad.isEmpty || bad == session.safeBuildRoot) continue;
          text = text.replaceAll(bad, session.safeBuildRoot);
        }
        if (text != before) {
          await f.writeAsString(text, flush: true);
          patchedFiles++;
          log?.call('▌ ✓ 경로 패치: ${path.split(Platform.pathSeparator).last}');
        }
      } catch (e) {
        log?.call('▌ ⚠ 경로 패치 실패 ($path): $e');
      }
    }
    final int forced = await forceFlutterIosGeneratedPaths(
      session,
      log: log,
    );
    return patchedFiles + forced;
  }

  /// Overwrites path keys so Xcode never sees commas in `FLUTTER_APPLICATION_PATH`
  /// / `PACKAGE_CONFIG` (flutter `pub get` resolves symlinks back to the
  /// canonical path and would undo a simple replaceAll).
  static Future<int> forceFlutterIosGeneratedPaths(
    FlutterIosSpaceSafeBuildSession session, {
    void Function(String line)? log,
  }) async {
    final String safe = session.safeBuildRoot;
    final Set<String> unsafe = await session.unsafePathVariants();
    int touched = 0;

    final List<String> targets = <String>[
      '${safe}/ios/Flutter/Generated.xcconfig',
      '${safe}/ios/Flutter/flutter_export_environment.sh',
    ];
    for (final String path in targets) {
      final File f = File(path);
      if (!await f.exists()) continue;
      try {
        String text = await f.readAsString();
        final String before = text;
        text = _setConfigKey(text, 'FLUTTER_APPLICATION_PATH', safe);
        text = _setConfigKey(
          text,
          'PACKAGE_CONFIG',
          '$safe/.dart_tool/package_config.json',
        );
        for (final String bad in unsafe) {
          if (bad.isEmpty || bad == safe) continue;
          text = text.replaceAll(bad, safe);
        }
        if (text != before) {
          await f.writeAsString(text, flush: true);
          touched++;
          log?.call(
            '▌ ✓ 경로 고정: ${path.split(Platform.pathSeparator).last} '
            '(FLUTTER_APPLICATION_PATH → 공백 없는 빌드 루트)',
          );
        }
      } catch (e) {
        log?.call('▌ ⚠ 경로 고정 실패 ($path): $e');
      }
    }
    return touched;
  }

  /// After `pod install`, replace any resolved canonical paths under `ios/`.
  static Future<int> patchUnsafePathsUnderIosTree(
    FlutterIosSpaceSafeBuildSession session, {
    void Function(String line)? log,
  }) async {
    final String safe = session.safeBuildRoot;
    final Set<String> unsafe = await session.unsafePathVariants();
    if (unsafe.isEmpty) return 0;

    final Directory iosDir = Directory('$safe/ios');
    if (!await iosDir.exists()) return 0;

    int touched = 0;
    await for (final FileSystemEntity entity
        in iosDir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final String path = entity.path;
      if (!path.endsWith('.pbxproj') &&
          !path.endsWith('.xcconfig') &&
          !path.endsWith('.sh') &&
          !path.endsWith('.xcfilelist') &&
          !path.endsWith('.podspec')) {
        continue;
      }
      try {
        String text = await entity.readAsString();
        final String before = text;
        for (final String bad in unsafe) {
          if (bad.isEmpty || bad == safe) continue;
          text = text.replaceAll(bad, safe);
        }
        if (text != before) {
          await entity.writeAsString(text, flush: true);
          touched++;
        }
      } catch (_) {}
    }
    if (touched > 0) {
      log?.call(
        '▌ ✓ ios/ 트리 경로 치환 ($touched개 파일) — Pods·xcconfig 에 남은 원본 경로 제거',
      );
    }
    return touched;
  }

  /// Runtime self-heal for stale Terminal scripts / bare `flutter run`: **rsync**
  /// copy (symlink alone fails — `pub get` resolves back to comma path).
  /// Mirror root matches [ _mirrorPathForCanonical ] (`hashCode` hex key).
  static String bashOnTheFlyRsyncMirrorSelfHealBlock() => r'''
  local _df_mirror_path
  _df_mirror_path="$(/usr/bin/python3 - "$_df_canonical" <<'DELETEFIX_MIRROR_PY'
import os, sys
def dart_hash(s):
    h = 0
    for c in s:
        o = ord(c)
        h = (0x1fffffff & (h + o))
        h = (0x1fffffff & (h + ((0x0007ffff & h) << 10)))
        h ^= (h >> 6)
    h = (0x1fffffff & (h + ((0x03ffffff & h) << 3)))
    h ^= (h >> 11)
    h = (0x1fffffff & (h + ((0x00003fff & h) << 15)))
    return h
canonical = sys.argv[1]
key = format(abs(dart_hash(canonical)), "x")
home = os.environ.get("HOME", "/tmp")
print(os.path.join(home, "Library", "Caches", "DeleteFix", "flutter_space_safe_paths", key, "mirror"))
DELETEFIX_MIRROR_PY
)"
  if [ -z "$_df_mirror_path" ]; then
    echo "▌ Delete Fix · 미러 경로 계산 실패"
    return 1
  fi
  /bin/mkdir -p "$_df_mirror_path" 2>/dev/null || true
  echo "▌ Delete Fix self-heal · rsync 미러 (쉼표·공백 경로 → define flag 방지)"
  echo "▌   원본: $_df_canonical"
  echo "▌   미러: $_df_mirror_path"
  if ! /usr/bin/rsync -a --delete \
      --exclude build/ --exclude ios/Pods/ --exclude ios/.symlinks/ \
      --exclude .dart_tool/ --exclude ios/Flutter/ephemeral/ \
      --exclude macos/Flutter/ephemeral/ \
      "$_df_canonical/" "$_df_mirror_path/"; then
    echo "▌ Delete Fix · rsync 미러 실패 — 디스크·권한 확인"
    return 1
  fi
  for _df_f in "$_df_mirror_path/ios/Flutter/Generated.xcconfig" \
      "$_df_mirror_path/ios/Flutter/flutter_export_environment.sh"; do
    [ -f "$_df_f" ] || continue
    /usr/bin/sed -i '' "s|^FLUTTER_APPLICATION_PATH=.*|FLUTTER_APPLICATION_PATH=$_df_mirror_path|" "$_df_f" 2>/dev/null || true
    /usr/bin/sed -i '' "s|^export \"FLUTTER_APPLICATION_PATH=.*|export \"FLUTTER_APPLICATION_PATH=$_df_mirror_path\"|" "$_df_f" 2>/dev/null || true
    /usr/bin/sed -i '' "s|^PACKAGE_CONFIG=.*|PACKAGE_CONFIG=$_df_mirror_path/.dart_tool/package_config.json|" "$_df_f" 2>/dev/null || true
  done
  cd "$_df_mirror_path"
  export DELETEFIX_MIRROR_ROOT="$_df_mirror_path"
  export DELETEFIX_CANONICAL_ROOT="$_df_canonical"
  export FLUTTER_APPLICATION_PATH="$_df_mirror_path"
  echo "▌ ✓ rsync 미러 준비 — 이 경로에서 flutter build / pod install 실행"
  return 0
''';

  static String bashForcePathsSnippet(FlutterIosSpaceSafeBuildSession session) {
    final String safe = session.safeBuildRoot;
    final String pkg =
        '${session.safeBuildRoot}/.dart_tool/package_config.json';
    return '''
# Delete Fix: lock xcconfig paths before flutter build
for _df_f in ios/Flutter/Generated.xcconfig ios/Flutter/flutter_export_environment.sh; do
  [ -f "\$_df_f" ] || continue
  /usr/bin/sed -i '' 's|^FLUTTER_APPLICATION_PATH=.*|FLUTTER_APPLICATION_PATH=$safe|' "\$_df_f" || true
  /usr/bin/sed -i '' 's|^export "FLUTTER_APPLICATION_PATH=.*|export "FLUTTER_APPLICATION_PATH=$safe"|' "\$_df_f" || true
  /usr/bin/sed -i '' 's|^PACKAGE_CONFIG=.*|PACKAGE_CONFIG=$pkg|' "\$_df_f" || true
  /usr/bin/sed -i '' 's|^export "PACKAGE_CONFIG=.*|export "PACKAGE_CONFIG=$pkg"|' "\$_df_f" || true
done
''';
  }

  static String _setConfigKey(String text, String key, String value) {
    final String escapedValue = value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    final List<String> lines = text.split('\n');
    bool found = false;
    for (int i = 0; i < lines.length; i++) {
      final String line = lines[i];
      if (line.startsWith('$key=')) {
        lines[i] = '$key=$value';
        found = true;
      } else if (line.startsWith('export "$key=') && line.endsWith('"')) {
        lines[i] = 'export "$key=$escapedValue"';
        found = true;
      }
    }
    if (!found) {
      lines.insert(1, '$key=$value');
    }
    return lines.join('\n');
  }

  static String _shellSingleQuote(String value) {
    return "'${value.replaceAll("'", r"'\''")}'";
  }

  static Map<String, String> environmentOverlay(
    FlutterIosSpaceSafeBuildSession session,
  ) {
    return <String, String>{
      'FLUTTER_APPLICATION_PATH': session.safeBuildRoot,
      'DELETE_FIX_FORCE_IOS_PATHS': '1',
      'DELETE_FIX_CANONICAL_ROOT': session.canonicalRoot,
    };
  }

  /// Real directory copy (not a symlink) so `pod install` never embeds
  /// `AI chat, Educate` path segments in `Pods.xcodeproj`.
  static Future<String> mirrorPathForCanonical(String canonicalRoot) async {
    final String canonical = await Directory(canonicalRoot.trim())
        .resolveSymbolicLinks();
    return _mirrorPathForCanonical(canonical);
  }

  static Future<String> _mirrorPathForCanonical(String canonicalRoot) async {
    final String key = canonicalRoot.hashCode.abs().toRadixString(16);
    return '$_cacheRoot/$key/mirror';
  }

  static Future<String> _ensureMirror(
    String canonicalRoot, {
    void Function(String line)? log,
  }) async {
    final String key = canonicalRoot.hashCode.abs().toRadixString(16);
    final Directory mirror = Directory('$_cacheRoot/$key/mirror');
    await mirror.create(recursive: true);

    final String src = canonicalRoot.endsWith(Platform.pathSeparator)
        ? canonicalRoot
        : '$canonicalRoot${Platform.pathSeparator}';

    log?.call('▌ rsync 미러 복사 중… (수십 초, 원본은 그대로)');
    final ProcessResult rsync = await Process.run(
      'rsync',
      <String>[
        '-a',
        '--delete',
        '--exclude',
        'build/',
        '--exclude',
        'ios/Pods/',
        '--exclude',
        'ios/.symlinks/',
        '--exclude',
        '.dart_tool/',
        '--exclude',
        'ios/Flutter/ephemeral/',
        '--exclude',
        'macos/Flutter/ephemeral/',
        src,
        mirror.path,
      ],
    );
    if (rsync.exitCode != 0) {
      final String err = '${rsync.stderr}${rsync.stdout}'.trim();
      log?.call(
        '▌ ⚠ rsync 실패 (exit ${rsync.exitCode})'
        '${err.isEmpty ? '' : ': $err'} — symlink 폴백',
      );
      return _ensureLinkFallback(canonicalRoot);
    }
    log?.call('▌ ✓ rsync 미러 준비 완료');
    await writeMirrorStamp(canonicalRoot);
    return mirror.path;
  }

  static Future<String> _ensureLinkFallback(String canonicalRoot) async {
    final String key = canonicalRoot.hashCode.abs().toRadixString(16);
    final Directory parent = Directory('$_cacheRoot/$key');
    await parent.create(recursive: true);
    final Link link = Link('${parent.path}/project');
    if (await link.exists()) {
      try {
        final String target = await link.target();
        if (target == canonicalRoot) return link.path;
      } on FileSystemException {
        // Stale or broken — recreate below.
      }
      await link.delete();
    }
    await link.create(canonicalRoot);
    return link.path;
  }
}

/// Safe + canonical Flutter project roots for one iOS build job.
class FlutterIosSpaceSafeBuildSession {
  FlutterIosSpaceSafeBuildSession({
    required this.canonicalRoot,
    required this.safeBuildRoot,
  });

  final String canonicalRoot;
  final String safeBuildRoot;

  Future<Set<String>> unsafePathVariants() async {
    final Set<String> out = <String>{canonicalRoot};
    if (canonicalRoot.endsWith(Platform.pathSeparator)) {
      out.add(canonicalRoot.substring(0, canonicalRoot.length - 1));
    }
    return out
        .where((String p) =>
            FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild(p))
        .toSet();
  }
}
