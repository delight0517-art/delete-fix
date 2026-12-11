import 'dart:async';

/// Only one `devicectl device install` at a time per Mac (iPhone USB serializes).
class IosDeviceInstallGate {
  IosDeviceInstallGate._();

  static Future<void> _chain = Future<void>.value();
  static String? _holderJobId;

  /// Optional: toggles UI "waiting for peer install" (not cancel / not stuck).
  static Future<T> run<T>({
    required String jobId,
    void Function(bool waiting)? installQueueWaitSignal,
    required String projectLabel,
    required void Function(String line) log,
    required Future<T> Function() work,
  }) async {
    final Completer<T> done = Completer<T>();
    _chain = _chain.then((_) async {
      bool waitUi = false;
      try {
        while (_holderJobId != null && _holderJobId != jobId) {
          if (!waitUi && installQueueWaitSignal != null) {
            installQueueWaitSignal(true);
            waitUi = true;
          }
          log(
            '▌ iPhone 설치 대기: 다른 재설치(`$_holderJobId`)가 폰에 복사 중입니다. '
            '**순서대로** 설치하면 멈춤이 줄어듭니다.',
          );
          await Future<void>.delayed(const Duration(seconds: 8));
        }
        if (waitUi && installQueueWaitSignal != null) {
          installQueueWaitSignal(false);
          waitUi = false;
        }
        _holderJobId = jobId;
        try {
          final T r = await work();
          if (!done.isCompleted) done.complete(r);
        } catch (e, st) {
          if (!done.isCompleted) done.completeError(e, st);
        } finally {
          if (_holderJobId == jobId) _holderJobId = null;
        }
      } finally {
        if (waitUi && installQueueWaitSignal != null) {
          installQueueWaitSignal(false);
        }
      }
    });
    return done.future;
  }
}
