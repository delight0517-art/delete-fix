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

/// A retry intent and its target identity, never a saved shell command.
///
/// Build retries create a new app-managed build from the selected project
/// source. Source-build retries are rebound to the freshest discovered
/// matching source before dispatch. [installFromPath] is intentionally
/// different: it installs
/// the same user-selected artifact again and does not claim to rebuild source.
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
          ? '최신 코드로 별도 앱 다시 빌드·설치'
          : '최신 코드로 다시 빌드·설치',
    JobRetryKind.terminalInstall => '최신 코드로 다시 빌드·설치',
    JobRetryKind.androidApkExport => '선택 프로젝트 최신 코드로 APK 다시 만들기 (카톡용)',
    JobRetryKind.androidAabExport => '선택 프로젝트 최신 코드로 Play Store AAB 다시 만들기',
    JobRetryKind.macRebuild => '선택 프로젝트 최신 코드로 Mac 앱 다시 빌드',
    JobRetryKind.installFromPath => '다시 설치',
  };

  /// Explain whether retry builds source or reinstalls a fixed artifact.
  String get retryDescriptionKo => switch (kind) {
    JobRetryKind.iosReinstall || JobRetryKind.terminalInstall =>
      '프로젝트를 다시 검색해 최신 등록 소스로 새 빌드·설치를 시작합니다. '
          '실패 당시 Terminal 명령이나 이전 산출물은 재사용하지 않습니다.',
    JobRetryKind.androidApkExport =>
      '선택한 프로젝트 경로의 최신 소스 파일로 APK를 새로 빌드합니다. '
          '실패 당시 Terminal 명령이나 이전 APK는 재사용하지 않습니다.',
    JobRetryKind.androidAabExport =>
      '선택한 프로젝트 경로의 최신 소스 파일로 AAB를 새로 빌드합니다. '
          '실패 당시 Terminal 명령이나 이전 AAB는 재사용하지 않습니다.',
    JobRetryKind.macRebuild =>
      '선택한 프로젝트 경로의 최신 소스 파일로 Mac 앱을 새로 빌드합니다. '
          '실패 당시 Terminal 명령이나 이전 앱 산출물은 재사용하지 않습니다.',
    JobRetryKind.installFromPath => '선택한 설치 파일을 다시 설치합니다. 새 소스 빌드는 수행하지 않습니다.',
  };

  String get subtitleHint => projectRoot.split('/').last;

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.name,
    'projectRoot': projectRoot,
    'bundleId': bundleId,
    'deviceId': deviceId,
    'deviceDisplayName': deviceDisplayName,
    'wirelessDeploy': wirelessDeploy,
    'siblingBundleSuffix': siblingBundleSuffix,
    'busyIosBundleId': busyIosBundleId,
    'installPath': installPath,
    'productNameGuess': productNameGuess,
    'nativeIos': nativeIos,
  };

  static JobRetrySpec? fromJson(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final Object? rawKind = value['kind'];
    final Object? rawProjectRoot = value['projectRoot'];
    if (rawKind is! String || rawProjectRoot is! String) return null;
    final String kindName = rawKind;
    final String projectRoot = rawProjectRoot;
    JobRetryKind? kind;
    for (final JobRetryKind candidate in JobRetryKind.values) {
      if (candidate.name == kindName) {
        kind = candidate;
        break;
      }
    }
    if (kind == null || projectRoot.trim().isEmpty) return null;
    String? optionalString(String key) {
      final Object? raw = value[key];
      return raw is String ? raw : null;
    }

    return JobRetrySpec(
      kind: kind,
      projectRoot: projectRoot,
      bundleId: optionalString('bundleId'),
      deviceId: optionalString('deviceId'),
      deviceDisplayName: optionalString('deviceDisplayName'),
      wirelessDeploy: value['wirelessDeploy'] == true,
      siblingBundleSuffix: optionalString('siblingBundleSuffix'),
      busyIosBundleId: optionalString('busyIosBundleId'),
      installPath: optionalString('installPath'),
      productNameGuess: optionalString('productNameGuess'),
      nativeIos: value['nativeIos'] == true,
    );
  }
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
