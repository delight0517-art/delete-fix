import 'dart:async';

import 'package:desktop_multi_window/desktop_multi_window.dart';

/// Runs launcher IPC refreshes only while their secondary window is visible.
class LauncherPolling {
  LauncherPolling({
    required this.interval,
    required Future<void> Function() refresh,
  }) : _refresh = refresh;

  final Duration interval;
  final Future<void> Function() _refresh;
  Timer? _timer;
  bool _refreshing = false;
  bool _disposed = false;

  bool get isRunning => _timer != null;

  void resume() {
    if (_disposed || _timer != null) return;
    unawaited(refreshNow());
    _timer = Timer.periodic(interval, (_) => unawaited(refreshNow()));
  }

  void pause() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> refreshNow() async {
    if (_disposed || _refreshing) return;
    _refreshing = true;
    try {
      await _refresh();
    } finally {
      _refreshing = false;
    }
  }

  Future<void> bindCurrentWindow() async {
    try {
      final WindowController controller =
          await WindowController.fromCurrentEngine();
      if (_disposed) return;
      await controller.setWindowMethodHandler((call) async {
        if (call.method == 'resumePolling') {
          resume();
        } else if (call.method == 'pausePolling') {
          pause();
        }
        return null;
      });
    } catch (_) {
      // The polling timer still works when a platform has no child window.
    }
  }

  static Future<void> showAndResume(WindowController controller) async {
    await controller.show();
    try {
      await controller.invokeMethod<void>('resumePolling');
    } catch (_) {
      // A newly created window starts its own poller during initialization.
    }
  }

  Future<void> disposeCurrentWindowHandler() async {
    pause();
    _disposed = true;
    try {
      final WindowController controller =
          await WindowController.fromCurrentEngine();
      await controller.setWindowMethodHandler(null);
    } catch (_) {}
  }
}
