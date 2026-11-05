import 'dart:async';

import 'diagnostic_classifier.dart';
import 'failure_patterns.dart' show inferProjectRootFromJobLogLines;
import 'job_retry.dart';
import 'jobs.dart';
import 'build_auto_fix_registry.dart';
import 'self_heal_orchestrator.dart';

/// One-tap repair for failed jobs, using only registered, bounded remediations.
abstract final class JobRepairAndRetry {
  JobRepairAndRetry._();

  static Future<void> run(Job job) async {
    if (job.status != JobStatus.failed) return;
    final JobRetrySpec? retry = job.retrySpec;
    if (retry == null || !JobRetryHub.hasHandler) {
      job.appendLine('▌ 자동 다운로드를 시작할 수 없어요: 이 작업에 안전한 재시도 경로가 없습니다.');
      return;
    }
    final String? projectRoot =
        job.canonicalProjectRoot ??
        job.retrySpec?.projectRoot ??
        inferProjectRootFromJobLogLines(job.log);
    if (projectRoot == null || projectRoot.trim().isEmpty) {
      job.appendLine('▌ 자동 복구를 적용하지 않았어요: 프로젝트 경로를 확인할 수 없습니다.');
      return;
    }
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
        '▌ Only Chat 진단으로 원인을 확인하거나, 동일 설정 재시도는 위의 빨간 버튼에서 직접 선택하세요.',
      );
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
    unawaited(JobRetryHub.run(retry));
  }
}
