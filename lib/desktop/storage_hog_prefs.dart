import 'package:shared_preferences/shared_preferences.dart';

/// Preferences for finding / removing large stale **developer** caches.
///
/// Mac `.app` bundles in /Applications are never auto-deleted — only manual
/// confirm in the storage sheet.
class StorageHogPrefs {
  StorageHogPrefs._();

  static const String _kAutoClean = 'df_storage_hog_auto_clean_v1';
  static const String _kAfterDays = 'df_storage_hog_after_days_v1';

  /// Default **off** — user opts in to automatic stale-cache cleanup.
  static Future<bool> getAutoCleanStaleDeveloperCaches() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kAutoClean) ?? false;
  }

  static Future<void> setAutoCleanStaleDeveloperCaches(bool value) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kAutoClean, value);
  }

  static Future<int> getAutoCleanAfterDays() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getInt(_kAfterDays) ?? 10;
  }

  static Future<void> setAutoCleanAfterDays(int days) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setInt(_kAfterDays, days.clamp(1, 90));
  }
}
