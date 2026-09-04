import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';

import 'deploy_track_store.dart';
import 'launcher_ipc.dart';

/// Payload for the deploy-backlog secondary window (macOS).
class DeployBacklogWindowSpec {
  DeployBacklogWindowSpec({
    this.iphoneDeviceId,
    this.iphoneDeviceName,
    this.initialPlatform,
  });

  final String? iphoneDeviceId;
  final String? iphoneDeviceName;

  /// [DeployPlatform.name] when set.
  final String? initialPlatform;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'iphoneDeviceId': iphoneDeviceId,
        'iphoneDeviceName': iphoneDeviceName,
        'initialPlatform': initialPlatform,
      };

  static DeployBacklogWindowSpec fromJson(Map<String, dynamic> j) {
    return DeployBacklogWindowSpec(
      iphoneDeviceId: j['iphoneDeviceId'] as String?,
      iphoneDeviceName: j['iphoneDeviceName'] as String?,
      initialPlatform: j['initialPlatform'] as String?,
    );
  }
}

/// Opens the **Update all apps** list in a resizable native window (macOS).
abstract final class DeployBacklogWindowLauncher {
  DeployBacklogWindowLauncher._();

  static String _argumentsForPayloadFile(String absolutePath) =>
      '${LauncherIpc.windowArgPrefix}deploy_backlog|$absolutePath';

  static bool isDeployBacklogWindowArgs(String? args) {
    if (args == null || args.isEmpty) return false;
    return args.startsWith('${LauncherIpc.windowArgPrefix}deploy_backlog|');
  }

  static Future<bool> focusExisting() async {
    final List<WindowController> all = await WindowController.getAll();
    final String prefix = '${LauncherIpc.windowArgPrefix}deploy_backlog|';
    for (final WindowController c in all) {
      if (c.arguments.startsWith(prefix)) {
        await c.show();
        return true;
      }
    }
    return false;
  }

  static Future<void> open({
    String? iphoneDeviceId,
    String? iphoneDeviceName,
    DeployPlatform? initialPlatform,
  }) async {
    if (!Platform.isMacOS) {
      throw StateError('DeployBacklogWindowLauncher.open is macOS-only');
    }
    if (await focusExisting()) return;

    await DeployTrackStore.instance.load();
    final String name =
        'delete_fix_deploy_backlog_${DateTime.now().millisecondsSinceEpoch}.json';
    final File f = File('${Directory.systemTemp.path}/$name');
    await f.writeAsString(
      jsonEncode(
        DeployBacklogWindowSpec(
          iphoneDeviceId: iphoneDeviceId,
          iphoneDeviceName: iphoneDeviceName,
          initialPlatform: initialPlatform?.name,
        ).toJson(),
      ),
      flush: true,
    );
    final WindowController ctrl = await WindowController.create(
      WindowConfiguration(
        arguments: _argumentsForPayloadFile(f.path),
        hiddenAtLaunch: false,
      ),
    );
    await ctrl.show();
  }
}
