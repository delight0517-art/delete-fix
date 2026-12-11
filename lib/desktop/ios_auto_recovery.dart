import 'dart:io';

import 'devicectl_cli.dart';
import 'ios_connection_heal.dart';
import 'models.dart';
import 'silent_log.dart';

/// Bounded **self-heal** steps when CoreDevice inventory/install flakes.
///
/// This is not magic immunity — Apple stacks still fail — but we avoid blind
/// repetition and cap expensive operations per caller.
class IosAutoRecovery {
  IosAutoRecovery._();

  /// After normal retries fail: deeper tunnel warm-up + devicectl poll + one fetch.
  ///
  /// Returns parsed apps on success, otherwise null (caller keeps prior error UX).
  static Future<List<InstalledIosApp>?> deepHealThenFetchInstalledApps({
    required String deviceId,
    required Future<List<InstalledIosApp>> Function() fetchInstalledApps,
  }) async {
    final String id = deviceId.trim();
    if (id.isEmpty) return null;
    try {
      await SilentLog.info('ios_auto_recovery_apps_deep_heal_start', 'device=$id');
      await IosConnectionHeal.heal(id);
      await Future<void>.delayed(const Duration(milliseconds: 1400));

      final ProcessResult poll = await DevicectlCli.run(
        const <String>['list', 'devices', '--json-output', '-'],
        timeout: const Duration(seconds: 22),
      );
      if (poll.exitCode != 0) {
        await SilentLog.info(
          'ios_auto_recovery_apps_poll_warn',
          'exit=${poll.exitCode}',
        );
      }

      await Future<void>.delayed(const Duration(milliseconds: 700));
      await IosConnectionHeal.heal(id);
      await Future<void>.delayed(const Duration(milliseconds: 1100));

      final List<InstalledIosApp> apps = await fetchInstalledApps();
      await SilentLog.info(
        'ios_auto_recovery_apps_deep_heal_ok',
        'device=$id count=${apps.length}',
      );
      return apps;
    } catch (e, st) {
      await SilentLog.error(
        'ios_auto_recovery_apps_deep_heal_fail',
        e,
        stackTrace: st,
      );
      return null;
    }
  }
}
