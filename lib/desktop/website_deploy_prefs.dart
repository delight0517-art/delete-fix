import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// User prefs for **Website** rows in 「Update all apps」 (npm dev in Terminal).
class WebsiteDeployPrefs {
  WebsiteDeployPrefs._();

  static const String _keyEnabled = 'deletefix_website_deploy_enabled_v1';
  static const String _keyDevCommands = 'deletefix_website_dev_commands_v1';

  /// Default **on** — user can turn off in 빌드 · Terminal settings.
  static Future<bool> getFeatureEnabled() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    return sp.getBool(_keyEnabled) ?? true;
  }

  static Future<void> setFeatureEnabled(bool value) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setBool(_keyEnabled, value);
  }

  /// Per-project override (`npm run dev`, `npm run start`, …).
  static Future<String> devCommandFor(String projectRoot) async {
    final Map<String, String> map = await _loadCommandMap();
    final String? saved = map[_norm(projectRoot)];
    if (saved != null && saved.trim().isNotEmpty) return saved.trim();
    return 'npm run dev';
  }

  static Future<void> setDevCommandFor(
    String projectRoot,
    String command,
  ) async {
    final Map<String, String> map = await _loadCommandMap();
    final String key = _norm(projectRoot);
    if (command.trim().isEmpty) {
      map.remove(key);
    } else {
      map[key] = command.trim();
    }
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setString(_keyDevCommands, jsonEncode(map));
  }

  static String _norm(String root) {
    try {
      return Directory(root.trim()).resolveSymbolicLinksSync();
    } catch (_) {
      return root.trim();
    }
  }

  static Future<Map<String, String>> _loadCommandMap() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    final String? raw = sp.getString(_keyDevCommands);
    if (raw == null || raw.isEmpty) return <String, String>{};
    try {
      final Map<String, dynamic> decoded =
          jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map(
        (String k, dynamic v) => MapEntry<String, String>(k, '$v'),
      );
    } catch (_) {
      return <String, String>{};
    }
  }
}
