import 'package:app_delete_assistant/desktop/android_device_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parse adb devices output', () {
    const String sample = '''
List of devices attached
R5CR30ABCDE	device usb:1-1 product:dm1q model:SM_S911N device:dm1q transport_id:5

''';
    final List<ConnectedAndroidDevice> list =
        AndroidDeviceProbe.listDevicesFromOutput(sample);
    expect(list.length, 1);
    expect(list.first.serial, 'R5CR30ABCDE');
    expect(list.first.isReady, isTrue);
    expect(list.first.model, 'SM_S911N');
  });
}
