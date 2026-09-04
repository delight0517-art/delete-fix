import 'package:shared_preferences/shared_preferences.dart';

/// User-configurable folders for build artifacts (Android export, etc.).
class BuildOutputPrefs {
  BuildOutputPrefs._();

  static const String _keyAndroidExportDir =
      'deletefix_android_apk_export_dir_v1';
  static const String _keyAndroidAabExportDir =
      'deletefix_android_aab_export_dir_v1';

  /// Desktop folder for finished APKs (KakaoTalk). Empty → default.
  static Future<String?> getCustomAndroidExportDirectory() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    final String? v = sp.getString(_keyAndroidExportDir);
    if (v == null || v.trim().isEmpty) return null;
    return v.trim();
  }

  static Future<void> setCustomAndroidExportDirectory(String? path) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    if (path == null || path.trim().isEmpty) {
      await sp.remove(_keyAndroidExportDir);
    } else {
      await sp.setString(_keyAndroidExportDir, path.trim());
    }
  }

  /// Play Store `.aab` copy destination (defaults to Desktop folder).
  static Future<String?> getCustomAndroidAabExportDirectory() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    return sp.getString(_keyAndroidAabExportDir);
  }

  static Future<void> setCustomAndroidAabExportDirectory(String? path) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    if (path == null || path.trim().isEmpty) {
      await sp.remove(_keyAndroidAabExportDir);
    } else {
      await sp.setString(_keyAndroidAabExportDir, path.trim());
    }
  }
}
