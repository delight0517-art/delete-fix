import 'package:shared_preferences/shared_preferences.dart';

/// Controls repetitive RAM banners, dialogs, and UI that covers the main pane.
abstract final class UiNagPrefs {
  UiNagPrefs._();

  /// In-memory cache for UI that cannot await every frame.
  static bool minimizeRamNagsCache = false;

  static const String _kMinimizeRamNags = 'df_minimize_ram_nags_v1';
  static const String _kJobDrawerAutoExpand = 'df_job_drawer_auto_expand_v1';
  static const String _kLightweightScan = 'df_lightweight_project_scan_v1';
  static const String _kSnackClearPrevious = 'df_snack_clear_previous_v1';
  static const String _kTerminalBannerDismissed = 'df_terminal_banner_dismissed_v1';

  /// In-memory cache for [TerminalOnlyBuildBanner].
  static bool terminalBannerDismissedCache = false;

  /// No RAM AlertDialogs, no auto memory-safe from probe, hide orange iPhone banner.
  /// Builds still run; jetsam risk is on the user when RAM is truly low.
  static Future<void> refreshCache() async {
    minimizeRamNagsCache = await getMinimizeRamNags();
    terminalBannerDismissedCache = await getTerminalBannerDismissed();
  }

  static Future<bool> getTerminalBannerDismissed() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kTerminalBannerDismissed) ?? false;
  }

  static Future<void> setTerminalBannerDismissed(bool value) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kTerminalBannerDismissed, value);
    terminalBannerDismissedCache = value;
  }

  static Future<bool> getMinimizeRamNags() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kMinimizeRamNags) ?? false;
  }

  static Future<void> setMinimizeRamNags(bool value) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kMinimizeRamNags, value);
    minimizeRamNagsCache = value;
  }

  /// When false, new jobs do not auto-expand the bottom job drawer (less log cover).
  static Future<bool> getJobDrawerAutoExpand() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kJobDrawerAutoExpand) ?? true;
  }

  static Future<void> setJobDrawerAutoExpand(bool value) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kJobDrawerAutoExpand, value);
  }

  /// Shallower project walk + longer rescan cache (less RAM / disk during scan).
  static Future<bool> getLightweightProjectScan() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kLightweightScan) ?? false;
  }

  static Future<void> setLightweightProjectScan(bool value) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kLightweightScan, value);
  }

  /// Replace the previous floating SnackBar instead of stacking (default on).
  static Future<bool> getSnackClearPrevious() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kSnackClearPrevious) ?? true;
  }

  static Future<void> setSnackClearPrevious(bool value) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kSnackClearPrevious, value);
  }

  static Future<int> projectScanMaxDepth() async =>
      (await getLightweightProjectScan()) ? 4 : 6;

  static Future<Duration> unifiedScanMinGap() async =>
      (await getLightweightProjectScan())
          ? const Duration(minutes: 5)
          : const Duration(minutes: 2);
}
