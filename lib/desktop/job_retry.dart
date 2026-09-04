import 'package:flutter/foundation.dart';

/// What to run when the user taps **다시 시도** on a failed job.
enum JobRetryKind {
  iosReinstall,
  terminalInstall,
  androidApkExport,
  androidAabExport,
  macRebuild,
  installFromPath,
}

/// Parameters captured when a job starts — replayed on retry without re-picking
/// from the iPhone/Mac/Android lists.
class JobRetrySpec {
  const JobRetrySpec({
    required this.kind,
    required this.projectRoot,
    this.bundleId,
    this.deviceId,
    this.deviceDisplayName,
    this.wirelessDeploy = false,
    this.siblingBundleSuffix,
    this.busyIosBundleId,
    this.installPath,
    this.productNameGuess,
    this.nativeIos = false,
  });

  final JobRetryKind kind;
  final String projectRoot;
  final String? bundleId;
  final String? deviceId;
  final String? deviceDisplayName;
  final bool wirelessDeploy;
  final String? siblingBundleSuffix;
  final String? busyIosBundleId;
  final String? installPath;
  final String? productNameGuess;
  final bool nativeIos;

  String get buttonLabel => switch (kind) {
        JobRetryKind.iosReinstall =>
          siblingBundleSuffix != null && siblingBundleSuffix!.isNotEmpty
              ? '별도 앱 다시 재설치'
              : '다시 재설치',
        JobRetryKind.terminalInstall => 'Terminal에서 다시 빌드·설치',
        JobRetryKind.androidApkExport => 'APK 다시 만들기 (카톡용)',
        JobRetryKind.androidAabExport => 'Play Store AAB 다시 만들기',
        JobRetryKind.macRebuild => 'Mac 다시 빌드',
        JobRetryKind.installFromPath => '다시 설치',
      };

  String get subtitleHint => projectRoot.split('/').last;
}

typedef JobRetryHandler = Future<void> Function(JobRetrySpec spec);

/// Home screen registers [handler] so failed jobs can retry in one tap.
class JobRetryHub {
  JobRetryHub._();

  static JobRetryHandler? handler;

  static bool get hasHandler => handler != null;

  static Future<void> run(JobRetrySpec spec) async {
    final JobRetryHandler? h = handler;
    if (h == null) {
      debugPrint('JobRetryHub: no handler registered');
      return;
    }
    await h(spec);
  }
}
