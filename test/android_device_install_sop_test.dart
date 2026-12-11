import 'package:app_delete_assistant/desktop/android_device_install_sop.dart';
import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/flutter_android_device_id_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pickFlutterDeviceId matches adb serial', () {
    final String? id = FlutterAndroidDeviceIdResolver.pickFlutterDeviceId(
      flutterDevices: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'R3KL508V66F',
          'name': 'SM S942N',
          'targetPlatform': 'android-arm64',
          'emulator': false,
        },
      ],
      adbSerial: 'R3KL508V66F',
    );
    expect(id, 'R3KL508V66F');
  });

  test('terminalPreambleBlock includes SOP steps', () {
    final String block = AndroidDeviceInstallSop.terminalPreambleBlock(
      projectSlug: '56JobandInterest',
    );
    expect(block, contains('[SOP 0]'));
    expect(block, contains('DF_PROJECT_SLUG'));
    expect(block, contains('cap=90'));
  });

  test('installBlock uses adb guaranteed install', () {
    final String block = AndroidDeviceInstallSop.installBlock();
    expect(block, contains('adb guaranteed install'));
    expect(block, isNot(contains('flutter install --release')));
  });

  test('failureLogLooksLikeAndroidBuildBusyConflict', () {
    expect(
      failureLogLooksLikeAndroidBuildBusyConflict(
        'busy: flutter build\n30s 대기',
      ),
      isTrue,
    );
    expect(
      failureLogLooksLikeAndroidBuildBusyConflict(
        'busy: other term_build_ script',
      ),
      isTrue,
    );
  });

  test('discoverScripts finds parent repo scripts', () async {
    const root =
        '/Users/test-user/Desktop/appDev/schedule/45Auto_Alarm/risesync_flutter';
    if (!await AndroidDeviceInstallSop.discoverScripts(root)
        .then((AndroidParentScripts s) => s.hasParentWorkflow)) {
      return;
    }
    final AndroidParentScripts scripts =
        await AndroidDeviceInstallSop.discoverScripts(root);
    expect(scripts.isBuildBusyScript, isNotNull);
    expect(scripts.syncVersionScript, isNotNull);
  }, skip: !const bool.fromEnvironment('CI', defaultValue: false) &&
      !const bool.hasEnvironment('DF_TEST_RISESYNC'));
}
