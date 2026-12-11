import 'dart:io';

import 'package:app_delete_assistant/desktop/external_terminal_runner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One-shot launcher for 45Auto_Alarm — mirrors Delete Fix 「Terminal에서 빌드」.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test(
    'launch 45Auto_Alarm external Terminal build',
    () async {
      const String projectRoot =
          '/Users/test-user/Desktop/appDev/schedule/45Auto_Alarm';
      const String dev = 'FF688590-6923-5264-8C92-DEA3F99775A5';
      const String bundle = 'com.rogan.risesync';

      final ExternalTerminalJob? job = await ExternalTerminalRunner.launch(
        projectRoot: projectRoot,
        coreDeviceUuid: dev,
        bundleIdentifier: bundle,
        deviceNameHint: "Rogan's iPhone",
        productNameHint: 'RiseSync',
        log:
            (String line) => // ignore: avoid_print
                print(line),
      );

      expect(job, isNotNull, reason: 'Terminal.app did not accept osascript');
      // ignore: avoid_print
      print('LAUNCHED script=${job!.scriptPath}');
      // ignore: avoid_print
      print('LOG=${job.logPath}');
      // ignore: avoid_print
      print('SENTINEL=${job.sentinelPath}');
    },
    skip:
        Platform.environment['DELETEFIX_RUN_EXTERNAL_TERMINAL_BUILD_TEST'] !=
        '1',
  );
}
