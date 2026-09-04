import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether the **Android** top tab is visible (default on for solo dev use).
class AndroidExportPrefs extends ChangeNotifier {
  AndroidExportPrefs._();
  static final AndroidExportPrefs instance = AndroidExportPrefs._();

  static const String _showTabKey = 'show_android_export_tab_v1';
  static const String _lastExportsKey = 'android_last_export_apk_map_v1';
  static const String _lastAabExportsKey = 'android_last_export_aab_map_v1';

  bool _showAndroidTab = true;
  final Map<String, String> _lastExportByProject = <String, String>{};
  final Map<String, String> _lastAabExportByProject = <String, String>{};
  bool _loaded = false;

  bool get loaded => _loaded;
  bool get showAndroidTab => _showAndroidTab;

  String? lastExportPathFor(String projectRoot) =>
      _lastExportByProject[projectRoot];

  String? lastAabExportPathFor(String projectRoot) =>
      _lastAabExportByProject[projectRoot];

  Future<void> load() async {
    if (_loaded) return;
    final SharedPreferences sp = await SharedPreferences.getInstance();
    _showAndroidTab = sp.getBool(_showTabKey) ?? true;
    final String? raw = sp.getString(_lastExportsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final Map<String, dynamic> decoded =
            jsonDecode(raw) as Map<String, dynamic>;
        for (final MapEntry<String, dynamic> e in decoded.entries) {
          if (e.value is String) {
            _lastExportByProject[e.key] = e.value as String;
          }
        }
      } catch (_) {/* ignore */}
    }
    final String? aabRaw = sp.getString(_lastAabExportsKey);
    if (aabRaw != null && aabRaw.isNotEmpty) {
      try {
        final Map<String, dynamic> decoded =
            jsonDecode(aabRaw) as Map<String, dynamic>;
        for (final MapEntry<String, dynamic> e in decoded.entries) {
          if (e.value is String) {
            _lastAabExportByProject[e.key] = e.value as String;
          }
        }
      } catch (_) {/* ignore */}
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> setShowAndroidTab(bool value) async {
    if (_showAndroidTab == value) return;
    _showAndroidTab = value;
    notifyListeners();
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setBool(_showTabKey, value);
  }

  Future<void> rememberExport({
    required String projectRoot,
    required String apkPath,
  }) async {
    _lastExportByProject[projectRoot] = apkPath;
    notifyListeners();
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setString(_lastExportsKey, jsonEncode(_lastExportByProject));
  }

  Future<void> rememberAabExport({
    required String projectRoot,
    required String aabPath,
  }) async {
    _lastAabExportByProject[projectRoot] = aabPath;
    notifyListeners();
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setString(_lastAabExportsKey, jsonEncode(_lastAabExportByProject));
  }
}
