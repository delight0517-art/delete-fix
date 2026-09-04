import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// User preference: automatically open Xcode / workspace when a matching
/// recovery pattern is detected (macOS only; uses `open` / AppleScript).
class RecoveryPrefs {
  RecoveryPrefs._();

  static const String _kAutoOpen = 'df_recovery_auto_open_v1';
  /// When false (default): iPhone tab only lists **USB (`wired`)** transports.
  /// When true: list also includes **wireless / network** CoreDevice rows.
  static const String _kShowWirelessIosDevices =
      'df_show_wireless_ios_devices_v1';

  /// iPhone tab: target **iOS Simulator** instead of physical USB/CoreDevice.
  static const String _kIosSimulatorMode = 'df_ios_simulator_mode_v1';

  /// Last `flutter devices --machine` id for an iOS simulator (emulator: true).
  static const String _kIosSimulatorDeviceId = 'df_ios_simulator_device_id_v1';

  /// Last `DEVELOPMENT_TEAM` that succeeded in an iOS pbxproj autofix.
  static const String _kPreferredDevelopmentTeam =
      'df_preferred_development_team_v1';

  static Future<bool> getIosSimulatorMode() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kIosSimulatorMode) ?? false;
  }

  static Future<void> setIosSimulatorMode(bool value) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kIosSimulatorMode, value);
  }

  static Future<String?> getIosSimulatorDeviceId() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    final String? v = p.getString(_kIosSimulatorDeviceId);
    if (v == null || v.trim().isEmpty) return null;
    return v.trim();
  }

  static Future<void> setIosSimulatorDeviceId(String? id) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    if (id == null || id.trim().isEmpty) {
      await p.remove(_kIosSimulatorDeviceId);
      return;
    }
    await p.setString(_kIosSimulatorDeviceId, id.trim());
  }

  /// Default [true]: open Xcode / Runner workspace when we can infer `(cwd:)`.
  static Future<bool> getAutoOpenRecoveryUis() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kAutoOpen) ?? true;
  }

  static Future<void> setAutoOpenRecoveryUis(bool value) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kAutoOpen, value);
  }

  /// Default **false**: hide CoreDevice rows whose `transportType` is not `wired`.
  static Future<bool> getShowWirelessIosDevices() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kShowWirelessIosDevices) ?? false;
  }

  static Future<void> setShowWirelessIosDevices(bool value) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kShowWirelessIosDevices, value);
  }

  static Future<String?> getPreferredDevelopmentTeam() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    final String? v = p.getString(_kPreferredDevelopmentTeam);
    if (v == null || v.trim().length != 10) return null;
    return v.trim().toUpperCase();
  }

  static Future<void> setPreferredDevelopmentTeam(String teamId) async {
    final String t = teamId.trim().toUpperCase();
    if (t.length != 10) return;
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setString(_kPreferredDevelopmentTeam, t);
  }

  /// Native Xcode Terminal: `xcodebuild -configuration Debug` for faster
  /// day-to-day installs (larger binary; not App Store Release).
  static const String _kNativeIosFastDebugInstall =
      'df_native_ios_fast_debug_install_v1';

  static Future<bool> getNativeIosFastDebugInstall() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kNativeIosFastDebugInstall) ?? false;
  }

  /// XcodeGen (`project.yml`) projects default to **Debug** for fast iteration
  /// unless the user explicitly toggled the pref.
  static Future<bool> resolveNativeIosFastDebugInstall(String projectRoot) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    if (p.containsKey(_kNativeIosFastDebugInstall)) {
      return p.getBool(_kNativeIosFastDebugInstall)!;
    }
    final String root = projectRoot.trim();
    if (root.isEmpty) return false;
    return File('$root/project.yml').exists();
  }

  static Future<void> setNativeIosFastDebugInstall(bool value) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kNativeIosFastDebugInstall, value);
  }

  /// Back up the app's data container before install and restore it after, so a
  /// fresh reinstall (deleted app, bumped bundle id, conflict-uninstall) keeps
  /// schedules/settings. Baked into the generated script as the default for
  /// `DELETEFIX_PRESERVE_APP_DATA`. See `IosPreserveAppData`.
  static const String _kPreserveAppDataAcrossReinstall =
      'df_preserve_app_data_across_reinstall_v1';

  /// Default **false**: normal upgrade install already keeps app data via devicectl.
  /// Turn on only when you often delete the app / change bundle id and need
  /// backup before conflict-uninstall paths.
  static Future<bool> getPreserveAppDataAcrossReinstall() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kPreserveAppDataAcrossReinstall) ?? false;
  }

  static Future<void> setPreserveAppDataAcrossReinstall(bool value) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kPreserveAppDataAcrossReinstall, value);
  }
}
