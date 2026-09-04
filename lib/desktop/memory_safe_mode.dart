import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'silent_log.dart';
import 'system_pressure_probe.dart';
import 'ui_nag_prefs.dart';

/// Reduces in-app CoreDevice fan-out when macOS signals memory pressure or when
/// [DELETE_FIX_LOW_MEMORY] is set at process start.
///
/// **What this does *not* do:** launching Delete Fix from an external Terminal
/// does not move `flutter` / `xcodebuild` RAM out of the GUI process — those
/// already run as child processes. This mode mainly **slows** phone diagnostics
/// polling and **defers** the first iPhone-tab device scan slightly.
class MemorySafeModeController extends ChangeNotifier {
  MemorySafeModeController._();
  static final MemorySafeModeController instance = MemorySafeModeController._();

  static const String _kPref = 'df_memory_safe_mode_v1';
  static const String _kEnv = 'DELETE_FIX_LOW_MEMORY';

  bool _bootEnvLowMemory = false;
  bool _active = false;
  DateTime? _lastPressureLog;

  bool get active => _active;

  /// True when this run started with [_kEnv] set (informational for UI copy).
  bool get bootstrappedFromLowMemoryEnv => _bootEnvLowMemory;

  Duration get diagnosticsPollInterval =>
      _active ? const Duration(seconds: 60) : const Duration(seconds: 5);

  Future<void> bootstrap() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    final bool pref = p.getBool(_kPref) ?? false;
    final String ev = (Platform.environment[_kEnv] ?? '').toLowerCase().trim();
    _bootEnvLowMemory =
        ev == '1' || ev == 'true' || ev == 'yes' || ev == 'on';
    _active = pref || _bootEnvLowMemory;
    // #region agent log
    _agentLog(
      'H1',
      'memory_safe_mode.dart:bootstrap',
      'bootstrap_done',
      <String, Object?>{
        'pref': pref,
        'envLow': _bootEnvLowMemory,
        'active': _active,
      },
    );
    // #endregion
    if (_active) {
      await SilentLog.info(
        'memory_safe_mode',
        'bootstrap active=1 pref=$pref env=$_bootEnvLowMemory',
      );
    }
    notifyListeners();
  }

  Future<void> setUserPreferred(bool on) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kPref, on);
    _active = on;
    // #region agent log
    _agentLog(
      'H4',
      'memory_safe_mode.dart:setUserPreferred',
      'user_toggle',
      <String, Object?>{'on': on},
    );
    // #endregion
    await SilentLog.info('memory_safe_mode', 'user_set active=$on');
    notifyListeners();
  }

  /// Turns on memory-safe mode when [snap] says RAM is tight — no extra tap.
  /// Persists like a user toggle so polling stays slow until they turn it off.
  Future<void> applyAutoFromRamProbe(
    SystemPressureSnapshot snap, {
    required String reason,
  }) async {
    if (await UiNagPrefs.getMinimizeRamNags()) {
      return;
    }
    if (!snap.shouldAutoEnableMemorySafeMode) {
      // #region agent log
      _agentLog(
        'H6',
        'memory_safe_mode.dart:applyAutoFromRamProbe',
        'skip_auto_ram_ok',
        <String, Object?>{
          'reason': reason,
          'freeRamMb': snap.freeRamMb,
        },
      );
      // #endregion
      return;
    }
    if (_active) return;
    await setUserPreferred(true);
    // #region agent log
    _agentLog(
      'H6',
      'memory_safe_mode.dart:applyAutoFromRamProbe',
      'auto_on_from_probe',
      <String, Object?>{
        'reason': reason,
        'freeRamMb': snap.freeRamMb,
      },
    );
    // #endregion
    await SilentLog.info(
      'memory_safe_mode',
      'auto_on_from_ram_probe reason=$reason ${snap.oneLine()}',
    );
  }

  Future<void> onMemoryPressure() async {
    // #region agent log
    _agentLog(
      'H2',
      'memory_safe_mode.dart:onMemoryPressure',
      'pressure_signal',
      <String, Object?>{'wasActive': _active},
    );
    // #endregion
    if (!_active) {
      await setUserPreferred(true);
      await SilentLog.info(
        'memory_safe_mode',
        'auto_enabled reason=didHaveMemoryPressure',
      );
      return;
    }
    final DateTime now = DateTime.now();
    if (_lastPressureLog == null ||
        now.difference(_lastPressureLog!) > const Duration(seconds: 45)) {
      _lastPressureLog = now;
      await SilentLog.info(
        'memory_safe_mode',
        'memory_pressure_while_active',
      );
    }
  }

  void _agentLog(
    String hypothesisId,
    String location,
    String message,
    Map<String, Object?> data,
  ) {
    try {
      File(
        '/Users/rogan/Desktop/appDev/devtool/17AppDelete/.cursor/debug-6965a8.log',
      ).writeAsStringSync(
        '${jsonEncode(<String, Object?>{
          'sessionId': '6965a8',
          'hypothesisId': hypothesisId,
          'location': location,
          'message': message,
          'data': data,
          'timestamp': DateTime.now().millisecondsSinceEpoch,
        })}\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {}
  }
}
