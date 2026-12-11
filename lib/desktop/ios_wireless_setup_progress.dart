import 'package:shared_preferences/shared_preferences.dart';

/// Remembers **Delete Fix–side** wireless setup milestones on this Mac.
///
/// **Not stored here:** Apple's Xcode 「Connect via network」pairing — that
/// lives in Xcode/macOS and can outlive Delete Fix or break after iOS updates.
class IosWirelessSetupProgress {
  IosWirelessSetupProgress._();

  static const String _kListEnabledOnce = 'df_wireless_list_enabled_once_v1';
  static const String _kSawWirelessRow = 'df_wireless_saw_row_v1';
  static const String _kSawWirelessReady = 'df_wireless_saw_ready_v1';
  static const String _kLastReadyAt = 'df_wireless_last_ready_at_v1';
  static const String _kLastReadyDevice = 'df_wireless_last_ready_device_v1';
  static const String _kDeploySuccessOnce = 'df_wireless_deploy_ok_once_v1';

  static Future<bool> get listEnabledOnce async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kListEnabledOnce) ?? false;
  }

  static Future<bool> get sawWirelessRow async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kSawWirelessRow) ?? false;
  }

  static Future<bool> get sawWirelessReady async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kSawWirelessReady) ?? false;
  }

  static Future<bool> get deploySucceededOnce async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getBool(_kDeploySuccessOnce) ?? false;
  }

  static Future<DateTime?> get lastReadyAt async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    final String? raw = p.getString(_kLastReadyAt);
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  static Future<String?> get lastReadyDeviceName async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getString(_kLastReadyDevice);
  }

  static Future<void> markListEnabledOnce() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kListEnabledOnce, true);
  }

  /// Call after devicectl scan when counts are known.
  static Future<void> recordScan({
    required int wirelessDeviceCount,
    required int wirelessReadyCount,
    String? readyDeviceName,
  }) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    if (wirelessDeviceCount > 0) {
      await p.setBool(_kSawWirelessRow, true);
    }
    if (wirelessReadyCount > 0) {
      await p.setBool(_kSawWirelessReady, true);
      await p.setString(_kLastReadyAt, DateTime.now().toIso8601String());
      if (readyDeviceName != null && readyDeviceName.trim().isNotEmpty) {
        await p.setString(_kLastReadyDevice, readyDeviceName.trim());
      }
    }
  }

  static Future<void> markDeploySucceeded() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kDeploySuccessOnce, true);
  }

  static Future<IosWirelessProgressSnapshot> loadSnapshot({
    required bool wirelessListEnabled,
    required int wirelessDeviceCount,
    required int wirelessReadyCount,
  }) async {
    return IosWirelessProgressSnapshot(
      listEnabledOnce: await listEnabledOnce,
      sawWirelessRow: await sawWirelessRow,
      sawWirelessReady: await sawWirelessReady,
      deploySucceededOnce: await deploySucceededOnce,
      lastReadyAt: await lastReadyAt,
      lastReadyDeviceName: await lastReadyDeviceName,
      wirelessListEnabled: wirelessListEnabled,
      wirelessDeviceCount: wirelessDeviceCount,
      wirelessReadyCount: wirelessReadyCount,
    );
  }
}

class IosWirelessProgressSnapshot {
  const IosWirelessProgressSnapshot({
    required this.listEnabledOnce,
    required this.sawWirelessRow,
    required this.sawWirelessReady,
    required this.deploySucceededOnce,
    required this.lastReadyAt,
    required this.lastReadyDeviceName,
    required this.wirelessListEnabled,
    required this.wirelessDeviceCount,
    required this.wirelessReadyCount,
  });

  final bool listEnabledOnce;
  final bool sawWirelessRow;
  final bool sawWirelessReady;
  final bool deploySucceededOnce;
  final DateTime? lastReadyAt;
  final String? lastReadyDeviceName;
  final bool wirelessListEnabled;
  final int wirelessDeviceCount;
  final int wirelessReadyCount;

  bool get isReadyNow => wirelessReadyCount > 0;

  /// Steps 2–6 that Delete Fix can observe (step 1 = same Wi‑Fi, manual).
  int get completedObservableSteps {
    int n = 0;
    if (sawWirelessRow || wirelessDeviceCount > 0) n++;
    if (listEnabledOnce || wirelessListEnabled) n++;
    if (wirelessDeviceCount > 0) n++;
    if (wirelessReadyCount > 0 || sawWirelessReady) n++;
    if (deploySucceededOnce) n++;
    return n.clamp(0, 5);
  }

  /// User-facing: mostly one-time, with rare redo cases.
  String get pairingMemoryKo {
    if (deploySucceededOnce) {
      return '이 Mac에서는 무선 배포에 성공한 적이 있어요. '
          '폰·Mac·Wi‑Fi가 같으면 보통 다시 USB 없이 됩니다.';
    }
    if (isReadyNow) {
      return '지금 무선 iPhone이 준비됐어요. Xcode 페어링은 Mac이 기억합니다 '
          '(Delete Fix는 목록·진행만 기억).';
    }
    if (sawWirelessRow) {
      return '예전에 무선 iPhone이 보였어요. 지금 안 보이면 Wi‑Fi·Xcode Devices를 '
          '다시 확인하세요 (iOS 업데이트 후 한 번 더 필요할 수 있음).';
    }
    return '처음 한 번: USB → Xcode 「Connect via network」가 핵심입니다. '
        '그 다음부터는 같은 Wi‑Fi에서 보통 USB 없이 됩니다.';
  }
}
