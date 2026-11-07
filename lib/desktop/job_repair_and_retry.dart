import 'dart:async';

import 'build_auto_fix_registry.dart';
import 'diagnostic_classifier.dart';
import 'job_retry.dart';
import 'jobs.dart';
import 'latest_ios_retry_source.dart';
import 'models.dart';
import 'project_store.dart';
import 'self_heal_orchestrator.dart';

/// One-tap repair for failed jobs, using only registered, bounded remediations.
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

  static Future<void> run(
    Job job, {
    Future<void> Function(JobRetrySpec retry, String projectRoot)?
    onNoRegisteredFix,
  }) async {
    if (job.status != JobStatus.failed) return;
    final JobRetrySpec? retry = job.retrySpec;
    if (retry == null || !JobRetryHub.hasHandler) {
      job.appendLine('▌ 자동 다운로드를 시작할 수 없어요: 이 작업에 안전한 재시도 경로가 없습니다.');
      return;
    }
    if (retry.kind == JobRetryKind.installFromPath) {
      job.appendLine(
        '▌ 이 작업은 기존 설치 파일을 다시 설치하는 경로라 소스 자동 복구를 사용할 수 없습니다. '
        '최신 소스 빌드 작업을 선택해 주세요.',
      );
      return;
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
      return;
    }
    final String projectRoot = latestRetry.projectRoot;
    final DiagnosticReport diagnostics = DiagnosticClassifier.analyze(
      DiagnosticInputs(
        errorsLogTail: '',
        activeJobLog: job.log.join('\n'),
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
      return;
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
      return;
    }

    job.appendLine('▌ 실패 로그를 바탕으로 안전 복구를 확인합니다.');
    final List<BuildAutoFixOutcome> outcomes = plan.patternsToRun.isEmpty
        ? const <BuildAutoFixOutcome>[]
        : await BuildAutoFixRegistry.tryAutoFix(
            job: job,
            autoRetry: () async {},
          );
    if (outcomes.isEmpty) {
      job.appendLine(
        '▌ 등록된 안전 수정이 없어 다시 빌드·설치하지 않았어요. 같은 오류를 자동으로 반복하지 않았습니다.',
      );
      job.appendLine(
        '▌ Only Chat 작업 채팅을 열어 실패 로그를 전달합니다. 허용된 프로젝트 파일 수정이 완료되면 새 빌드·설치를 한 번 요청합니다.',
      );
      await onNoRegisteredFix?.call(latestRetry, projectRoot);
      return;
    }
    final bool needsUserAction = outcomes.any(
      (BuildAutoFixOutcome outcome) => outcome.reason == 'requires_user_action',
    );
    final bool fixed = outcomes.any(
      (BuildAutoFixOutcome outcome) =>
          outcome.ranRemediation && outcome.reason == null,
    );
    final bool knownFixFailed = outcomes.any(
      (BuildAutoFixOutcome outcome) =>
          outcome.ranRemediation && outcome.reason != null,
    );
    if (needsUserAction) {
      job.appendLine('✗ 사용자 확인이 필요한 오류입니다. 자동 다운로드/설치는 시작하지 않습니다.');
      return;
    }
    if (knownFixFailed) {
      job.appendLine('✗ 안전 복구가 실패했으므로 재시도하지 않습니다.');
      return;
    }
    if (outcomes.isNotEmpty && !fixed) {
      job.appendLine('✗ 적용된 안전 복구가 없습니다. 다운로드/설치를 시작하지 않습니다.');
      return;
    }
    if (fixed) {
      job.appendLine('✓ 안전 복구를 적용했습니다.');
    }
    job.appendLine('▌ 같은 작업을 다시 시작합니다. 다운로드/설치 완료는 새 작업 결과에서 확인하세요.');
    unawaited(JobRetryHub.run(latestRetry));
  }
}
