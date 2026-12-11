import 'dart:io';

import 'package:app_delete_assistant/desktop/android_alarm_reliability_probe.dart';
import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('projectDeclaresAlarmPermissions detects RiseSync manifest', () async {
    const root =
        '/Users/test-user/Desktop/appDev/schedule/45Auto_Alarm/risesync_flutter';
    if (!Directory(root).existsSync()) return;
    expect(
      await AndroidAlarmReliabilityProbe.projectDeclaresAlarmPermissions(root),
      isTrue,
    );
  }, skip: !Directory(
    '/Users/test-user/Desktop/appDev/schedule/45Auto_Alarm/risesync_flutter',
  ).existsSync());

  test('discoverAlarmUnitTestPaths finds core alarm tests', () async {
    const root =
        '/Users/test-user/Desktop/appDev/schedule/45Auto_Alarm/risesync_flutter';
    if (!Directory(root).existsSync()) return;
    final List<String> paths =
        await AndroidAlarmReliabilityProbe.discoverAlarmUnitTestPaths(root);
    expect(paths, contains('test/core/alarm_reliability_guards_test.dart'));
    expect(paths, contains('test/core/chat_routing_test.dart'));
  }, skip: !Directory(
    '/Users/test-user/Desktop/appDev/schedule/45Auto_Alarm/risesync_flutter',
  ).existsSync());

  test('postInstallAuditBlock includes SOP 5 and POST_NOTIFICATIONS', () {
    final String block = AndroidAlarmReliabilityProbe.postInstallAuditBlock();
    expect(block, contains('[SOP 5]'));
    expect(block, contains('POST_NOTIFICATIONS'));
    expect(block, contains('alarm_reliability_guards_test.dart'));
    expect(block, contains('APP_NOTIFICATION_SETTINGS'));
  });

  test('failureLogLooksLikeAndroidAlarmPostNotificationsDenied', () {
    expect(
      failureLogLooksLikeAndroidAlarmPostNotificationsDenied(
        '▌ WARN: POST_NOTIFICATIONS **미허용** — 알람이 안 울릴 수 있어요',
      ),
      isTrue,
    );
  });
}
