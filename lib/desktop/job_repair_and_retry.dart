import 'build_auto_fix_registry.dart';
import 'diagnostic_classifier.dart';
import 'job_retry.dart';
import 'jobs.dart';
import 'latest_ios_retry_source.dart';
import 'models.dart';
import 'project_store.dart';
import 'self_heal_orchestrator.dart';

/// One-tap handoff for failed jobs to the scoped Only Chat repair window.
abstract final class JobRepairAndRetry {
  JobRepairAndRetry._();

  /// Refresh discovery and bind a safe source remediation to the same unique
  /// current project that will be rebuilt. Reinstalling a selected artifact
  /// is deliberately excluded: it cannot apply a source fix and produce a new
  /// build.
  static Future<JobRetrySpec?> prepareLatestSourceRetry({
    required JobRetrySpec spec,
    required DateTime? previousScanAt,
    required Future<void> Function() rescan,
    required DateTime? Function() scannedAt,
    required Iterable<FlutterProject> Function() projects,
  }) async {
    if (spec.kind == JobRetryKind.installFromPath) return null;

    await rescan();
    final DateTime? refreshedAt = scannedAt();
    if (refreshedAt == null || refreshedAt == previousScanAt) return null;

    final List<FlutterProject> candidates = projects()
        .where((FlutterProject project) => project.rootPath.trim().isNotEmpty)
        .toList(growable: false);
    final JobRetrySpec? rebound = await switch (spec.kind) {
      JobRetryKind.iosReinstall || JobRetryKind.terminalInstall =>
        rebindIosRetryToLatestSource(spec, candidates),
      JobRetryKind.androidApkExport ||
      JobRetryKind.androidAabExport ||
      JobRetryKind.macRebuild => rebindBuildRetryToLatestSource(
        spec,
        candidates,
      ),
      JobRetryKind.installFromPath => null,
    };
    if (rebound == null || rebound.projectRoot.trim().isEmpty) return null;
    return rebound;
  }

  static Future<bool> run(
    Job job, {
    required Future<void> Function(JobRetrySpec retry, String projectRoot)
    openOnlyChatRepair,
  }) async {
    if (job.status != JobStatus.failed) return false;
    final JobRetrySpec? retry = job.retrySpec;
    if (retry == null || !JobRetryHub.hasHandler) {
      job.appendLine('▌ 자동 다운로드를 시작할 수 없어요: 이 작업에 안전한 재시도 경로가 없습니다.');
      return false;
    }
    if (retry.kind == JobRetryKind.installFromPath) {
      job.appendLine(
        '▌ 이 작업은 기존 설치 파일을 다시 설치하는 경로라 소스 자동 복구를 사용할 수 없습니다. '
        '최신 소스 빌드 작업을 선택해 주세요.',
      );
      return false;
    }
    final ProjectStore projectStore = ProjectStore.instance;
    final JobRetrySpec? latestRetry = await prepareLatestSourceRetry(
      spec: retry,
      previousScanAt: projectStore.scannedAt,
      rescan: projectStore.rescan,
      scannedAt: () => projectStore.scannedAt,
      projects: () => projectStore.projects,
    );
    if (latestRetry == null) {
      job.appendLine(
        '▌ 최신 등록 소스를 하나로 확인하지 못해 자동 복구를 적용하지 않았어요. '
        '원래 소스에는 변경하지 않았습니다.',
      );
      return false;
    }
    final String projectRoot = latestRetry.projectRoot;
    final String rawLog = job.log.join('\n');
    if (rawLog.contains('용량 부족') ||
        rawLog.contains('shortfallGiB') ||
        rawLog.contains('No space left on device')) {
      job.appendLine(
        '▌ 디스크 여유 공간 부족으로 빌드가 차단되어 코드 복구(Only Chat)를 열지 않습니다. Delete Fix 용량 정리 후 다시 빌드하세요.',
      );
      return false;
    }
    final DiagnosticReport diagnostics = DiagnosticClassifier.analyze(
      DiagnosticInputs(
        errorsLogTail: '',
        activeJobLog: rawLog,
        failuresBundle: '',
        recentJobsSection: '',
      ),
    );
    final List<DiagnosticFinding> critical = diagnostics.findings
        .where(
          (DiagnosticFinding finding) =>
              finding.severity == DiagnosticSeverity.critical,
        )
        .toList(growable: false);
    if (critical.isNotEmpty) {
      job.appendLine(
        '▌ 치명적 오류로 분류되어 자동 다운로드/설치를 멈췄어요: ${critical.first.titleKo}',
      );
      return false;
    }
    final SelfHealJobPlan plan = await SelfHealOrchestrator.planJobRemediations(
      logText: job.log.join('\n'),
      registry: BuildAutoFixRegistry.knownPatterns,
      projectRoot: projectRoot,
    );
    final bool requiresUserAction = plan.patternsToRun.any(
      (BuildAutoFixPattern pattern) =>
          pattern.safety != AutoFixSafety.cacheOnly ||
          !pattern.autoRetryAfterFix,
    );
    if (requiresUserAction) {
      job.appendLine('▌ 사용자 확인이 필요한 오류입니다. 자동 다운로드/설치는 시작하지 않습니다.');
      return false;
    }

    // Keep both former repair entry points in this visible, user-editable
    // conversation. Cache-only rules may inform the safety gate, but must not
    // silently bypass the Only Chat progress window.
    job.appendLine('▌ Only Chat 대화형 복구를 엽니다. 수정이 실제 적용된 경우에만 안전 빌드·설치를 요청합니다.');
    await openOnlyChatRepair(latestRetry, projectRoot);
    return true;
  }
}
