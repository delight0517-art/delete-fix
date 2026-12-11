import 'dart:convert';
import 'dart:io';

import 'ios_install_route_memory.dart';
import 'self_heal_remedy_ledger.dart';
import 'silent_log.dart';

/// Per-project **build fast path** — remembers what worked on the last
/// successful iOS Terminal run so the next retry skips redundant steps.
///
/// Complements [BuildSolutionMemory] (failure→fix strategy) and
/// [SelfHealRemedyLedger] (remedy postconditions). This tracks **pipeline
/// fingerprints** (pubspec.lock, Podfile.lock, bundle alignment, tunnel).
abstract final class ProjectBuildFastPath {
  ProjectBuildFastPath._();

  static const String capability = 'project_build_fast_path';
  static const String storeDirName = 'build_fast_path';

  /// Tunnel heavy warmup skipped when last success on same device was within this.
  static const Duration tunnelWarmTtl = Duration(minutes: 25);

  static String get _storeRoot {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/Delete Fix/$storeDirName';
  }

  static String _profilePath({
    required String projectRoot,
    required String bundleId,
    required String platform,
  }) {
    final String key = SelfHealRemedyLedger.projectKey(projectRoot);
    final String safeBundle =
        bundleId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return '$_storeRoot/${key}_${platform}_$safeBundle.json';
  }

  static Future<String?> _fileSha256(String path) async {
    final File f = File(path);
    if (!await f.exists()) return null;
    try {
      final ProcessResult r = await Process.run(
        'shasum',
        <String>['-a', '256', path],
      );
      if (r.exitCode != 0) return null;
      final String line = r.stdout.toString().trim();
      if (line.isEmpty) return null;
      return line.split(RegExp(r'\s+')).first;
    } catch (_) {
      return null;
    }
  }

  static Future<BuildFastPathProfile?> loadProfile({
    required String projectRoot,
    required String bundleId,
    required String platform,
  }) async {
    final File f = File(_profilePath(
      projectRoot: projectRoot,
      bundleId: bundleId,
      platform: platform,
    ));
    if (!await f.exists()) return null;
    try {
      final Object? decoded = jsonDecode(await f.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      return BuildFastPathProfile.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  /// Snapshots lockfiles + bundle state after a successful Terminal iOS run.
  static Future<void> recordIosTerminalSuccess({
    required String projectRoot,
    required String bundleId,
    required String deviceId,
    String? builtVersion,
    String? installMethod,
    int? installSec,
    bool devicectlStallEvent = false,
    bool? lastInstallWasFresh,
    BuildFastPathProfile? prev,
    bool countAsSuccess = true,
  }) async {
    final String root = projectRoot.trim();
    if (root.isEmpty || bundleId.trim().isEmpty) return;

    prev ??= await loadProfile(
      projectRoot: root,
      bundleId: bundleId,
      platform: 'ios',
    );

    if (!countAsSuccess) {
      if (prev == null) return;
      var devicectlStalls = prev.devicectlStallCount;
      if (devicectlStallEvent) devicectlStalls++;
      final BuildFastPathProfile profile = BuildFastPathProfile(
        projectRoot: root,
        bundleId: bundleId.trim(),
        platform: 'ios',
        deviceId: deviceId.trim(),
        lastSuccessAt: prev.lastSuccessAt,
        lastTunnelWarmAt: prev.lastTunnelWarmAt,
        pubspecLockSha256: prev.pubspecLockSha256,
        podfileLockSha256: prev.podfileLockSha256,
        projectYmlSha256: prev.projectYmlSha256,
        pbxprojBundleAligned: prev.pbxprojBundleAligned,
        builtVersion: prev.builtVersion,
        installMethod: prev.installMethod,
        lastInstallSec: prev.lastInstallSec,
        lastDevicectlInstallSec: prev.lastDevicectlInstallSec,
        lastIosDeployInstallSec: prev.lastIosDeployInstallSec,
        devicectlStallCount: devicectlStalls,
        lastInstallWasFresh: prev.lastInstallWasFresh,
        successCount: prev.successCount,
        cumulativeSkipSavingsSec: prev.cumulativeSkipSavingsSec,
      );
      await _persist(profile);
      return;
    }

    final String? pubSha =
        await _fileSha256('$root/pubspec.lock');
    final String? podSha =
        await _fileSha256('$root/ios/Podfile.lock');
    final String? ymlSha =
        await _fileSha256('$root/project.yml');

    final String method = installMethod ?? prev?.installMethod ?? 'devicectl';
    var devicectlStalls = prev?.devicectlStallCount ?? 0;
    if (devicectlStallEvent) devicectlStalls++;

    final BuildFastPathProfile profile = BuildFastPathProfile(
      projectRoot: root,
      bundleId: bundleId.trim(),
      platform: 'ios',
      deviceId: deviceId.trim(),
      lastSuccessAt: DateTime.now(),
      lastTunnelWarmAt: DateTime.now(),
      pubspecLockSha256: pubSha,
      podfileLockSha256: podSha,
      projectYmlSha256: ymlSha,
      pbxprojBundleAligned: bundleId.trim(),
      builtVersion: builtVersion,
      installMethod: method,
      lastInstallSec: installSec ?? prev?.lastInstallSec,
      lastDevicectlInstallSec: method == 'devicectl'
          ? (installSec ?? prev?.lastDevicectlInstallSec)
          : prev?.lastDevicectlInstallSec,
      lastIosDeployInstallSec: method == 'ios_deploy'
          ? (installSec ?? prev?.lastIosDeployInstallSec)
          : prev?.lastIosDeployInstallSec,
      devicectlStallCount: devicectlStalls,
      lastInstallWasFresh: lastInstallWasFresh ?? prev?.lastInstallWasFresh,
      successCount: 1,
    );

    if (prev != null) {
      profile.successCount = prev.successCount + 1;
      if (prev.pubspecLockSha256 == pubSha &&
          prev.podfileLockSha256 == podSha &&
          prev.pbxprojBundleAligned == bundleId.trim()) {
        profile.cumulativeSkipSavingsSec =
            prev.cumulativeSkipSavingsSec + _estimatedSkipSeconds(prev);
      } else {
        profile.cumulativeSkipSavingsSec = prev.cumulativeSkipSavingsSec;
      }
    }

    await _persist(profile);
    await SilentLog.info(
      'build_fast_path',
      'record ios bundle=$bundleId method=$method installSec=$installSec',
    );
  }

  static int _estimatedSkipSeconds(BuildFastPathProfile p) => 45;

  static Future<void> _persist(BuildFastPathProfile profile) async {
    final Directory dir = Directory(_storeRoot);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final File f = File(_profilePath(
      projectRoot: profile.projectRoot,
      bundleId: profile.bundleId,
      platform: profile.platform,
    ));
    await f.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(profile.toJson())}\n',
    );
  }

  static Future<String?> fileSha256(String path) => _fileSha256(path);

  /// Per-device tunnel warm marker (mid-session, before full Terminal success).
  static String tunnelWarmMarkerPath({
    required String projectRoot,
    required String deviceId,
  }) {
    final String key = SelfHealRemedyLedger.projectKey(projectRoot);
    final String safeDev =
        deviceId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return '$_storeRoot/${key}_tunnel_$safeDev.marker';
  }

  static Future<void> touchTunnelWarmMarker({
    required String projectRoot,
    required String deviceId,
  }) async {
    final String path = tunnelWarmMarkerPath(
      projectRoot: projectRoot,
      deviceId: deviceId,
    );
    await Directory(_storeRoot).create(recursive: true);
    await File(path).writeAsString(
      '${DateTime.now().toUtc().millisecondsSinceEpoch}\n',
    );
  }

  static Future<DateTime?> readTunnelWarmMarker({
    required String projectRoot,
    required String deviceId,
  }) async {
    final File f = File(tunnelWarmMarkerPath(
      projectRoot: projectRoot,
      deviceId: deviceId,
    ));
    if (!await f.exists()) return null;
    try {
      final String raw = (await f.readAsString()).trim();
      final int? ms = int.tryParse(raw);
      if (ms != null) {
        return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toLocal();
      }
      return DateTime.tryParse(raw);
    } catch (_) {
      return null;
    }
  }

  /// Fingerprints + skip hints baked into generated Terminal bash.
  /// Prefer [IosPipelineSkipOptimizer.bashEmbedBlock] for new scripts.
  static Future<String> bashEmbedBlock({
    required String projectRoot,
    required String bundleId,
    required String deviceId,
  }) async {
    final BuildFastPathProfile? profile = await loadProfile(
      projectRoot: projectRoot,
      bundleId: bundleId,
      platform: 'ios',
    );

    final String? livePub =
        await _fileSha256('$projectRoot/pubspec.lock');
    final String? livePod =
        await _fileSha256('$projectRoot/ios/Podfile.lock');

    final bool skipPub = profile != null &&
        livePub != null &&
        profile.pubspecLockSha256 == livePub;
    final bool skipPod = profile != null &&
        livePod != null &&
        profile.podfileLockSha256 == livePod;
    final bool skipAlign = profile != null &&
        profile.pbxprojBundleAligned == bundleId.trim() &&
        profile.successCount >= 1;
    final bool skipTunnelHeavy = profile != null &&
        profile.deviceId == deviceId.trim() &&
        profile.lastTunnelWarmAt != null &&
        DateTime.now().difference(profile.lastTunnelWarmAt!) < tunnelWarmTtl;

    final int tunnelEpoch =
        (profile?.lastTunnelWarmAt?.millisecondsSinceEpoch ?? 0) ~/ 1000;

    final int stallSec = IosInstallRouteMemory.stallSwitchSeconds(profile: profile);
    final bool preferIos =
        IosInstallRouteMemory.preferIosDeployFirst(profile);

    return '''
# === Delete Fix · project build fast path ($capability) ===
DF_FP_BUNDLE=${_shellQuote(bundleId)}
DF_FP_DEVICE=${_shellQuote(deviceId)}
DF_FP_SKIP_PUB_GET=${skipPub ? '1' : '0'}
DF_FP_SKIP_POD_INSTALL=${skipPod ? '1' : '0'}
DF_FP_SKIP_PBX_ALIGN=${skipAlign ? '1' : '0'}
DF_FP_SKIP_TUNNEL_HEAVY=${skipTunnelHeavy ? '1' : '0'}
DF_FP_TUNNEL_EPOCH=$tunnelEpoch
DF_FP_SUCCESS_COUNT=${profile?.successCount ?? 0}
${IosInstallRouteMemory.bashVarsFromProfile(
      profile,
      stallSwitchSec: stallSec,
      preferIosDeploy: preferIos,
    )}
_df_fp_log_skip() {
  echo "▌ Delete Fix fast-path · \$1 (~\$2초 절약 · 이 프로젝트 성공 기억 #\$DF_FP_SUCCESS_COUNT)"
}
_df_fp_pod_synced() {
  [ -f ios/Podfile.lock ] && [ -f ios/Pods/Manifest.lock ] || return 1
  /usr/bin/cmp -s ios/Podfile.lock ios/Pods/Manifest.lock
}
_df_fp_record_tunnel_warm() {
  : > /dev/null
}
# === end fast path embed ===
''';
  }

  /// Runtime gates spliced before expensive steps in Terminal scripts.
  static String bashRuntimeGatesBlock() => r'''
# --- fast path: pub get ---
if [ "${DF_FP_SKIP_PUB_GET:-0}" = "1" ] && [ -f pubspec.lock ]; then
  _df_fp_log_skip "pub get 생략 (pubspec.lock 동일)" "8"
else
  DF_FP_DID_PUB_GET=1
fi
# --- fast path: pod install ---
if [ "${DF_FP_SKIP_POD_INSTALL:-0}" = "1" ] && _df_fp_pod_synced; then
  _df_fp_log_skip "pod install 생략 (Podfile.lock 동기화됨)" "25"
elif [ -f ios/Podfile ]; then
  DF_FP_DID_POD=1
fi
''';

  /// Dart multiline raw strings drop the first newline after `'''`, so never
  /// end a splice with `r'''\nfi'''` — it becomes `fi` glued to [pubGetLine].
  static String wrapPubGetLine(String pubGetLine) => r'''
if [ "${DF_FP_SKIP_PUB_GET:-0}" = "1" ] && [ -f pubspec.lock ]; then
  _df_fp_log_skip "pub get 생략 (pubspec.lock 동일)" "8"
else
''' +
      '$pubGetLine\n' +
      'fi\n';

  static String wrapPodInstallBlock(String podBlock) => r'''
if [ "${DF_FP_SKIP_POD_INSTALL:-0}" = "1" ] && _df_fp_pod_synced; then
  _df_fp_log_skip "pod install 생략 (Podfile.lock 동기화됨)" "25"
else
''' +
      '$podBlock\n' +
      'fi\n';

  static Future<String> formatSummaryKo({
    required String projectRoot,
    required String bundleId,
  }) async {
    final BuildFastPathProfile? p = await loadProfile(
      projectRoot: projectRoot,
      bundleId: bundleId,
      platform: 'ios',
    );
    if (p == null) {
      return '▌ (빌드 fast-path 기억 없음 — 성공 시 pub get·pod·터널·설치 경로 학습)';
    }
    final String route = p.installMethod == 'ios_deploy'
        ? 'ios-deploy 우선'
        : (p.devicectlStallCount >= 2 ? 'devicectl stall→ios-deploy' : 'devicectl');
    return '▌ 빌드 fast-path · ${p.bundleId} · 성공 ${p.successCount}회 · '
        '설치 경로: $route · '
        '다음: pub=${p.pubspecLockSha256 != null ? "기억" : "—"} pod=${p.podfileLockSha256 != null ? "기억" : "—"}';
  }

  static String _shellQuote(String s) {
    if (s.isEmpty) return "''";
    return "'${s.replaceAll("'", "'\\''")}'";
  }
}

class BuildFastPathProfile {
  BuildFastPathProfile({
    required this.projectRoot,
    required this.bundleId,
    required this.platform,
    required this.deviceId,
    required this.lastSuccessAt,
    this.lastTunnelWarmAt,
    this.pubspecLockSha256,
    this.podfileLockSha256,
    this.pbxprojBundleAligned,
    this.builtVersion,
    this.installMethod,
    this.lastInstallSec,
    this.lastDevicectlInstallSec,
    this.lastIosDeployInstallSec,
    this.devicectlStallCount = 0,
    this.lastInstallWasFresh,
    this.projectYmlSha256,
    this.successCount = 1,
    this.cumulativeSkipSavingsSec = 0,
  });

  factory BuildFastPathProfile.fromJson(Map<String, dynamic> json) {
    return BuildFastPathProfile(
      projectRoot: json['projectRoot'] as String? ?? '',
      bundleId: json['bundleId'] as String? ?? '',
      platform: json['platform'] as String? ?? 'ios',
      deviceId: json['deviceId'] as String? ?? '',
      lastSuccessAt: DateTime.tryParse(json['lastSuccessAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      lastTunnelWarmAt:
          DateTime.tryParse(json['lastTunnelWarmAt'] as String? ?? ''),
      pubspecLockSha256: json['pubspecLockSha256'] as String?,
      podfileLockSha256: json['podfileLockSha256'] as String?,
      pbxprojBundleAligned: json['pbxprojBundleAligned'] as String?,
      builtVersion: json['builtVersion'] as String?,
      installMethod: json['installMethod'] as String?,
      lastInstallSec: (json['lastInstallSec'] as num?)?.toInt(),
      lastDevicectlInstallSec:
          (json['lastDevicectlInstallSec'] as num?)?.toInt(),
      lastIosDeployInstallSec:
          (json['lastIosDeployInstallSec'] as num?)?.toInt(),
      devicectlStallCount: (json['devicectlStallCount'] as num?)?.toInt() ?? 0,
      lastInstallWasFresh: json['lastInstallWasFresh'] as bool?,
      projectYmlSha256: json['projectYmlSha256'] as String?,
      successCount: (json['successCount'] as num?)?.toInt() ?? 1,
      cumulativeSkipSavingsSec:
          (json['cumulativeSkipSavingsSec'] as num?)?.toInt() ?? 0,
    );
  }

  final String projectRoot;
  final String bundleId;
  final String platform;
  final String deviceId;
  final DateTime lastSuccessAt;
  final DateTime? lastTunnelWarmAt;
  final String? pubspecLockSha256;
  final String? podfileLockSha256;
  final String? pbxprojBundleAligned;
  final String? builtVersion;
  final String? installMethod;
  final int? lastInstallSec;
  final int? lastDevicectlInstallSec;
  final int? lastIosDeployInstallSec;
  final int devicectlStallCount;
  final bool? lastInstallWasFresh;
  final String? projectYmlSha256;
  int successCount;
  int cumulativeSkipSavingsSec;

  Map<String, Object?> toJson() => <String, Object?>{
        'projectRoot': projectRoot,
        'bundleId': bundleId,
        'platform': platform,
        'deviceId': deviceId,
        'lastSuccessAt': lastSuccessAt.toIso8601String(),
        if (lastTunnelWarmAt != null)
          'lastTunnelWarmAt': lastTunnelWarmAt!.toIso8601String(),
        'pubspecLockSha256': pubspecLockSha256,
        'podfileLockSha256': podfileLockSha256,
        'pbxprojBundleAligned': pbxprojBundleAligned,
        'builtVersion': builtVersion,
        'installMethod': installMethod,
        'lastInstallSec': lastInstallSec,
        'lastDevicectlInstallSec': lastDevicectlInstallSec,
        'lastIosDeployInstallSec': lastIosDeployInstallSec,
        'devicectlStallCount': devicectlStallCount,
        'lastInstallWasFresh': lastInstallWasFresh,
        'projectYmlSha256': projectYmlSha256,
        'successCount': successCount,
        'cumulativeSkipSavingsSec': cumulativeSkipSavingsSec,
      };
}
