import 'package:flutter_test/flutter_test.dart';
import 'package:app_delete_assistant/desktop/automatic_ios_inventory_policy.dart';

void main() {
  test(
    'automatic scan defers inventory until the selected phone tunnel is up',
    () {
      expect(
        shouldDeferAutomaticIosAppsInventory(
          automatic: true,
          selectedDeviceTunnelConnected: false,
          selectedDeviceIsWired: false,
        ),
        isTrue,
      );
      expect(
        shouldDeferAutomaticIosAppsInventory(
          automatic: true,
          selectedDeviceTunnelConnected: true,
          selectedDeviceIsWired: false,
        ),
        isFalse,
      );
      expect(
        shouldDeferAutomaticIosAppsInventory(
          automatic: true,
          selectedDeviceTunnelConnected: false,
          selectedDeviceIsWired: true,
        ),
        isFalse,
      );
      expect(
        shouldDeferAutomaticIosAppsInventory(
          automatic: true,
          selectedDeviceTunnelConnected: false,
          selectedDeviceIsWired: false,
        ),
        isTrue,
      );
    },
  );

  test('manual refresh keeps its existing inventory behavior', () {
    expect(
      shouldDeferAutomaticIosAppsInventory(
        automatic: false,
        selectedDeviceTunnelConnected: false,
        selectedDeviceIsWired: false,
      ),
      isFalse,
    );
  });
}
