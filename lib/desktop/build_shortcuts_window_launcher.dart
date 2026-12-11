import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';

import 'launcher_ipc.dart';
import 'launcher_polling.dart';

/// Opens the **build shortcuts** springboard in a separate macOS window.
abstract final class BuildShortcutsWindowLauncher {
  BuildShortcutsWindowLauncher._();

  static bool isBuildShortcutsWindowArgs(String? args) {
    if (args == null || args.isEmpty) return false;
    return args == '${LauncherIpc.windowArgPrefix}build_shortcuts';
  }

  static Future<bool> focusExisting() async {
    final List<WindowController> all = await WindowController.getAll();
    final String want = '${LauncherIpc.windowArgPrefix}build_shortcuts';
    for (final WindowController c in all) {
      if (c.arguments == want) {
        await LauncherPolling.showAndResume(c);
        return true;
      }
    }
    return false;
  }

  static Future<void> open() async {
    if (!Platform.isMacOS) {
      throw StateError('BuildShortcutsWindowLauncher.open is macOS-only');
    }
    if (await focusExisting()) return;
    final WindowController ctrl = await WindowController.create(
      const WindowConfiguration(
        arguments: '${LauncherIpc.windowArgPrefix}build_shortcuts',
        hiddenAtLaunch: false,
      ),
    );
    await ctrl.show();
  }
}
