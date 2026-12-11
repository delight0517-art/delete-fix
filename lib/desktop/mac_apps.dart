import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'silent_log.dart';

/// What kind of binary a `.app` actually contains.
///
/// We expose this to the user so they can answer the question
/// "is this app Mac-native, iPad-on-Mac, Flutter, Electron, …?"
/// without opening Info.plist by hand.
enum MacAppPlatform {
  macNative('macOS 네이티브', 'Mac을 위해 만들어진 일반 앱'),
  macCatalyst('Mac Catalyst', 'iPad 앱이 Mac 형태로 빌드됨'),
  iosOnMac('iOS on Apple Silicon', 'iPhone/iPad 앱이 Mac에서 그대로 돌아가는 중'),
  flutterMac('Flutter (Mac)', 'Flutter로 만든 Mac 앱'),
  electron('Electron (웹)', '웹 기술 + Chromium으로 만든 앱'),
  java('Java', 'JVM 기반 앱'),
  unknown('알 수 없음', '바이너리 종류를 못 알아냈어요');

  const MacAppPlatform(this.label, this.hint);
  final String label;
  final String hint;
}

/// Where this `.app` came from.
enum MacAppSource {
  appStore('Mac App Store', '정식 스토어에서 받은 앱'),
  download('웹 다운로드', '브라우저로 받은 dmg/zip에서 설치'),
  systemBuiltIn('Apple 기본 앱', '/System/Applications 안에 있는 앱'),
  developerBuilt('개발 빌드 (sideload)', '직접 만든 또는 개발자 서명 앱'),
  unknown('출처 모름', '');

  const MacAppSource(this.label, this.hint);
  final String label;
  final String hint;
}

/// Everything we know about one installed Mac app.
@immutable
class MacApp {
  const MacApp({
    required this.name,
    required this.bundlePath,
    required this.bundleId,
    required this.version,
    required this.shortVersion,
    required this.executableName,
    required this.executablePath,
    required this.platform,
    required this.source,
    required this.minimumOS,
    required this.signingTeam,
    required this.signingId,
    required this.downloadUrl,
    required this.installedAt,
    required this.lastModifiedAt,
    required this.sizeBytes,
    required this.isFlutter,
    required this.isElectron,
    required this.frameworks,
    required this.rawInfoPlist,
  });

  /// Display name (CFBundleDisplayName ?? CFBundleName ?? folder).
  final String name;

  /// Absolute path to the `.app` bundle on disk — this is the
  /// "원본 파일 / 어디서 왔는지" the user keeps asking about.
  final String bundlePath;

  final String? bundleId;
  final String? version; // CFBundleVersion (build)
  final String? shortVersion; // CFBundleShortVersionString (1.2.3)
  final String? executableName;
  final String? executablePath;

  final MacAppPlatform platform;
  final MacAppSource source;

  final String? minimumOS;
  final String? signingTeam;
  final String? signingId;
  final String? downloadUrl;

  final DateTime? installedAt;
  final DateTime? lastModifiedAt;
  final int? sizeBytes;

  final bool isFlutter;
  final bool isElectron;
  final List<String> frameworks;

  /// Full Info.plist as JSON, kept so the inspector can show every field
  /// without re-shelling out.
  final Map<String, dynamic> rawInfoPlist;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'bundlePath': bundlePath,
    'bundleId': bundleId,
    'version': version,
    'shortVersion': shortVersion,
    'executableName': executableName,
    'executablePath': executablePath,
    'platform': platform.name,
    'source': source.name,
    'minimumOS': minimumOS,
    'signingTeam': signingTeam,
    'signingId': signingId,
    'downloadUrl': downloadUrl,
    'installedAt': installedAt?.toIso8601String(),
    'lastModifiedAt': lastModifiedAt?.toIso8601String(),
    'sizeBytes': sizeBytes,
    'isFlutter': isFlutter,
    'isElectron': isElectron,
    'frameworks': frameworks,
    'rawInfoPlist': rawInfoPlist,
  };

  factory MacApp.fromJson(Map<String, dynamic> json) => MacApp(
    name: (json['name'] as String?) ?? '',
    bundlePath: (json['bundlePath'] as String?) ?? '',
    bundleId: json['bundleId'] as String?,
    version: json['version'] as String?,
    shortVersion: json['shortVersion'] as String?,
    executableName: json['executableName'] as String?,
    executablePath: json['executablePath'] as String?,
    platform: MacAppPlatform.values.firstWhere(
      (MacAppPlatform p) => p.name == json['platform'],
      orElse: () => MacAppPlatform.unknown,
    ),
    source: MacAppSource.values.firstWhere(
      (MacAppSource s) => s.name == json['source'],
      orElse: () => MacAppSource.unknown,
    ),
    minimumOS: json['minimumOS'] as String?,
    signingTeam: json['signingTeam'] as String?,
    signingId: json['signingId'] as String?,
    downloadUrl: json['downloadUrl'] as String?,
    installedAt: _parseDate(json['installedAt']),
    lastModifiedAt: _parseDate(json['lastModifiedAt']),
    sizeBytes: (json['sizeBytes'] as num?)?.toInt(),
    isFlutter: (json['isFlutter'] as bool?) ?? false,
    isElectron: (json['isElectron'] as bool?) ?? false,
    frameworks: ((json['frameworks'] as List<dynamic>?) ?? const <dynamic>[])
        .map((dynamic v) => v.toString())
        .toList(),
    rawInfoPlist:
        (json['rawInfoPlist'] as Map<String, dynamic>?) ?? <String, dynamic>{},
  );

  static DateTime? _parseDate(dynamic v) =>
      v is String ? DateTime.tryParse(v) : null;
}

/// Scans macOS install locations and produces a list of [MacApp]s.
///
/// Designed to be safe to run from a Flutter desktop process: every shell
/// call is wrapped, errors go to [SilentLog], and a scan completes even if
/// individual apps fail to parse.
class MacAppsScanner {
  MacAppsScanner({List<String>? scanRoots, bool includeUserDirectories = true})
    : _scanRoots = scanRoots ?? _defaultScanRoots,
      _includeUserDirectories = includeUserDirectories;

  /// Scan locations, in priority order. We check each directory only one
  /// level deep — apps are always direct children.
  static const List<String> _defaultScanRoots = <String>[
    '/Applications',
    '/Applications/Utilities',
    '/System/Applications',
    '/System/Applications/Utilities',
  ];
  final List<String> _scanRoots;
  final bool _includeUserDirectories;

  /// Concurrency cap so we don't fork hundreds of `plutil` processes at once.
  static const int _maxParallel = 8;

  /// [extraAppPaths] — additional `.app` bundles to inspect that aren't in
  /// the standard Application directories. Used to surface:
  ///   • Mac apps the user keeps on their Desktop
  ///   • Project builds in `<srcRoot>/build/macos/Build/Products/Release/`
  ///   • Currently-running apps whose bundle is in some other folder
  Future<List<MacApp>> scan({
    void Function(int done, int total)? onProgress,
    List<String> extraAppPaths = const <String>[],
    bool Function()? shouldCancel,
  }) async {
    final paths = await _collectAppPaths(
      extras: extraAppPaths,
      shouldCancel: shouldCancel,
    );
    if (shouldCancel?.call() ?? false) return <MacApp>[];
    paths.sort();

    final List<MacApp> out = <MacApp>[];
    int done = 0;
    onProgress?.call(0, paths.length);

    // Process in chunks so we keep UI responsive.
    for (int i = 0; i < paths.length; i += _maxParallel) {
      if (shouldCancel?.call() ?? false) break;
      final chunk = paths.sublist(i, (i + _maxParallel).clamp(0, paths.length));
      final results = await Future.wait<MacApp?>(chunk.map(_inspect));
      for (final MacApp? app in results) {
        if (app != null) out.add(app);
      }
      done += chunk.length;
      onProgress?.call(done, paths.length);
    }

    out.sort(
      (MacApp a, MacApp b) =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return out;
  }

  Future<List<String>> _collectAppPaths({
    List<String> extras = const <String>[],
    bool Function()? shouldCancel,
  }) async {
    final List<String> roots = <String>[..._scanRoots];
    if (_includeUserDirectories) {
      final home = Platform.environment['HOME'];
      if (home != null) {
        roots.add('$home/Applications');
        // The user's Desktop often holds either real .app bundles or Finder
        // aliases pointing to one. We check both kinds below.
        roots.add('$home/Desktop');
      }
    }

    final Set<String> seen = <String>{};
    for (final String root in roots) {
      if (shouldCancel?.call() ?? false) break;
      final Directory dir = Directory(root);
      if (!await dir.exists()) continue;
      try {
        await for (final FileSystemEntity entity in dir.list(
          followLinks: false,
        )) {
          if (shouldCancel?.call() ?? false) break;
          if (entity is Directory && entity.path.endsWith('.app')) {
            seen.add(entity.path);
            continue;
          }
          // On the Desktop, check whether a non-.app file is a Finder alias
          // that ultimately resolves to a `.app`. We skip this for system
          // application directories — they don't keep aliases.
          if (root.endsWith('/Desktop') && entity is File) {
            final String? resolved = await _resolveFinderAlias(entity.path);
            if (shouldCancel?.call() ?? false) break;
            if (resolved != null && resolved.endsWith('.app')) {
              seen.add(resolved);
            }
          }
        }
      } catch (e, st) {
        await SilentLog.error(
          'mac_scan_list',
          e,
          stackTrace: st,
          context: <String, Object?>{'root': root},
        );
      }
    }

    // Also include explicit extras (built-but-not-installed projects, etc.).
    for (final String extra in extras) {
      if (shouldCancel?.call() ?? false) break;
      if (extra.endsWith('.app') && await Directory(extra).exists()) {
        seen.add(extra);
      }
    }
    return seen.toList();
  }

  /// Resolves a Finder alias / shortcut file to its target. Returns null when
  /// the file isn't an alias or AppleScript fails. Uses `mdls` first to
  /// avoid the AppleScript spawn cost when not needed.
  Future<String?> _resolveFinderAlias(String path) async {
    try {
      final ProcessResult t = await Process.run('mdls', <String>[
        '-name',
        'kMDItemContentType',
        '-raw',
        path,
      ]);
      if (t.exitCode != 0) return null;
      final String contentType = t.stdout.toString().trim();
      if (contentType != 'com.apple.alias-file') return null;

      // Escape double quotes inside the path for AppleScript.
      final String escaped = path.replaceAll('"', r'\"');
      final ProcessResult r = await Process.run('osascript', <String>[
        '-e',
        'tell application "Finder" to POSIX path of (original item of '
            '(POSIX file "$escaped" as alias) as alias)',
      ]);
      if (r.exitCode != 0) return null;
      String resolved = r.stdout.toString().trim();
      // AppleScript sometimes returns the path with a trailing slash for dirs.
      if (resolved.endsWith('/')) {
        resolved = resolved.substring(0, resolved.length - 1);
      }
      return resolved.isEmpty ? null : resolved;
    } catch (_) {
      return null;
    }
  }

  Future<MacApp?> _inspect(String bundlePath) async {
    try {
      final infoPath = '$bundlePath/Contents/Info.plist';
      final Map<String, dynamic> info = await _readInfoPlist(infoPath);

      final String name =
          (info['CFBundleDisplayName'] as String?) ??
          (info['CFBundleName'] as String?) ??
          bundlePath.split('/').last.replaceAll('.app', '');

      final String? bundleId = info['CFBundleIdentifier'] as String?;
      final String? version = info['CFBundleVersion']?.toString();
      final String? shortVersion = info['CFBundleShortVersionString']
          ?.toString();
      final String? executableName = info['CFBundleExecutable'] as String?;
      final String? executablePath = executableName == null
          ? null
          : '$bundlePath/Contents/MacOS/$executableName';
      final String? minimumOS =
          info['LSMinimumSystemVersion']?.toString() ??
          info['MinimumOSVersion']?.toString();

      final List<String> frameworks = await _frameworks(bundlePath);
      final bool isFlutter = frameworks.any(
        (String f) => f.endsWith('FlutterMacOS.framework'),
      );
      final bool isElectron = await _isElectron(bundlePath, frameworks);

      final MacAppPlatform platform = _classifyPlatform(
        info: info,
        frameworks: frameworks,
        isFlutter: isFlutter,
        isElectron: isElectron,
      );

      final MacAppSource source = _classifySource(bundlePath, info);

      final String? downloadUrl = await _readWhereFroms(bundlePath);
      final _Sign sign = await _readSigning(bundlePath);

      final FileStat stat = await FileStat.stat(bundlePath);
      final int size = await _du(bundlePath);

      return MacApp(
        name: name,
        bundlePath: bundlePath,
        bundleId: bundleId,
        version: version,
        shortVersion: shortVersion,
        executableName: executableName,
        executablePath: executablePath,
        platform: platform,
        source: source,
        minimumOS: minimumOS,
        signingTeam: sign.team,
        signingId: sign.identifier,
        downloadUrl: downloadUrl,
        installedAt: stat.changed,
        lastModifiedAt: stat.modified,
        sizeBytes: size,
        isFlutter: isFlutter,
        isElectron: isElectron,
        frameworks: frameworks,
        rawInfoPlist: info,
      );
    } catch (e, st) {
      await SilentLog.error(
        'mac_inspect',
        e,
        stackTrace: st,
        context: <String, Object?>{'app': bundlePath},
      );
      return null;
    }
  }

  /// Convert Info.plist (binary or XML) to JSON via `plutil`.
  Future<Map<String, dynamic>> _readInfoPlist(String path) async {
    if (!await File(path).exists()) return <String, dynamic>{};
    try {
      final ProcessResult r = await Process.run('plutil', <String>[
        '-convert',
        'json',
        '-o',
        '-',
        path,
      ]);
      if (r.exitCode != 0) return <String, dynamic>{};
      final dynamic parsed = jsonDecode(r.stdout.toString());
      return parsed is Map<String, dynamic> ? parsed : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<List<String>> _frameworks(String bundlePath) async {
    final Directory fwDir = Directory('$bundlePath/Contents/Frameworks');
    if (!await fwDir.exists()) return const <String>[];
    final List<String> out = <String>[];
    try {
      await for (final FileSystemEntity entity in fwDir.list(
        followLinks: false,
      )) {
        out.add(entity.path.split('/').last);
      }
    } catch (_) {}
    return out;
  }

  Future<bool> _isElectron(String bundlePath, List<String> frameworks) async {
    if (frameworks.any(
      (String f) =>
          f == 'Electron Framework.framework' || f == 'Squirrel.framework',
    )) {
      return true;
    }
    final File asar = File('$bundlePath/Contents/Resources/app.asar');
    return asar.existsSync();
  }

  MacAppPlatform _classifyPlatform({
    required Map<String, dynamic> info,
    required List<String> frameworks,
    required bool isFlutter,
    required bool isElectron,
  }) {
    if (isFlutter) return MacAppPlatform.flutterMac;
    if (isElectron) return MacAppPlatform.electron;

    final dynamic requiresIPhoneOS = info['LSRequiresIPhoneOS'];
    if (requiresIPhoneOS == true) return MacAppPlatform.iosOnMac;

    final String platformName =
        (info['DTPlatformName'] as String?)?.toLowerCase() ?? '';
    final String sdkName = (info['DTSDKName'] as String?)?.toLowerCase() ?? '';

    if (platformName.contains('iphoneos') || sdkName.contains('iphoneos')) {
      return MacAppPlatform.iosOnMac;
    }
    if (sdkName.contains('macosx') || platformName.contains('macosx')) {
      // Mac Catalyst smell test: Mac SDK + iOS-style UIDeviceFamily entry.
      final dynamic devFamily = info['UIDeviceFamily'];
      if (devFamily is List && devFamily.contains(2)) {
        return MacAppPlatform.macCatalyst;
      }
      // JVM apps usually ship a JavaApplicationStub or a JRE.
      if (frameworks.any((String f) => f.toLowerCase().contains('jre')) ||
          (info['CFBundleExecutable'] as String?)?.toLowerCase().contains(
                'java',
              ) ==
              true) {
        return MacAppPlatform.java;
      }
      return MacAppPlatform.macNative;
    }

    return MacAppPlatform.unknown;
  }

  MacAppSource _classifySource(String bundlePath, Map<String, dynamic> info) {
    if (bundlePath.startsWith('/System/Applications/') ||
        bundlePath.startsWith('/System/Library/')) {
      return MacAppSource.systemBuiltIn;
    }
    final receipt = File('$bundlePath/Contents/_MASReceipt/receipt');
    if (receipt.existsSync()) return MacAppSource.appStore;
    return MacAppSource.unknown; // refined later when we read mdls/codesign
  }

  /// Reads `kMDItemWhereFroms` (Spotlight metadata for "where did you get
  /// this from"). Returns the first URL we find, or null.
  Future<String?> _readWhereFroms(String bundlePath) async {
    try {
      final ProcessResult r = await Process.run('mdls', <String>[
        '-name',
        'kMDItemWhereFroms',
        '-raw',
        bundlePath,
      ]);
      if (r.exitCode != 0) return null;
      final String raw = r.stdout.toString().trim();
      if (raw.isEmpty || raw == '(null)') return null;
      // Output looks like:  ("https://example.com/foo", "https://referrer")
      final RegExp urlRe = RegExp(r'"(https?://[^"]+)"');
      final Match? m = urlRe.firstMatch(raw);
      return m?.group(1);
    } catch (_) {
      return null;
    }
  }

  Future<_Sign> _readSigning(String bundlePath) async {
    try {
      final ProcessResult r = await Process.run('codesign', <String>[
        '-dvv',
        bundlePath,
      ]);
      // codesign writes everything to stderr.
      final String text = '${r.stderr}\n${r.stdout}'.trim();
      String? team;
      String? identifier;
      for (final String line in const LineSplitter().convert(text)) {
        if (line.startsWith('TeamIdentifier=')) {
          team = line.substring('TeamIdentifier='.length).trim();
        } else if (line.startsWith('Identifier=')) {
          identifier = line.substring('Identifier='.length).trim();
        }
      }
      return _Sign(team: team, identifier: identifier);
    } catch (_) {
      return const _Sign(team: null, identifier: null);
    }
  }

  /// Disk usage in bytes via `du -sk`.
  Future<int> _du(String path) async {
    try {
      final ProcessResult r = await Process.run('du', <String>['-sk', path]);
      if (r.exitCode != 0) return 0;
      final String out = r.stdout.toString().trim().split('\t').first;
      final int kb = int.tryParse(out) ?? 0;
      return kb * 1024;
    } catch (_) {
      return 0;
    }
  }
}

class _Sign {
  const _Sign({required this.team, required this.identifier});
  final String? team;
  final String? identifier;
}

/// Refines the source if the scanner couldn't tell from disk alone.
/// We do this *after* mdls/codesign so the merge logic is in one place.
MacApp refineSource(MacApp app) {
  if (app.source != MacAppSource.unknown) return app;
  if (app.downloadUrl != null && app.downloadUrl!.isNotEmpty) {
    return MacApp(
      name: app.name,
      bundlePath: app.bundlePath,
      bundleId: app.bundleId,
      version: app.version,
      shortVersion: app.shortVersion,
      executableName: app.executableName,
      executablePath: app.executablePath,
      platform: app.platform,
      source: MacAppSource.download,
      minimumOS: app.minimumOS,
      signingTeam: app.signingTeam,
      signingId: app.signingId,
      downloadUrl: app.downloadUrl,
      installedAt: app.installedAt,
      lastModifiedAt: app.lastModifiedAt,
      sizeBytes: app.sizeBytes,
      isFlutter: app.isFlutter,
      isElectron: app.isElectron,
      frameworks: app.frameworks,
      rawInfoPlist: app.rawInfoPlist,
    );
  }
  if (app.signingTeam != null && app.signingTeam!.isNotEmpty) {
    return MacApp(
      name: app.name,
      bundlePath: app.bundlePath,
      bundleId: app.bundleId,
      version: app.version,
      shortVersion: app.shortVersion,
      executableName: app.executableName,
      executablePath: app.executablePath,
      platform: app.platform,
      source: MacAppSource.developerBuilt,
      minimumOS: app.minimumOS,
      signingTeam: app.signingTeam,
      signingId: app.signingId,
      downloadUrl: app.downloadUrl,
      installedAt: app.installedAt,
      lastModifiedAt: app.lastModifiedAt,
      sizeBytes: app.sizeBytes,
      isFlutter: app.isFlutter,
      isElectron: app.isElectron,
      frameworks: app.frameworks,
      rawInfoPlist: app.rawInfoPlist,
    );
  }
  return app;
}
