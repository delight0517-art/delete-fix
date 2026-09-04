import 'package:flutter/foundation.dart';

import 'ios_simulator_service.dart';
import 'recovery_prefs.dart';

/// User-controlled **Simulator mode** for the iPhone tab (separate from USB).
class IosSimulatorModeController extends ChangeNotifier {
  IosSimulatorModeController._();

  static final IosSimulatorModeController instance =
      IosSimulatorModeController._();

  bool _active = false;
  bool _busy = false;
  String? _selectedSimulatorId;
  String? _selectedSimulatorName;
  String? _statusKo;

  bool get active => _active;
  bool get busy => _busy;
  String? get selectedSimulatorId => _selectedSimulatorId;
  String? get selectedSimulatorName => _selectedSimulatorName;
  String? get statusKo => _statusKo;

  bool get hasSimulatorTarget =>
      _selectedSimulatorId != null && _selectedSimulatorId!.trim().isNotEmpty;

  Future<void> load() async {
    _active = await RecoveryPrefs.getIosSimulatorMode();
    _selectedSimulatorId = await RecoveryPrefs.getIosSimulatorDeviceId();
    notifyListeners();
  }

  Future<bool> setActive(bool on) async {
    if (_busy) return _active;
    _busy = true;
    _statusKo = on ? '시뮬레이터 준비 중…' : null;
    notifyListeners();

    try {
      if (on) {
        final FlutterSimulatorDevice? sim =
            await IosSimulatorService.pickBestSimulator(
          preferId: _selectedSimulatorId,
        );
        if (sim == null) {
          _statusKo = 'Flutter에 iOS 시뮬레이터가 없어요. Xcode → Platforms 확인';
          _busy = false;
          notifyListeners();
          return false;
        }
        await IosSimulatorService.openSimulatorApp();
        await IosSimulatorService.bootSimulator(sim.id);
        _selectedSimulatorId = sim.id;
        _selectedSimulatorName = sim.name;
        await RecoveryPrefs.setIosSimulatorDeviceId(sim.id);
        _active = true;
        await RecoveryPrefs.setIosSimulatorMode(true);
        _statusKo = '${sim.name} · 시뮬 모드';
      } else {
        _active = false;
        await RecoveryPrefs.setIosSimulatorMode(false);
        _statusKo = null;
      }
      _busy = false;
      notifyListeners();
      return _active == on;
    } catch (e) {
      _statusKo = '시뮬 모드 오류: $e';
      _busy = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> refreshSimulator() async {
    if (!_active) return;
    _busy = true;
    notifyListeners();
    final FlutterSimulatorDevice? sim =
        await IosSimulatorService.pickBestSimulator(
      preferId: _selectedSimulatorId,
    );
    if (sim != null) {
      _selectedSimulatorId = sim.id;
      _selectedSimulatorName = sim.name;
      await RecoveryPrefs.setIosSimulatorDeviceId(sim.id);
      _statusKo = '${sim.name} · 시뮬 모드';
    }
    _busy = false;
    notifyListeners();
  }
}
