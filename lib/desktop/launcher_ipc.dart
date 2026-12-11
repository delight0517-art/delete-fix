import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/services.dart';

import 'mac_apps.dart';
import 'models.dart';
import 'build_shortcuts_runner.dart';
import 'launcher_polling.dart';

/// Cross-window IPC: child launcher engines invoke methods handled only on the
/// main Delete Fix window ([ChannelMode.unidirectional]).
class LauncherIpc {
  LauncherIpc._();

  static const WindowMethodChannel channel = WindowMethodChannel(
    'deletefix/launcher_ipc',
    mode: ChannelMode.unidirectional,
  );

  static const String windowArgPrefix = 'deletefix_launcher:';

  /// Must be called from the main window engine only.
  static Future<void> registerMain(LauncherIpcMainBindings b) async {
    await channel.setMethodCallHandler((MethodCall call) async {
      switch (call.method) {
        case 'getIosSnapshot':
          return b.buildIosSnapshot();
        case 'getIosInstallCandidates':
          return b.getIosInstallCandidates();
        case 'installIosCandidates':
          final Map<dynamic, dynamic> args =
              call.arguments as Map<dynamic, dynamic>;
          final List<dynamic> roots = args['roots'] as List<dynamic>;
          final String deviceId = args['deviceId'] as String? ?? '';
          return b.installIosCandidates(roots.cast<String>(), deviceId);
        case 'excludeIosProjects':
          final List<dynamic> roots =
              (call.arguments as Map<dynamic, dynamic>)['roots'] as List<dynamic>;
          await b.excludeIosProjects(roots.cast<String>());
          return null;
        case 'openDeployBacklog':
          await b.openDeployBacklog();
          return null;
        case 'openIosApps':
          await b.openIosApps();
          return null;
        case 'openMacApps':
          await b.openMacApps();
          return null;
        case 'iosReinstall':
          final String bid = (call.arguments as Map<dynamic, dynamic>)['bundleId'] as String;
          await b.reinstallIosByBundleId(bid);
          return null;
        case 'iosReinstallSibling':
          final String bid2 =
              (call.arguments as Map<dynamic, dynamic>)['bundleId'] as String;
          await b.reinstallIosSiblingByBundleId(bid2);
          return null;
        case 'iosLaunch':
          final String bid = (call.arguments as Map<dynamic, dynamic>)['bundleId'] as String;
          await b.launchIosByBundleId(bid);
          return null;
        case 'iosLaunchWithLog':
          final String bid = (call.arguments as Map<dynamic, dynamic>)['bundleId'] as String;
          await b.launchIosWithLogByBundleId(bid);
          return null;
        case 'iosUninstall':
          final String bid = (call.arguments as Map<dynamic, dynamic>)['bundleId'] as String;
          await b.uninstallIosByBundleId(bid);
          return null;
        case 'iosInspector':
          final String bid = (call.arguments as Map<dynamic, dynamic>)['bundleId'] as String;
          await b.openInspectorIosByBundleId(bid);
          return null;
        case 'getMacSnapshot':
          return b.buildMacSnapshot();
        case 'getProjectDiscoverySnapshot':
          final Object? raw =
              (call.arguments as Map<dynamic, dynamic>?)?['query'];
          return b.getProjectDiscoverySnapshot(raw?.toString() ?? '');
        case 'macLaunch':
          final String path = (call.arguments as Map<dynamic, dynamic>)['bundlePath'] as String;
          await b.launchMacAtPath(path);
          return null;
        case 'macReveal':
          final String path = (call.arguments as Map<dynamic, dynamic>)['bundlePath'] as String;
          await b.revealMacPath(path);
          return null;
        case 'getBuildShortcutsSnapshot':
          return b.buildShortcutsSnapshot();
        case 'runBuildShortcut':
          final Map<dynamic, dynamic> args =
              call.arguments as Map<dynamic, dynamic>;
          final String id = args['id'] as String;
          return await b.runBuildShortcutById(id);
        case 'addBuildShortcutFromPath':
          final Map<dynamic, dynamic> addArgs =
              call.arguments as Map<dynamic, dynamic>;
          return await b.addBuildShortcutFromPath(
            droppedPath: addArgs['droppedPath'] as String,
            platform: addArgs['platform'] as String,
          );
        case 'removeBuildShortcut':
          final Map<dynamic, dynamic> rmArgs =
              call.arguments as Map<dynamic, dynamic>;
          await b.removeBuildShortcutById(rmArgs['id'] as String);
          return null;
        case 'retryFailedJob':
          final Map<dynamic, dynamic> retryArgs =
              call.arguments as Map<dynamic, dynamic>;
          return await b.retryFailedJob(retryArgs['jobId'] as String);
        default:
          throw PlatformException(
            code: 'unknown_method',
            message: call.method,
          );
      }
    });
  }

  static Future<void> unregisterMain() async {
    await channel.setMethodCallHandler(null);
  }
}

/// Callback bundle owned by [DesktopHomeScreen] — keeps reinstall/launch logic
/// identical to the main UI.
class LauncherIpcMainBindings {
  LauncherIpcMainBindings({
    required this.buildIosSnapshot,
    required this.getIosInstallCandidates,
    required this.installIosCandidates,
    required this.excludeIosProjects,
    required this.openDeployBacklog,
    required this.openIosApps,
    required this.openMacApps,
    required this.reinstallIosByBundleId,
    required this.reinstallIosSiblingByBundleId,
    required this.launchIosByBundleId,
    required this.launchIosWithLogByBundleId,
    required this.uninstallIosByBundleId,
    required this.openInspectorIosByBundleId,
    required this.buildMacSnapshot,
    required this.getProjectDiscoverySnapshot,
    required this.launchMacAtPath,
    required this.revealMacPath,
    required this.buildShortcutsSnapshot,
    required this.runBuildShortcutById,
    required this.addBuildShortcutFromPath,
    required this.removeBuildShortcutById,
    required this.retryFailedJob,
  });

  final Future<Map<String, dynamic>> Function() buildIosSnapshot;
  final Future<Map<String, dynamic>> Function() getIosInstallCandidates;
  final Future<Map<String, dynamic>> Function(
    List<String> roots,
    String expectedDeviceId,
  )
      installIosCandidates;
  final Future<void> Function(List<String> roots) excludeIosProjects;
  final Future<void> Function() openDeployBacklog;
  final Future<void> Function() openIosApps;
  final Future<void> Function() openMacApps;

  final Future<void> Function(String bundleId) reinstallIosByBundleId;
  final Future<void> Function(String bundleId) reinstallIosSiblingByBundleId;
  final Future<void> Function(String bundleId) launchIosByBundleId;
  final Future<void> Function(String bundleId) launchIosWithLogByBundleId;
  final Future<void> Function(String bundleId) uninstallIosByBundleId;
  final Future<void> Function(String bundleId) openInspectorIosByBundleId;

  final Future<Map<String, dynamic>> Function() buildMacSnapshot;
  final Future<Map<String, Object?>> Function(String query)
      getProjectDiscoverySnapshot;

  final Future<void> Function(String bundlePath) launchMacAtPath;
  final Future<void> Function(String bundlePath) revealMacPath;

  final Future<Map<String, dynamic>> Function() buildShortcutsSnapshot;
  final Future<Map<String, dynamic>> Function(String id) runBuildShortcutById;
  final Future<Map<String, dynamic>> Function({
    required String droppedPath,
    required String platform,
  }) addBuildShortcutFromPath;
  final Future<void> Function(String id) removeBuildShortcutById;
  final Future<bool> Function(String jobId) retryFailedJob;
}

/// Client used only in secondary launcher windows (other Flutter engines).
class LauncherIpcClient {
  LauncherIpcClient._();

  static final LauncherIpcClient instance = LauncherIpcClient._();

  Future<Map<String, dynamic>> getIosSnapshot() async {
    final Object? raw = await LauncherIpc.channel.invokeMethod<Object?>('getIosSnapshot');
    return Map<String, dynamic>.from(raw! as Map<dynamic, dynamic>);
  }

  Future<Map<String, dynamic>> getIosInstallCandidates() async {
    final Object? raw = await LauncherIpc.channel
        .invokeMethod<Object?>('getIosInstallCandidates');
    return Map<String, dynamic>.from(raw! as Map<dynamic, dynamic>);
  }

  Future<Map<String, dynamic>> installIosCandidates(
    List<String> roots, {
    required String expectedDeviceId,
  }) async {
    final Object? raw = await LauncherIpc.channel.invokeMethod<Object?>(
      'installIosCandidates',
      <String, Object?>{'roots': roots, 'deviceId': expectedDeviceId},
    );
    return Map<String, dynamic>.from(raw! as Map<dynamic, dynamic>);
  }

  Future<void> excludeIosProjects(List<String> roots) async {
    await LauncherIpc.channel.invokeMethod<void>(
      'excludeIosProjects',
      <String, Object?>{'roots': roots},
    );
  }

  Future<void> openDeployBacklog() async {
    await LauncherIpc.channel.invokeMethod<void>('openDeployBacklog');
  }

  Future<void> openIosApps() async {
    await LauncherIpc.channel.invokeMethod<void>('openIosApps');
  }

  Future<void> openMacApps() async {
    await LauncherIpc.channel.invokeMethod<void>('openMacApps');
  }

  Future<void> iosReinstall(String bundleId) async {
    await LauncherIpc.channel.invokeMethod<void>('iosReinstall', <String, Object?>{
      'bundleId': bundleId,
    });
  }

  Future<void> iosReinstallSibling(String bundleId) async {
    await LauncherIpc.channel
        .invokeMethod<void>('iosReinstallSibling', <String, Object?>{
      'bundleId': bundleId,
    });
  }

  Future<void> iosLaunch(String bundleId) async {
    await LauncherIpc.channel.invokeMethod<void>('iosLaunch', <String, Object?>{
      'bundleId': bundleId,
    });
  }

  Future<void> iosLaunchWithLog(String bundleId) async {
    await LauncherIpc.channel.invokeMethod<void>('iosLaunchWithLog', <String, Object?>{
      'bundleId': bundleId,
    });
  }

  Future<void> iosUninstall(String bundleId) async {
    await LauncherIpc.channel.invokeMethod<void>('iosUninstall', <String, Object?>{
      'bundleId': bundleId,
    });
  }

  Future<void> iosInspector(String bundleId) async {
    await LauncherIpc.channel.invokeMethod<void>('iosInspector', <String, Object?>{
      'bundleId': bundleId,
    });
  }

  Future<Map<String, dynamic>> getMacSnapshot() async {
    final Object? raw = await LauncherIpc.channel.invokeMethod<Object?>('getMacSnapshot');
    return Map<String, dynamic>.from(raw! as Map<dynamic, dynamic>);
  }

  Future<Map<String, dynamic>> getProjectDiscoverySnapshot(String query) async {
    final Object? raw = await LauncherIpc.channel.invokeMethod<Object?>(
      'getProjectDiscoverySnapshot',
      <String, Object?>{'query': query},
    );
    return Map<String, dynamic>.from(raw! as Map<dynamic, dynamic>);
  }

  Future<void> macLaunch(String bundlePath) async {
    await LauncherIpc.channel.invokeMethod<void>('macLaunch', <String, Object?>{
      'bundlePath': bundlePath,
    });
  }

  Future<void> macReveal(String bundlePath) async {
    await LauncherIpc.channel.invokeMethod<void>('macReveal', <String, Object?>{
      'bundlePath': bundlePath,
    });
  }

  Future<Map<String, dynamic>> getBuildShortcutsSnapshot() async {
    final Object? raw = await LauncherIpc.channel
        .invokeMethod<Object?>('getBuildShortcutsSnapshot');
    return Map<String, dynamic>.from(raw! as Map<dynamic, dynamic>);
  }

  Future<BuildShortcutRunResult> runBuildShortcut(String id) async {
    final Object? raw = await LauncherIpc.channel.invokeMethod<Object?>(
      'runBuildShortcut',
      <String, Object?>{'id': id},
    );
    final Map<String, dynamic> m =
        Map<String, dynamic>.from(raw! as Map<dynamic, dynamic>);
    return BuildShortcutRunResult(
      ok: (m['ok'] as bool?) ?? false,
      message: (m['message'] as String?) ?? '',
    );
  }

  Future<void> addBuildShortcutFromPath({
    required String droppedPath,
    required String platform,
  }) async {
    await LauncherIpc.channel.invokeMethod<void>(
      'addBuildShortcutFromPath',
      <String, Object?>{
        'droppedPath': droppedPath,
        'platform': platform,
      },
    );
  }

  Future<void> removeBuildShortcut(String id) async {
    await LauncherIpc.channel.invokeMethod<void>(
      'removeBuildShortcut',
      <String, Object?>{'id': id},
    );
  }

  Future<bool> retryFailedJob(String jobId) async {
    final Object? raw = await LauncherIpc.channel.invokeMethod<Object?>(
      'retryFailedJob',
      <String, Object?>{'jobId': jobId},
    );
    return raw == true;
  }
}

/// Opens or focuses a native launcher window (macOS multi-window).
class LauncherNativeWindow {
  LauncherNativeWindow._();

  static Future<bool> showExisting(String kind) async {
    final List<WindowController> all = await WindowController.getAll();
    final String want = '${LauncherIpc.windowArgPrefix}$kind';
    for (final WindowController c in all) {
      if (c.arguments == want) {
        await LauncherPolling.showAndResume(c);
        return true;
      }
    }
    return false;
  }

  static Future<void> open(String kind) async {
    final WindowController ctrl = await WindowController.create(
      WindowConfiguration(
        arguments: '${LauncherIpc.windowArgPrefix}$kind',
        hiddenAtLaunch: false,
      ),
    );
    await ctrl.show();
  }
}

/// Parses iOS snapshot maps from the main process into models + project hints.
InstalledIosApp iosAppFromSnapshotMap(Map<String, dynamic> json) {
  return InstalledIosApp(
    name: (json['name'] as String?) ?? '(이름 없음)',
    bundleIdentifier: (json['bundleIdentifier'] as String?) ?? '',
    version: (json['version'] as String?) ?? '?',
    builtByDeveloper: (json['builtByDeveloper'] as bool?) ?? false,
    removable: (json['removable'] as bool?) ?? true,
  );
}

FlutterProject? projectFromSnapshotMap(
  Map<String, dynamic> json,
  String bundleId,
) {
  final String? root = json['projectRoot'] as String?;
  if (root == null || root.isEmpty) return null;
  return FlutterProject(
    packageName: (json['projectPackageName'] as String?) ?? root.split('/').last,
    rootPath: root,
    iosBundleIds: <String>[bundleId],
    macosBundleIds: const <String>[],
    recentMacAppPath: json['recentMacAppPath'] as String?,
    lastModified: DateTime.now(),
  );
}

List<MacApp> macAppsFromSnapshot(Map<String, dynamic> snap) {
  final List<dynamic> raw = (snap['apps'] as List<dynamic>?) ?? const <dynamic>[];
  return raw
      .map((dynamic e) => MacApp.fromJson(Map<String, dynamic>.from(e as Map<dynamic, dynamic>)))
      .toList();
}

bool macSnapshotScanning(Map<String, dynamic> snap) =>
    (snap['scanning'] as bool?) ?? false;
