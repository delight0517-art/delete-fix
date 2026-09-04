import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart';

import 'models.dart';

/// Loads PNG bytes for launcher tiles from Xcode asset catalogs and Mac `.app`
/// bundles (`sips` converts `.icns`).
class AppIconResolver {
  AppIconResolver._();

  static final Map<String, MemoryImage?> _cache = <String, MemoryImage?>{};
  static final Map<String, Uint8List?> _projectIconBytesCache =
      <String, Uint8List?>{};
  static const int _imageCacheCap = 160;
  static const int _projectIconBytesCacheCap = 120;

  static void clearMemoryCache() {
    _cache.clear();
    _projectIconBytesCache.clear();
  }

  /// Best AppIcon PNG under a Flutter/Xcode project root (deploy backlog).
  static Future<Uint8List?> projectIconBytes(String projectRoot) async {
    if (_projectIconBytesCache.containsKey(projectRoot)) {
      return _projectIconBytesCache[projectRoot];
    }
    try {
      final Uint8List? png = await _bestPngUnderRoot(projectRoot);
      _rememberProjectIconBytes(projectRoot, png);
      return png;
    } catch (_) {
      _rememberProjectIconBytes(projectRoot, null);
      return null;
    }
  }

  /// Icon for an iPhone app: linked Flutter/iOS project assets, then any Mac
  /// install with the same bundle identifier (often matches developer builds).
  static Future<ImageProvider?> launcherImageForIosApp({
    required InstalledIosApp app,
    required FlutterProject? matchedProject,
  }) async {
    final String key = app.bundleIdentifier;
    if (key.isEmpty) return null;
    if (_cache.containsKey(key)) return _cache[key];

    try {
      if (matchedProject != null) {
        final Uint8List? fromProj = await _bestPngUnderRoot(
          matchedProject.rootPath,
        );
        if (fromProj != null) {
          final MemoryImage img = MemoryImage(fromProj);
          _rememberImage(key, img);
          return img;
        }
        final String? macBuilt = matchedProject.recentMacAppPath;
        if (macBuilt != null && macBuilt.isNotEmpty) {
          final Uint8List? fromMac = await iconPngFromMacAppBundle(macBuilt);
          if (fromMac != null) {
            final MemoryImage img = MemoryImage(fromMac);
            _rememberImage(key, img);
            return img;
          }
        }
      }

      final String? path = await _mdfindAppPath(app.bundleIdentifier);
      if (path != null) {
        final Uint8List? fromDisk = await iconPngFromMacAppBundle(path);
        if (fromDisk != null) {
          final MemoryImage img = MemoryImage(fromDisk);
          _rememberImage(key, img);
          return img;
        }
      }
    } catch (_) {
      /* ignore */
    }

    _rememberImage(key, null);
    return null;
  }

  static Future<ImageProvider?> launcherImageForMacApp({
    required String bundlePath,
    required String cacheKey,
  }) async {
    if (_cache.containsKey(cacheKey)) return _cache[cacheKey];
    try {
      final Uint8List? png = await iconPngFromMacAppBundle(bundlePath);
      if (png == null) {
        _rememberImage(cacheKey, null);
        return null;
      }
      final MemoryImage img = MemoryImage(png);
      _rememberImage(cacheKey, img);
      return img;
    } catch (_) {
      _rememberImage(cacheKey, null);
      return null;
    }
  }

  static void _rememberImage(String key, MemoryImage? image) {
    _cache[key] = image;
    while (_cache.length > _imageCacheCap) {
      _cache.remove(_cache.keys.first);
    }
  }

  static void _rememberProjectIconBytes(String key, Uint8List? bytes) {
    _projectIconBytesCache[key] = bytes;
    while (_projectIconBytesCache.length > _projectIconBytesCacheCap) {
      _projectIconBytesCache.remove(_projectIconBytesCache.keys.first);
    }
  }

  static Future<Uint8List?> _bestPngUnderRoot(String root) async {
    final ProcessResult r = await Process.run('find', <String>[
      root,
      '-path',
      '*/AppIcon.appiconset/*.png',
      '-type',
      'f',
    ]);
    if (r.exitCode != 0) return null;
    final List<String> paths = LineSplitter.split(
      r.stdout.toString(),
    ).map((String s) => s.trim()).where((String s) => s.isNotEmpty).toList();
    if (paths.isEmpty) return null;

    int score(String p) {
      final String base = p.split('/').last.toLowerCase();
      if (base.contains('1024')) return 1000;
      if (base.contains('180')) return 500;
      if (base.contains('120')) return 400;
      if (base.contains('87')) return 300;
      if (base.contains('80')) return 280;
      if (base.contains('60')) return 250;
      if (base.contains('58')) return 240;
      if (base.contains('40')) return 200;
      if (base.contains('29')) return 100;
      try {
        return File(p).lengthSync();
      } catch (_) {
        return 0;
      }
    }

    paths.sort((String a, String b) => score(b).compareTo(score(a)));
    final File best = File(paths.first);
    if (!await best.exists()) return null;
    return best.readAsBytes();
  }

  static Future<String?> _mdfindAppPath(String bundleId) async {
    final ProcessResult r = await Process.run('mdfind', <String>[
      "kMDItemCFBundleIdentifier == '$bundleId'",
    ]);
    if (r.exitCode != 0) return null;
    for (final String raw in LineSplitter.split(r.stdout.toString())) {
      final String line = raw.trim();
      if (line.endsWith('.app')) return line;
    }
    return null;
  }

  /// Converts a suitable `.icns` inside [bundlePath] to PNG via `sips`.
  static Future<Uint8List?> iconPngFromMacAppBundle(String bundlePath) async {
    final File? icns = _pickIcns(bundlePath);
    if (icns == null) return null;
    final File tmp = File(
      '${Directory.systemTemp.path}/df_icns_${DateTime.now().microsecondsSinceEpoch}.png',
    );
    try {
      final ProcessResult r = await Process.run('sips', <String>[
        '-s',
        'format',
        'png',
        icns.path,
        '--out',
        tmp.path,
      ]);
      if (r.exitCode != 0 || !await tmp.exists()) return null;
      return tmp.readAsBytes();
    } finally {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {
        /* ignore */
      }
    }
  }

  static File? _pickIcns(String bundlePath) {
    final String app = bundlePath.endsWith('.app')
        ? bundlePath
        : '$bundlePath.app';
    final Directory res = Directory('$app/Contents/Resources');
    if (!res.existsSync()) return null;

    File? firstIcns;
    for (final FileSystemEntity e in res.listSync()) {
      if (e is! File) continue;
      final String n = e.path.split('/').last;
      if (n == 'AppIcon.icns') return e;
      if (n.toLowerCase() == 'applet.icns') firstIcns ??= e;
      if (n.endsWith('.icns')) firstIcns ??= e;
    }
    return firstIcns;
  }
}
