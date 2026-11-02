import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'mac_apps.dart';
import 'project_store.dart';
import 'running_mac_apps.dart';
import 'silent_log.dart';

/// On-disk cache of the last [MacApp] scan, plus a [ChangeNotifier] for the
/// UI to listen to.
///
/// File: `~/Library/Application Support/dev.rogan.deletefix/mac_apps.json`
///
/// We persist scans because the user explicitly asked the app to "remember"
/// what it saw — opening the Mac tab two days later should still surface the
/// same info even before a fresh scan finishes.
class MacAppStore extends ChangeNotifier {
  MacAppStore._();
  static final MacAppStore instance = MacAppStore._();

  static const String _folderName = 'dev.rogan.deletefix';
  static const String _fileName = 'mac_apps.json';

  List<MacApp> _apps = const <MacApp>[];
  DateTime? _scannedAt;
  bool _scanning = false;
  bool _scanCancellationRequested = false;
  int _progressDone = 0;
  int _progressTotal = 0;

  List<MacApp> get apps => _apps;
  DateTime? get scannedAt => _scannedAt;
  bool get scanning => _scanning;
  int get progressDone => _progressDone;
  int get progressTotal => _progressTotal;

  void cancelActiveScan() {
    if (_scanning) _scanCancellationRequested = true;
  }

  /// Load whatever was previously cached. Safe to call multiple times.
  Future<void> load() async {
    try {
      final File f = await _file();
      if (!await f.exists()) return;
      final String text = await f.readAsString();
      if (text.trim().isEmpty) return;
      final dynamic decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) return;
      final List<dynamic> rawApps =
          (decoded['apps'] as List<dynamic>?) ?? const <dynamic>[];
      _apps = rawApps
          .whereType<Map<String, dynamic>>()
          .map(MacApp.fromJson)
          .toList();
      final String? at = decoded['scannedAt'] as String?;
      _scannedAt = at == null ? null : DateTime.tryParse(at);
      notifyListeners();
    } catch (e, st) {
      await SilentLog.error('mac_store_load', e, stackTrace: st);
    }
  }

  /// Run a fresh scan, persist it, and notify listeners.
  Future<void> rescan() async {
    if (_scanning) return;
    _scanCancellationRequested = false;
    _scanning = true;
    _progressDone = 0;
    _progressTotal = 0;
    notifyListeners();

    try {
      // Pull every "extra" .app path we know about so the scan also covers
      // bundles that aren't in /Applications:
      //   • each detected Flutter project's most recent build
      //   • each currently-running Mac app's bundle path
      // (~/Desktop is already walked by the scanner itself.)
      final Set<String> extras = <String>{};
      for (final p in ProjectStore.instance.projects) {
        final String? path = p.recentMacAppPath;
        if (path != null) extras.add(path);
      }
      for (final running in RunningAppsService.instance.apps) {
        extras.add(running.bundlePath);
      }

      final List<MacApp> raw = await MacAppsScanner().scan(
        extraAppPaths: extras.toList(),
        shouldCancel: () => _scanCancellationRequested,
        onProgress: (int done, int total) {
          _progressDone = done;
          _progressTotal = total;
          notifyListeners();
        },
      );
      if (_scanCancellationRequested) return;
      _apps = raw.map(refineSource).toList();
      _scannedAt = DateTime.now();
      await _save();
    } catch (e, st) {
      await SilentLog.error('mac_store_rescan', e, stackTrace: st);
    } finally {
      _scanning = false;
      notifyListeners();
    }
  }

  Future<void> _save() async {
    try {
      final File f = await _file();
      final String text = jsonEncode(<String, dynamic>{
        'scannedAt': _scannedAt?.toIso8601String(),
        'apps': _apps.map((MacApp a) => a.toJson()).toList(),
      });
      await f.writeAsString(text);
    } catch (e, st) {
      await SilentLog.error('mac_store_save', e, stackTrace: st);
    }
  }

  Future<File> _file() async {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    final Directory dir =
        Directory('$home/Library/Application Support/$_folderName');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File('${dir.path}/$_fileName');
  }
}
