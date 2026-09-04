import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User-selected **Mac folder** pinned to a specific on-phone app (bundle id).
/// Used when automatic scanning never finds the project — drag folder onto that
/// app row.
class ManualFolderLinks extends ChangeNotifier {
  ManualFolderLinks._();
  static final ManualFolderLinks instance = ManualFolderLinks._();

  static const String _prefsKey = 'manual_folder_links_map_v1';

  final Map<String, String> _bundleIdToPath = <String, String>{};
  bool _loaded = false;

  bool get loaded => _loaded;

  String? pathFor(String bundleId) => _bundleIdToPath[bundleId];

  bool hasLink(String bundleId) => _bundleIdToPath.containsKey(bundleId);

  Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        decoded.forEach((String k, dynamic v) {
          final path = v as String?;
          if (path != null && Directory(path).existsSync()) {
            _bundleIdToPath[k] = path;
          }
        });
      } catch (_) {/* ignore */}
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> linkFolder(String bundleId, String folderPath) async {
    _bundleIdToPath[bundleId] = folderPath;
    await _persist();
    notifyListeners();
  }

  Future<void> unlink(String bundleId) async {
    _bundleIdToPath.remove(bundleId);
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(_bundleIdToPath));
  }
}
