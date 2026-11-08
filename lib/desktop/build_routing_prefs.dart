import 'package:shared_preferences/shared_preferences.dart';

/// How Delete Fix starts Flutter iOS builds (Mac + iPhone tabs).
enum IosBuildRoutePreference {
  /// Show route sheet when risk is elevated (or always before build if forced).
  ask,

  /// Always run inside Delete Fix (memory gate may still warn).
  inApp,

  /// Open Terminal.app script immediately — GUI build pipeline skipped.
  terminal,
}

/// User-controlled routing preferences for iOS builds.
class BuildRoutingPrefs {
  BuildRoutingPrefs._();

  static const String _keyAutoTerminal = 'deletefix_auto_terminal_on_pressure';
  static const String _keyDefaultRoute = 'deletefix_default_ios_build_route';
  static const String _keySiblingBundleSuffix =
      'deletefix_sibling_bundle_suffix';
  static const String _keyAskBeforeEveryBuild =
      'deletefix_ask_ios_route_every_build';
  static const String _keySerialTerminalInstalls =
      'deletefix_serial_terminal_installs_v1';
  static const String _keyAutoRetryOnFailure =
      'deletefix_auto_retry_on_failure_v1';
  static const String _keyAutoAiFixOnFailure =
      'deletefix_auto_ai_fix_on_failure_v1';
  static const String _keyAutoRetryMaxAttempts =
      'deletefix_auto_retry_max_attempts_v1';
  static const String _keyAndroidApkAutopilot =
      'deletefix_android_apk_autopilot_v1';
  static const String _keyTerminalOnlyBuilds =
      'deletefix_terminal_only_builds_v1';

  /// Delay between auto retries (seconds); multiplied by attempt number.
  static const int autoRetryDelaySeconds = 20;

  /// When true (default), failed jobs with [JobRetrySpec] retry automatically.

  /// When true (default), failed jobs automatically open Only Chat to fix errors up to max attempts.
  static Future<bool> getAutoAiFixOnFailure() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    return sp.getBool(_keyAutoAiFixOnFailure) ?? true;
  }

  static Future<void> setAutoAiFixOnFailure(bool value) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setBool(_keyAutoAiFixOnFailure, value);
  }

  static Future<bool> getAutoRetryOnFailure() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    return sp.getBool(_keyAutoRetryOnFailure) ?? true;
  }

  static Future<void> setAutoRetryOnFailure(bool value) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setBool(_keyAutoRetryOnFailure, value);
  }

  static Future<int> getAutoRetryMaxAttempts() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    return sp.getInt(_keyAutoRetryMaxAttempts) ?? 3;
  }

  static Future<void> setAutoRetryMaxAttempts(int value) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setInt(
      _keyAutoRetryMaxAttempts,
      value.clamp(1, 5),
    );
  }

  /// When true: automated deploy coordinator serializes Terminal installs;
  /// per-project 「Terminal」 buttons still launch immediately (parallel).
  static Future<bool> getSerialTerminalInstalls() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    return sp.getBool(_keySerialTerminalInstalls) ?? false;
  }

  static Future<void> setSerialTerminalInstalls(bool value) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setBool(_keySerialTerminalInstalls, value);
  }

  static Future<bool> getAutoTerminalOnPressure() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    return sp.getBool(_keyAutoTerminal) ?? true;
  }

  static Future<void> setAutoTerminalOnPressure(bool value) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setBool(_keyAutoTerminal, value);
  }

  static Future<IosBuildRoutePreference> getDefaultIosBuildRoute() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    final String? raw = sp.getString(_keyDefaultRoute);
    return _parseRoute(raw) ?? IosBuildRoutePreference.terminal;
  }

  static Future<void> setDefaultIosBuildRoute(
    IosBuildRoutePreference value,
  ) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setString(_keyDefaultRoute, value.name);
  }

  /// When true, show the route sheet even if risk looks low (Mac + iPhone).
  static Future<bool> getAskBeforeEveryIosBuild() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    return sp.getBool(_keyAskBeforeEveryBuild) ?? false;
  }

  static Future<void> setAskBeforeEveryIosBuild(bool value) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setBool(_keyAskBeforeEveryBuild, value);
  }

  static Future<String?> getSiblingBundleSuffix() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    final String? v = sp.getString(_keySiblingBundleSuffix);
    if (v == null || v.trim().isEmpty) return null;
    return v.trim();
  }

  static Future<void> setSiblingBundleSuffix(String? suffix) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    if (suffix == null || suffix.trim().isEmpty) {
      await sp.remove(_keySiblingBundleSuffix);
    } else {
      await sp.setString(_keySiblingBundleSuffix, suffix.trim());
    }
  }

  /// When true (default), Delete Fix never runs in-app flutter/xcodebuild/Gradle
  /// installers — only Terminal.app scripts (crash-safe policy).
  static Future<bool> getTerminalOnlyBuilds() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    return sp.getBool(_keyTerminalOnlyBuilds) ?? true;
  }

  static Future<void> setTerminalOnlyBuilds(bool value) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setBool(_keyTerminalOnlyBuilds, value);
    if (value) {
      await setDefaultIosBuildRoute(IosBuildRoutePreference.terminal);
    }
  }

  /// Gradle/SDK/cache repair before one APK rebuild retry (default on).
  static Future<bool> getAndroidApkAutopilot() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    return sp.getBool(_keyAndroidApkAutopilot) ?? true;
  }

  static Future<void> setAndroidApkAutopilot(bool value) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setBool(_keyAndroidApkAutopilot, value);
  }

  static IosBuildRoutePreference? _parseRoute(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    for (final IosBuildRoutePreference p in IosBuildRoutePreference.values) {
      if (p.name == raw) return p;
    }
    return null;
  }
}
