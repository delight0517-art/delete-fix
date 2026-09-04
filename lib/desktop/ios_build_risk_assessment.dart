import 'ios_project_path_risk.dart';
import 'ios_rebuild_crash_immunity.dart';
import 'system_pressure_probe.dart';

/// Explains why Delete Fix might die during an in-app iOS build.
class IosBuildRiskAssessment {
  const IosBuildRiskAssessment({
    required this.commaPath,
    required this.highSwap,
    required this.lowRam,
    required this.manyBuildProcesses,
    required this.recentUncleanExits,
    required this.pressure,
    this.wirelessTransport = false,
  });

  final bool commaPath;
  final bool highSwap;
  final bool lowRam;
  final bool manyBuildProcesses;
  final int recentUncleanExits;
  final SystemPressureSnapshot pressure;

  /// Same Wi‑Fi / CoreDevice network tunnel — slower and RAM-sensitive in-app.
  final bool wirelessTransport;

  bool get likelyGuiCrash =>
      commaPath ||
      lowRam ||
      highSwap ||
      manyBuildProcesses ||
      recentUncleanExits >= 2 ||
      pressure.likelyToKillIosBuild ||
      (wirelessTransport && (lowRam || pressure.likelyToKillIosBuild));

  String get headlineKo {
    if (commaPath && recentUncleanExits >= 2) {
      return '이 프로젝트는 쉼표 경로 + 최근 강제 종료로 '
          '앱 안 빌드가 매우 위험합니다';
    }
    if (wirelessTransport && commaPath) {
      return '무선 + 쉼표(,) 경로 — Terminal 배포를 권장합니다';
    }
    if (commaPath) {
      return '쉼표(,) 경로 — 앱 안 빌드 대신 Terminal을 권장합니다';
    }
    if (wirelessTransport && (lowRam || pressure.likelyToKillIosBuild)) {
      return '무선 배포 + Mac RAM 부족 — Terminal이 더 안전합니다';
    }
    if (wirelessTransport) {
      return '무선(Network) 배포 — Terminal 또는 앱 안 빌드를 선택하세요';
    }
    if (lowRam || pressure.likelyToKillIosBuild) {
      return '지금 Mac RAM이 빡빡해요 — Terminal이 더 안전합니다';
    }
    if (highSwap) {
      return '스왑 사용량이 커요 — 빌드 중 Delete Fix가 꺼질 수 있어요';
    }
    if (manyBuildProcesses) {
      return '다른 Xcode 빌드가 이미 돌고 있어요';
    }
    if (recentUncleanExits >= 1) {
      return '최근 이 폴더에서 Delete Fix가 빌드 중 종료됐어요';
    }
    return '빌드 방식을 선택하세요';
  }

  static Future<IosBuildRiskAssessment> evaluate(
    String projectRoot, {
    bool wirelessTransport = false,
  }) async {
    final SystemPressureSnapshot snap = await SystemPressureProbe.sample(
      projectRootForDisk: projectRoot,
    );
    final bool comma = IosProjectPathRisk.hasComma(projectRoot);
    final bool highSwap = comma && (snap.swapUsedMb ?? 0) > 3500;
    final bool lowRam = (snap.freeRamMb ?? double.infinity) < 800;
    final bool manyBuilds = snap.buildProcesses.length >= 4;
    final IosRebuildImmunityPlan plan =
        await IosRebuildCrashImmunity.planPreflight(projectRoot);
    return IosBuildRiskAssessment(
      commaPath: comma,
      highSwap: highSwap,
      lowRam: lowRam,
      manyBuildProcesses: manyBuilds,
      recentUncleanExits: plan.recentUncleanCount,
      pressure: snap,
      wirelessTransport: wirelessTransport,
    );
  }
}
