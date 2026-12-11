import 'dart:convert';
import 'dart:io';

/// Build mode of an on-disk iOS `.app` bundle, inferred without Xcode.
enum FlutterAppBuildMode { debug, profileOrRelease, unknown }

/// Detects whether a Flutter iOS `.app` bundle was built in **debug** mode
/// — the one mode that refuses to launch standalone (no Xcode/Flutter
/// debugger attached) and crashes right after splash with
/// `Cannot create a FlutterEngine instance in debug mode without Flutter
/// tooling or Xcode`. See [[failureLogLooksLikeStandaloneDebugFlutterEngineLaunchFail]]
/// in `failure_patterns.dart` for the reactive (post-crash) side of this.
///
/// Signal: debug builds ship the Dart **kernel** for JIT loading —
/// `Frameworks/App.framework/flutter_assets/kernel_blob.bin`. Profile and
/// release builds compile Dart AOT directly into the `App` binary and never
/// carry this file. This is the same JIT-vs-AOT signal flutter_tools itself
/// relies on internally.
abstract final class IosFlutterDebugBundleProbe {
  IosFlutterDebugBundleProbe._();

  static Future<FlutterAppBuildMode> detectBuildMode(
    String appBundlePath,
  ) async {
    try {
      final Directory assets = Directory(
        '$appBundlePath/Frameworks/App.framework/flutter_assets',
      );
      if (!await assets.exists()) return FlutterAppBuildMode.unknown;
      final bool hasKernelBlob =
          await File('${assets.path}/kernel_blob.bin').exists();
      return hasKernelBlob
          ? FlutterAppBuildMode.debug
          : FlutterAppBuildMode.profileOrRelease;
    } catch (_) {
      return FlutterAppBuildMode.unknown;
    }
  }

  /// `CFBundleIdentifier` / `CFBundleVersion` from `Info.plist` (binary or
  /// XML) via `plutil` — best-effort, returns nulls on any failure.
  static Future<({String? bundleId, String? version})> readIdentity(
    String appBundlePath,
  ) async {
    try {
      final ProcessResult r = await Process.run('plutil', <String>[
        '-convert',
        'json',
        '-o',
        '-',
        '$appBundlePath/Info.plist',
      ]);
      if (r.exitCode != 0) return (bundleId: null, version: null);
      final Object? decoded = jsonDecode(r.stdout as String);
      if (decoded is! Map) return (bundleId: null, version: null);
      return (
        bundleId: decoded['CFBundleIdentifier'] as String?,
        version: decoded['CFBundleVersion'] as String?,
      );
    } catch (_) {
      return (bundleId: null, version: null);
    }
  }
}
