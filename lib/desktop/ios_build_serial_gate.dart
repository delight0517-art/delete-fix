import 'dart:async';

/// Xcode rejects overlapping workspace builds (`concurrent builds` in the log).
/// All `flutter build ios --release` invocations from Delete Fix share this gate.
class IosBuildSerialGate {
  IosBuildSerialGate._();

  static Future<void> _chain = Future<void>.value();

  /// Runs [work] after every previously enqueued iOS build step completes.
  static Future<T> run<T>(Future<T> Function() work) {
    final Completer<T> done = Completer<T>();
    _chain = _chain.then((_) async {
      try {
        final T r = await work();
        if (!done.isCompleted) {
          done.complete(r);
        }
      } catch (e, st) {
        if (!done.isCompleted) {
          done.completeError(e, st);
        }
      }
    });
    return done.future;
  }
}
