import 'package:flutter/material.dart';

import 'platform_delivery_panel.dart';

export 'platform_delivery_panel.dart' show PlatformDeliveryAdvancedAction;

/// Android tab only — **보내기 / 내 기기** for APK (no iOS callbacks).
class AndroidDeliveryPanel extends StatelessWidget {
  const AndroidDeliveryPanel({
    super.key,
    required this.busy,
    required this.deviceConnected,
    required this.onSend,
    required this.onMyDevice,
    this.advancedActions = const <PlatformDeliveryAdvancedAction>[],
  });

  final bool busy;
  final bool deviceConnected;
  final VoidCallback onSend;
  final VoidCallback onMyDevice;
  final List<PlatformDeliveryAdvancedAction> advancedActions;

  @override
  Widget build(BuildContext context) {
    return PlatformDeliveryPanel(
      busy: busy,
      hasIos: false,
      hasAndroid: true,
      androidDeviceConnected: deviceConnected,
      onAndroidSend: onSend,
      onAndroidMyDevice: onMyDevice,
      advancedActions: advancedActions,
    );
  }
}
