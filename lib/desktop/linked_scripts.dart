import 'dart:convert';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Saves small `.command` / `.sh` files **onto a specific phone app** (not “some
/// new job”). Files are copied into Application Support so drag‑from‑VS‑Code
/// “promise” drops still work.
///
/// Nothing here is shown to the user as “JSON” — we only persist a plain map
/// inside preferences.
class LinkedScripts extends ChangeNotifier {
  LinkedScripts._();
  static final LinkedScripts instance = LinkedScripts._();

  static const String _prefsKey = 'linked_scripts_map_v2';

  final Map<String, String> _bundleIdToPath = <String, String>{};
  bool _loaded = false;

  bool get loaded => _loaded;

  String? pathFor(String bundleId) => _bundleIdToPath[bundleId];

  Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        decoded.forEach((String k, dynamic v) {
          final path = v as String?;
          if (path != null && File(path).existsSync()) {
            _bundleIdToPath[k] = path;
          }
        });
      } catch (_) {/* ignore corrupt */}
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> linkToApp(String bundleId, XFile file) async {
    final root = await _supportRoot();
    final dir = Directory('$root/linked_scripts');
    await dir.create(recursive: true);

    final original =
        file.name.isNotEmpty ? file.name : file.path.split('/').last;
    String ext = '';
    if (original.contains('.')) {
      ext = '.${original.split('.').last}';
    }
    if (ext.length > 12) ext = '';
    if (ext.isEmpty) ext = '.command';

    var safe =
        bundleId.replaceAll(RegExp(r'[^a-zA-Z0-9_\-\.]'), '_');
    if (safe.isEmpty) safe = 'app_${bundleId.hashCode.abs()}';
    if (safe.length > 80) safe = safe.substring(0, 80);
    final destPath = '${dir.path}/${safe}_linked$ext';

    final bytes = await file.readAsBytes();
    await File(destPath).writeAsBytes(bytes);

    _bundleIdToPath[bundleId] = destPath;
    await _persist();
    notifyListeners();
  }

  Future<void> unlink(String bundleId) async {
    final path = _bundleIdToPath.remove(bundleId);
    if (path != null) {
      try {
        await File(path).delete();
      } catch (_) {/* ignore */}
    }
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(_bundleIdToPath));
  }

  Future<Directory> _supportRoot() async {
    final home = Platform.environment['HOME'] ?? '';
    final base =
        Directory('$home/Library/Application Support/dev.rogan.deletefix');
    if (!await base.exists()) await base.create(recursive: true);
    return base;
  }
}
