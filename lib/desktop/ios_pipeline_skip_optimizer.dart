import 'dart:io';

import 'ios_install_route_memory.dart';
import 'native_apple_build.dart';
import 'native_ios_device_blueprint.dart';
import 'project_build_fast_path.dart';
import 'recovery_prefs.dart';

/// Unified **auto-detect + skip** planner for iOS Terminal pipelines.
///
/// Merges [ProjectBuildFastPath], [IosInstallRouteMemory], preserve prefs,
/// and native install-only heuristics into one embed + one job-log summary.
abstract final class IosPipelineSkipOptimizer {
  IosPipelineSkipOptimizer._();

  static const String capability = 'ios_pipeline_skip_optimizer';

  /// Fresh `.app` younger than this → native install-only candidate.
  static const Duration nativeInstallOnlyAppTtl = Duration(minutes: 25);

  static Future<PipelineSkipPlan> analyze({
    required String projectRoot,
    required String bundleId,
    required String deviceId,
    bool nativeOnly = false,
    bool dartPodsAlreadyDone = false,
  }) async {
    final String root = projectRoot.trim();
    final BuildFastPathProfile? profile = await ProjectBuildFastPath.loadProfile(
      projectRoot: root,
      bundleId: bundleId,
      platform: 'ios',
    );

    final String? livePub = nativeOnly
        ? null
        : await ProjectBuildFastPath.fileSha256('$root/pubspec.lock');
    final String? livePod = nativeOnly
        ? null
        : await ProjectBuildFastPath.fileSha256('$root/ios/Podfile.lock');
    final String? liveYml = nativeOnly
        ? await ProjectBuildFastPath.fileSha256('$root/project.yml')
        : null;

    final bool skipPub = !nativeOnly &&
        profile != null &&
        livePub != null &&
        profile.pubspecLockSha256 == livePub;
    var skipPod = !nativeOnly &&
        profile != null &&
        livePod != null &&
        profile.podfileLockSha256 == livePod;
    if (dartPodsAlreadyDone) skipPod = true;
    final bool skipAlign = profile != null &&
        profile.pbxprojBundleAligned == bundleId.trim() &&
        profile.successCount >= 1;

    final DateTime? tunnelMarker = await ProjectBuildFastPath.readTunnelWarmMarker(
      projectRoot: root,
      deviceId: deviceId,
    );
    final bool markerTunnelFresh = tunnelMarker != null &&
        DateTime.now().difference(tunnelMarker) <
            ProjectBuildFastPath.tunnelWarmTtl;

    final bool preserveEnabled =
        await RecoveryPrefs.getPreserveAppDataAcrossReinstall();
    final bool skipPreserveBackup = !preserveEnabled;

    final NativeInstallOnlyHint? installOnly =
        nativeOnly ? await _nativeInstallOnlyHint(root, bundleId, profile) : null;
    final bool skipNativeBuild = installOnly?.eligible == true;

    final FlutterInstallOnlyHint? flutterOnly = nativeOnly
        ? null
        : await _flutterInstallOnlyHint(root, profile, livePub);
    final bool skipFlutterBuild = flutterOnly?.eligible == true;

    final bool installOnlyRun = skipNativeBuild || skipFlutterBuild;

    final bool skipPeerXcode = !nativeOnly &&
        profile != null &&
        profile.successCount >= 1 &&
        DateTime.now().difference(profile.lastSuccessAt) <
            const Duration(minutes: 20);

    final bool skipFrameworkResign =
        installOnlyRun || (profile != null && profile.successCount >= 2);

    var skipInstallProbe = profile != null &&
        profile.successCount >= 1 &&
        profile.builtVersion != null &&
        profile.builtVersion!.trim().isNotEmpty &&
        profile.lastInstallWasFresh != true;
    if (installOnlyRun && profile != null && profile.successCount >= 1) {
      skipInstallProbe = true;
    }

    // Always install a standalone Release build — never auto-downgrade to
    // --profile as a "fast path", even after prior successful builds.
    final bool useFlutterProfileBuild = false;

    final bool preferIosDeploy =
        IosInstallRouteMemory.preferIosDeployFirst(profile);
    final int stallSwitchSec =
        IosInstallRouteMemory.stallSwitchSeconds(profile: profile);

    final bool skipXcodegen = nativeOnly &&
        (installOnlyRun ||
            (liveYml != null &&
                profile != null &&
                profile.projectYmlSha256 == liveYml &&
                profile.successCount >= 1));

    final bool skipTunnelHeavy = installOnlyRun && preferIosDeploy ||
        markerTunnelFresh ||
        (profile != null &&
            profile.deviceId == deviceId.trim() &&
            profile.lastTunnelWarmAt != null &&
            DateTime.now().difference(profile.lastTunnelWarmAt!) <
                ProjectBuildFastPath.tunnelWarmTtl);

    final List<PipelineSkipItem> items = <PipelineSkipItem>[
      if (!nativeOnly)
        PipelineSkipItem(
          id: 'pub_get',
          skip: skipPub,
          labelKo: 'pub get',
          reasonKo: skipPub
              ? 'pubspec.lock 동일 (성공 기억 #${profile?.successCount ?? 0})'
              : 'lockfile 변경 또는 첫 빌드',
          savedSec: skipPub ? 8 : 0,
        ),
      if (!nativeOnly)
        PipelineSkipItem(
          id: 'pod_install',
          skip: skipPod,
          labelKo: 'pod install',
          reasonKo: skipPod
              ? 'Podfile.lock ↔ Manifest.lock 동기화됨'
              : 'Pods 미동기화 또는 첫 빌드',
          savedSec: skipPod ? 25 : 0,
        ),
      PipelineSkipItem(
        id: 'pbx_align',
        skip: skipAlign,
        labelKo: '번들 ID 정렬',
        reasonKo: skipAlign
            ? 'pbxproj 이미 정렬됨'
            : '첫 정렬 또는 bundle drift',
        savedSec: skipAlign ? 12 : 0,
      ),
      PipelineSkipItem(
        id: 'tunnel_heavy',
        skip: skipTunnelHeavy,
        labelKo: 'DDI·Xcode 터널 워밍업',
        reasonKo: skipTunnelHeavy
            ? (installOnlyRun && preferIosDeploy
                ? 'install-only · ios-deploy — CoreDevice 터널 불필요'
                : '같은 기기 · ${ProjectBuildFastPath.tunnelWarmTtl.inMinutes}분 이내 성공')
            : '터널 cold 또는 기기 변경',
        savedSec: skipTunnelHeavy ? 90 : 0,
      ),
      PipelineSkipItem(
        id: 'preserve_backup',
        skip: true,
        labelKo: '앱 데이터 백업 (설치 전)',
        reasonKo: preserveEnabled
            ? '고급 옵션 켜짐 — 업그레이드는 자동 유지 · 매번 copy 생략'
            : '설정 꺼짐 (기본) — 설치만 진행',
        savedSec: 5,
      ),
      PipelineSkipItem(
        id: 'install_route',
        skip: false,
        labelKo: '설치 경로',
        reasonKo: preferIosDeploy
            ? 'ios-deploy 우선 (devicectl stall ${profile?.devicectlStallCount ?? 0}회)'
            : 'devicectl 우선 · ${stallSwitchSec}s 무진행 시 ios-deploy',
        savedSec: preferIosDeploy ? 120 : 0,
      ),
      if (nativeOnly)
        PipelineSkipItem(
          id: 'xcodegen',
          skip: skipXcodegen,
          labelKo: 'xcodegen',
          reasonKo: skipXcodegen
              ? (installOnlyRun
                  ? 'install-only — xcodebuild 생략'
                  : 'project.yml 동일 (성공 기억 #${profile?.successCount ?? 0})')
              : liveYml == null
                  ? 'project.yml 없음'
                  : 'project.yml 변경 또는 첫 빌드',
          savedSec: skipXcodegen ? 5 : 0,
        ),
      if (nativeOnly)
        PipelineSkipItem(
          id: 'native_xcodebuild',
          skip: skipNativeBuild,
          labelKo: 'xcodebuild (네이티브)',
          reasonKo: installOnly?.reasonKo ??
              '소스/DerivedData 변경 — 전체 빌드 필요',
          savedSec: skipNativeBuild ? 180 : 0,
        ),
      if (!nativeOnly)
        PipelineSkipItem(
          id: 'flutter_build',
          skip: skipFlutterBuild,
          labelKo: 'flutter build ios',
          reasonKo: flutterOnly?.reasonKo ??
              '소스/Runner.app 변경 — 전체 빌드 필요',
          savedSec: skipFlutterBuild ? 240 : 0,
        ),
      if (!nativeOnly)
        PipelineSkipItem(
          id: 'flutter_profile',
          skip: useFlutterProfileBuild,
          labelKo: 'Flutter Profile 빌드',
          reasonKo: useFlutterProfileBuild
              ? '2회차+ — Release 대신 Profile (~40% 빠름)'
              : '첫 빌드 — Release',
          savedSec: useFlutterProfileBuild ? 120 : 0,
        ),
      if (!nativeOnly)
        PipelineSkipItem(
          id: 'peer_xcode_wait',
          skip: skipPeerXcode,
          labelKo: 'peer xcodebuild 대기',
          reasonKo: skipPeerXcode
              ? '20분 이내 성공 — build.db 대기 생략'
              : '동시 xcodebuild 잠금 완화',
          savedSec: skipPeerXcode ? 30 : 0,
        ),
      PipelineSkipItem(
        id: 'framework_resign',
        skip: skipFrameworkResign,
        labelKo: 'Frameworks resign',
        reasonKo: skipFrameworkResign
            ? (installOnlyRun
                ? 'install-only — 이미 서명된 .app'
                : '직전 설치 성공 — codesign 생략')
            : '첫 설치 또는 서명 이슈 가능',
        savedSec: skipFrameworkResign ? 15 : 0,
      ),
      PipelineSkipItem(
        id: 'install_version_probe',
        skip: skipInstallProbe,
        labelKo: '설치 후 버전 조회',
        reasonKo: skipInstallProbe
            ? '빌드 버전 기억 — devicectl info apps 생략'
            : '기기 버전 확인',
        savedSec: skipInstallProbe ? 25 : 0,
      ),
    ];

    return PipelineSkipPlan(
      projectRoot: root,
      bundleId: bundleId,
      deviceId: deviceId,
      nativeOnly: nativeOnly,
      profile: profile,
      items: items,
      skipPub: skipPub,
      skipPod: skipPod,
      skipAlign: skipAlign,
      skipTunnelHeavy: skipTunnelHeavy,
      skipPreserveBackup: skipPreserveBackup,
      preserveEnabled: preserveEnabled,
      skipXcodegen: skipXcodegen,
      preferIosDeploy: preferIosDeploy,
      stallSwitchSec: stallSwitchSec,
      skipNativeBuild: skipNativeBuild,
      nativeInstallOnlyAppPath: installOnly?.appPath,
      skipFlutterBuild: skipFlutterBuild,
      flutterInstallOnlyAppPath: flutterOnly?.appPath,
      skipPeerXcode: skipPeerXcode,
      skipFrameworkResign: skipFrameworkResign,
      skipInstallProbe: skipInstallProbe,
      useFlutterProfileBuild: useFlutterProfileBuild,
      knownBuiltVersion: profile?.builtVersion,
      tunnelWarmMarkerPath: ProjectBuildFastPath.tunnelWarmMarkerPath(
        projectRoot: root,
        deviceId: deviceId,
      ),
    );
  }

  static Future<FlutterInstallOnlyHint?> _flutterInstallOnlyHint(
    String projectRoot,
    BuildFastPathProfile? profile,
    String? livePubSha,
  ) async {
    if (profile == null || profile.successCount < 1) {
      return const FlutterInstallOnlyHint(
        eligible: false,
        reasonKo: '성공 기억 없음 — flutter build 필요',
      );
    }
    if (livePubSha != null &&
        profile.pubspecLockSha256 != null &&
        profile.pubspecLockSha256 != livePubSha) {
      return const FlutterInstallOnlyHint(
        eligible: false,
        reasonKo: 'pubspec.lock 변경 — 재빌드 필요',
      );
    }
    final String appPath = '$projectRoot/build/ios/iphoneos/Runner.app';
    final Directory app = Directory(appPath);
    if (!await app.exists()) {
      return const FlutterInstallOnlyHint(
        eligible: false,
        reasonKo: 'Runner.app 없음',
      );
    }
    final DateTime appMtime = (await app.stat()).modified;
    final Duration age = DateTime.now().difference(appMtime);
    if (age > nativeInstallOnlyAppTtl) {
      return FlutterInstallOnlyHint(
        eligible: false,
        reasonKo: 'Runner.app 이 ${age.inMinutes}분 전 — 재빌드 권장',
        appPath: appPath,
      );
    }
    final DateTime? srcNewer =
        await _flutterSourceNewerThan(projectRoot, appMtime);
    if (srcNewer != null) {
      return FlutterInstallOnlyHint(
        eligible: false,
        reasonKo: 'Dart/소스 변경 — 재빌드 필요',
        appPath: appPath,
      );
    }
    return FlutterInstallOnlyHint(
      eligible: true,
      reasonKo: '최근 Runner.app (${age.inMinutes}분) · lockfile 동일 — install-only',
      appPath: appPath,
    );
  }

  static Future<DateTime?> _flutterSourceNewerThan(
    String projectRoot,
    DateTime appMtime,
  ) async {
    DateTime? newest;
    final List<String> exts = <String>[
      '.dart',
      '.swift',
      '.m',
      '.mm',
      '.h',
      '.plist',
      '.yaml',
    ];
    final Directory root = Directory(projectRoot);
    if (!await root.exists()) return null;
    try {
      await for (final FileSystemEntity e in root.list(recursive: true)) {
        if (e is! File) continue;
        final String path = e.path;
        if (path.contains('/build/') ||
            path.contains('DerivedData') ||
            path.contains('/.git/') ||
            path.contains('/.dart_tool/')) {
          continue;
        }
        if (!exts.any(path.endsWith)) continue;
        final DateTime m = (await e.stat()).modified;
        if (m.isAfter(appMtime)) {
          if (newest == null || m.isAfter(newest)) newest = m;
        }
      }
    } catch (_) {
      return null;
    }
    return newest;
  }

  static Future<NativeInstallOnlyHint?> _nativeInstallOnlyHint(
    String projectRoot,
    String bundleId,
    BuildFastPathProfile? profile,
  ) async {
    if (profile == null || profile.successCount < 1) {
      return const NativeInstallOnlyHint(
        eligible: false,
        reasonKo: '성공 기억 없음 — 첫 빌드 필요',
      );
    }
    final String dd = derivedDataPathForDeleteFix(projectRoot);
    final Directory active = Directory('$dd/active');
    if (!await active.exists()) {
      return const NativeInstallOnlyHint(
        eligible: false,
        reasonKo: 'DerivedData active 없음',
      );
    }

    String? newestApp;
    int newestMtime = 0;
    try {
      await for (final FileSystemEntity e
          in active.list(recursive: true, followLinks: false)) {
        if (e is! Directory) continue;
        if (!e.path.endsWith('.app')) continue;
        final int m = (await e.stat()).modified.millisecondsSinceEpoch;
        if (m > newestMtime) {
          newestMtime = m;
          newestApp = e.path;
        }
      }
    } catch (_) {
      return const NativeInstallOnlyHint(
        eligible: false,
        reasonKo: 'DerivedData 스캔 실패',
      );
    }
    if (newestApp == null) {
      return const NativeInstallOnlyHint(
        eligible: false,
        reasonKo: 'active 아래 .app 없음',
      );
    }

    final String? cachedBundleId = await readIosAppBundleIdentifier(newestApp);
    if (cachedBundleId != bundleId.trim()) {
      return NativeInstallOnlyHint(
        eligible: false,
        reasonKo: cachedBundleId == null
            ? '최근 .app 번들 ID 확인 실패 — 전체 재빌드'
            : '캐시 .app 번들 ID 불일치 ($cachedBundleId) — 전체 재빌드',
        appPath: newestApp,
      );
    }

    final DateTime appMtime =
        DateTime.fromMillisecondsSinceEpoch(newestMtime);
    final Duration age = DateTime.now().difference(appMtime);
    if (age > nativeInstallOnlyAppTtl) {
      return NativeInstallOnlyHint(
        eligible: false,
        reasonKo: '.app 이 ${age.inMinutes}분 전 — 재빌드 권장',
        appPath: newestApp,
      );
    }

    final DateTime? srcNewer = await _sourceNewerThan(projectRoot, appMtime);
    if (srcNewer != null) {
      return NativeInstallOnlyHint(
        eligible: false,
        reasonKo: '소스 변경됨 (${srcNewer.difference(appMtime).inMinutes}분 후 수정)',
        appPath: newestApp,
      );
    }

    return NativeInstallOnlyHint(
      eligible: true,
      reasonKo: '최근 .app (${age.inMinutes}분 전) · 소스 동일 — install-only',
      appPath: newestApp,
    );
  }

  static Future<DateTime?> _sourceNewerThan(
    String projectRoot,
    DateTime appMtime,
  ) async {
    DateTime? newest;
    final List<String> exts = <String>['.swift', '.m', '.mm', '.h', '.plist'];
    final Directory root = Directory(projectRoot);
    if (!await root.exists()) return null;
    try {
      await for (final FileSystemEntity e in root.list(recursive: true)) {
        if (e is! File) continue;
        final String path = e.path;
        if (path.contains('/build/') ||
            path.contains('DerivedData') ||
            path.contains('/.git/')) {
          continue;
        }
        if (!exts.any(path.endsWith)) continue;
        final DateTime m = (await e.stat()).modified;
        if (m.isAfter(appMtime)) {
          if (newest == null || m.isAfter(newest)) newest = m;
        }
      }
    } catch (_) {
      return null;
    }
    return newest;
  }

  /// Full bash embed: fast-path + pipeline skip flags + startup report.
  static Future<String> bashEmbedBlock({
    required String projectRoot,
    required String bundleId,
    required String deviceId,
    bool nativeOnly = false,
    bool dartPodsAlreadyDone = false,
  }) async {
    final PipelineSkipPlan plan = await analyze(
      projectRoot: projectRoot,
      bundleId: bundleId,
      deviceId: deviceId,
      nativeOnly: nativeOnly,
      dartPodsAlreadyDone: dartPodsAlreadyDone,
    );
    final int tunnelEpoch =
        (plan.profile?.lastTunnelWarmAt?.millisecondsSinceEpoch ?? 0) ~/ 1000;

    return '''
# === Delete Fix · pipeline skip optimizer ($capability) ===
${plan._fastPathVars(tunnelEpoch)}
PO_SKIP_PRESERVE=${plan.skipPreserveBackup ? '1' : '0'}
PO_SKIP_NATIVE_BUILD=${plan.skipNativeBuild ? '1' : '0'}
PO_SKIP_FLUTTER_BUILD=${plan.skipFlutterBuild ? '1' : '0'}
PO_INSTALL_ONLY=${(plan.skipNativeBuild || plan.skipFlutterBuild) ? '1' : '0'}
PO_FLUTTER_INSTALL_APP=${_shellQuote(plan.flutterInstallOnlyAppPath ?? '')}
DF_FP_SKIP_PEER_XCODE=${plan.skipPeerXcode ? '1' : '0'}
DF_FP_SKIP_FRAMEWORK_RESIGN=${plan.skipFrameworkResign ? '1' : '0'}
DF_FP_SKIP_INSTALL_PROBE=${plan.skipInstallProbe ? '1' : '0'}
DF_FP_KNOWN_BUILT_VERSION=${_shellQuote(plan.knownBuiltVersion ?? '')}
DF_FP_FLUTTER_PROFILE_BUILD=${plan.useFlutterProfileBuild ? '1' : '0'}
PO_TUNNEL_MARKER=${_shellQuote(plan.tunnelWarmMarkerPath)}
DF_FP_SKIP_XCODEGEN=${plan.skipXcodegen ? '1' : '0'}
PO_NATIVE_INSTALL_APP=${_shellQuote(plan.nativeInstallOnlyAppPath ?? '')}
${IosInstallRouteMemory.bashVarsFromProfile(
      plan.profile,
      stallSwitchSec: plan.stallSwitchSec,
      preferIosDeploy: plan.preferIosDeploy,
    )}
_df_fp_log_skip() {
  echo "▌ Delete Fix fast-path · \$1 (~\$2초 절약 · 이 프로젝트 성공 기억 #\$DF_FP_SUCCESS_COUNT)"
}
_df_fp_pod_synced() {
  [ -f ios/Podfile.lock ] && [ -f ios/Pods/Manifest.lock ] || return 1
  /usr/bin/cmp -s ios/Podfile.lock ios/Pods/Manifest.lock
}
_df_fp_record_tunnel_warm() {
  local _m="\${PO_TUNNEL_MARKER:-}"
  [ -z "\$_m" ] && return 0
  /bin/mkdir -p "\$(/usr/bin/dirname "\$_m")"
  /bin/date +%s > "\$_m"
}
${bashReportSnippet(plan)}
# === end pipeline skip optimizer ===
''';
  }

  static String bashReportSnippet(PipelineSkipPlan plan) {
    final StringBuffer lines = StringBuffer()
      ..writeln('_df_pipeline_skip_report() {')
      ..writeln('  echo ""')
      ..writeln(
        '  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"',
      )
      ..writeln('  echo "▌ Delete Fix · 자동 스킵 감지 (pipeline optimizer)"')
      ..writeln(
        '  echo "▌ 프로젝트: ${plan.bundleId} · 성공 기억 #${plan.profile?.successCount ?? 0}"',
      );
    for (final PipelineSkipItem item in plan.items) {
      final String mark = item.skip ? '✓ 생략' : '→ 실행';
      lines.writeln(
        '  echo "▌   [$mark] ${item.labelKo} — ${item.reasonKo}"',
      );
    }
    if (plan.skipNativeBuild || plan.skipFlutterBuild) {
      lines.writeln(
        '  echo "▌ 이번 실행: **install-only** — wall-clock 예상 **10~90초** (이전 xcodebuild 시간과 별개)"',
      );
    }
    lines
      ..writeln(
        '  echo "▌ 예상 절약: ~${plan.totalSavedSec}초 (불필요 단계 자동 생략)"',
      )
      ..writeln(
        '  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"',
      )
      ..writeln('}')
      ..writeln('_df_pipeline_skip_report');
    return lines.toString();
  }

  static Future<List<String>> formatPlanLinesKo({
    required String projectRoot,
    required String bundleId,
    required String deviceId,
    bool nativeOnly = false,
  }) async {
    final PipelineSkipPlan plan = await analyze(
      projectRoot: projectRoot,
      bundleId: bundleId,
      deviceId: deviceId,
      nativeOnly: nativeOnly,
    );
    if (plan.profile == null && plan.items.every((PipelineSkipItem i) => !i.skip)) {
      return <String>[
        '▌ pipeline skip · 첫 빌드 — 성공 후 불필요 단계 자동 생략 학습',
      ];
    }
    final List<String> out = <String>[
      '▌ pipeline skip · ${plan.bundleId} · ~${plan.totalSavedSec}초 절약 예상',
    ];
    for (final PipelineSkipItem item in plan.items.where((PipelineSkipItem i) => i.skip)) {
      out.add('▌   ✓ ${item.labelKo}: ${item.reasonKo}');
    }
    final List<PipelineSkipItem> run = plan.items
        .where((PipelineSkipItem i) => !i.skip && i.id != 'install_route')
        .toList();
    if (run.isNotEmpty) {
      out.add('▌   → ${run.map((PipelineSkipItem i) => i.labelKo).join(' · ')} 실행');
    }
    return out;
  }

  static String _shellQuote(String s) {
    if (s.isEmpty) return "''";
    return "'${s.replaceAll("'", "'\\''")}'";
  }
}

class PipelineSkipPlan {
  PipelineSkipPlan({
    required this.projectRoot,
    required this.bundleId,
    required this.deviceId,
    required this.nativeOnly,
    required this.profile,
    required this.items,
    required this.skipPub,
    required this.skipPod,
    required this.skipAlign,
    required this.skipTunnelHeavy,
    required this.skipPreserveBackup,
    required this.preserveEnabled,
    required this.skipXcodegen,
    required this.preferIosDeploy,
    required this.stallSwitchSec,
    required this.skipNativeBuild,
    this.nativeInstallOnlyAppPath,
    this.skipFlutterBuild = false,
    this.flutterInstallOnlyAppPath,
    this.skipPeerXcode = false,
    this.skipFrameworkResign = false,
    this.skipInstallProbe = false,
    this.useFlutterProfileBuild = false,
    this.knownBuiltVersion,
    this.tunnelWarmMarkerPath = '',
  });

  final String projectRoot;
  final String bundleId;
  final String deviceId;
  final bool nativeOnly;
  final BuildFastPathProfile? profile;
  final List<PipelineSkipItem> items;
  final bool skipPub;
  final bool skipPod;
  final bool skipAlign;
  final bool skipTunnelHeavy;
  final bool skipPreserveBackup;
  final bool preserveEnabled;
  final bool skipXcodegen;
  final bool preferIosDeploy;
  final int stallSwitchSec;
  final bool skipNativeBuild;
  final String? nativeInstallOnlyAppPath;
  final bool skipFlutterBuild;
  final String? flutterInstallOnlyAppPath;
  final bool skipPeerXcode;
  final bool skipFrameworkResign;
  final bool skipInstallProbe;
  final bool useFlutterProfileBuild;
  final String? knownBuiltVersion;
  final String tunnelWarmMarkerPath;

  int get totalSavedSec =>
      items.fold<int>(0, (int a, PipelineSkipItem i) => a + (i.skip ? i.savedSec : 0));

  String _fastPathVars(int tunnelEpoch) => '''
DF_FP_BUNDLE='${bundleId.replaceAll("'", "'\\''")}'
DF_FP_DEVICE='${deviceId.replaceAll("'", "'\\''")}'
DF_FP_SKIP_PUB_GET=${skipPub ? '1' : '0'}
DF_FP_SKIP_POD_INSTALL=${skipPod ? '1' : '0'}
DF_FP_SKIP_PBX_ALIGN=${skipAlign ? '1' : '0'}
DF_FP_SKIP_TUNNEL_HEAVY=${skipTunnelHeavy ? '1' : '0'}
DF_FP_TUNNEL_EPOCH=$tunnelEpoch
DF_FP_SUCCESS_COUNT=${profile?.successCount ?? 0}
''';
}

class PipelineSkipItem {
  const PipelineSkipItem({
    required this.id,
    required this.skip,
    required this.labelKo,
    required this.reasonKo,
    required this.savedSec,
  });

  final String id;
  final bool skip;
  final String labelKo;
  final String reasonKo;
  final int savedSec;
}

class NativeInstallOnlyHint {
  const NativeInstallOnlyHint({
    required this.eligible,
    required this.reasonKo,
    this.appPath,
  });

  final bool eligible;
  final String reasonKo;
  final String? appPath;
}

class FlutterInstallOnlyHint {
  const FlutterInstallOnlyHint({
    required this.eligible,
    required this.reasonKo,
    this.appPath,
  });

  final bool eligible;
  final String reasonKo;
  final String? appPath;
}
