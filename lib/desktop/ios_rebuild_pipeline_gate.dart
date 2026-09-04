import 'dart:async';

/// One full iPhone reinstall pipeline at a time (build + devicectl install).
/// `IosBuildSerialGate` only serializes `flutter build ios`, not install.
class IosRebuildPipelineGate {
  IosRebuildPipelineGate._();

  static Future<void> _chain = Future<void>.value();

  static Future<T> run<T>(Future<T> Function() work) {
    final Completer<T> done = Completer<T>();
    _chain = _chain.then((_) async {
      try {
        final T r = await work();
        if (!done.isCompleted) done.complete(r);
      } catch (e, st) {
        if (!done.isCompleted) done.completeError(e, st);
      }
    });
    return done.future;
  }
}
