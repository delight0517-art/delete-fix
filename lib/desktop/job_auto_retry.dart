import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'build_routing_prefs.dart';
import 'failure_patterns.dart';
import 'ios_terminal_build_orchestrator.dart';
import 'job_repair_and_retry.dart';
import 'job_retry.dart';
import 'jobs.dart';
import 'only_chat_failure_diagnostic.dart';
import 'only_chat_job_repair_launcher.dart';

/// Looks up the `df-deploy` manifest project key whose `rootPath` matches [projectRoot].
String? findDfDeployProjectNameForRoot(
  String projectRoot, {
  String? manifestPath,
}) {
  final String normalizedTarget = _normalizeDirPath(projectRoot);
  if (normalizedTarget.isEmpty) return null;
  final String home = Platform.environment['HOME'] ?? '';
  final String resolvedManifest = manifestPath ?? '$home/.deletefix/projects.json';
  final File file = File(resolvedManifest);
  if (!file.existsSync()) return null;
  try {
    final Object? decoded = jsonDecode(file.readAsStringSync());
    if (decoded is! Map<String, dynamic>) return null;
    final Object? projects = decoded['projects'];
    if (projects is! Map<String, dynamic>) return null;
    for (final MapEntry<String, dynamic> entry in projects.entries) {
      final Object? meta = entry.value;
      if (meta is! Map<String, dynamic>) continue;
      final String? root = meta['rootPath'] as String?;
      if (root != null && _normalizeDirPath(root) == normalizedTarget) {
        return entry.key;
      }
    }
  } catch (_) {}
  return null;
}

String _normalizeDirPath(String raw) {
  String p = raw.trim();
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

/// Runs `~/.local/bin/df-deploy run <dfProject>` inside a tracked [Job].
/// Returns true if the process exited with 0.
Future<bool> launchDfDeployJob({
  required String title,
  required String dfProject,
  required String projectRoot,
  String? bundleId,
  String? deviceId,
  JobRetrySpec? retrySpec,
  required String reasonLabel,
}) async {
  final String home = Platform.environment['HOME'] ?? '';
  final String dfDeployBin = '$home/.local/bin/df-deploy';
  final Job dfJob = JobController.instance.add(
    title: title,
    subtitle: dfProject,
  );
  dfJob.bindProjectRoot(projectRoot);
  if (retrySpec != null) {
    dfJob.setRetrySpec(retrySpec);
  }
  dfJob.autoRetryAllowed = false;
  dfJob.appendLine('▶ $dfDeployBin run $dfProject ($reasonLabel)');
  dfJob.appendLine('▌ 프로젝트: $projectRoot');
  if (bundleId != null && bundleId.trim().isNotEmpty) {
    dfJob.appendLine('▌ 번들: $bundleId');
  }
  if (deviceId != null && deviceId.trim().isNotEmpty) {
    dfJob.appendLine('▌ 기기: $deviceId');
  }
  try {
    final Process proc = await Process.start(
      dfDeployBin,
      <String>['run', dfProject],
      environment: <String, String>{
        ...Platform.environment,
        'PATH':
            '$home/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:${Platform.environment['PATH'] ?? ''}',
      },
    );
    dfJob.bindActiveChildProcess(proc);
    final Completer<void> outDone = Completer<void>();
    final Completer<void> errDone = Completer<void>();
    proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          dfJob.appendLine,
          onDone: () => outDone.complete(),
          onError: (_) {
            if (!outDone.isCompleted) outDone.complete();
          },
        );
    proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (String line) => dfJob.appendLine('stderr: $line'),
          onDone: () => errDone.complete(),
          onError: (_) {
            if (!errDone.isCompleted) errDone.complete();
          },
        );
    final int exitCode = await proc.exitCode;
    await Future.wait<void>(<Future<void>>[outDone.future, errDone.future]);
    if (exitCode == 0) {
      dfJob.appendLine('✓ $title 완료 ($dfProject)');
      dfJob.markSucceeded();
      return true;
    }
    dfJob.appendLine('✗ $title 실패 ($dfProject, exit $exitCode)');
    dfJob.markFailed();
    return false;
  } catch (e, st) {
    debugPrint('launchDfDeployJob($dfProject): $e\n$st');
    dfJob.appendLine('❌ df-deploy 실행 오류: $e');
    dfJob.markFailed();
    return false;
  }
}

/// When a job fails, optionally re-run the same pipeline or trigger Only Chat AI fix
/// without the user pressing **다시 시도**.
class JobAutoRetry {
  JobAutoRetry._();

  static final Set<String> _inFlight = <String>{};

  /// Per project+kind attempt count (survives new [Job] instances).
  static final Map<String, int> _attemptsByLedgerKey = <String, int>{};

  /// One cause-changing recovery may exceed the generic retry cap.
  static final Set<String> _bundleMismatchRepairAttempted = <String>{};

  static String _ledgerKey(JobRetrySpec spec) =>
      '${spec.kind.name}|${spec.projectRoot}';

  static Future<void> scheduleIfEnabled(Job job) async {
    if (!job.autoRetryAllowed) return;
    final JobRetrySpec? spec = job.retrySpec;
    if (spec == null || !JobRetryHub.hasHandler) return;
    if (_inFlight.contains(job.id)) return;

    final bool enabled = await BuildRoutingPrefs.getAutoRetryOnFailure();
    if (!enabled) return;

    final int max = await BuildRoutingPrefs.getAutoRetryMaxAttempts();
    final String ledgerKey = _ledgerKey(spec);
    final String repairKey = spec.projectRoot;
    final int prior = _attemptsByLedgerKey[ledgerKey] ?? 0;
    final String logText = job.log.join('\n');
    final bool bundleMismatchRepair =
        failureLogLooksLikeIosInstallBundleIdMismatch(logText);

    if (spec.kind == JobRetryKind.terminalInstall && !bundleMismatchRepair) {
      final String? stopReason = iosInstallAutomaticRetryStopReason(logText);
      if (stopReason != null) {
        job.appendLine('▌ **자동 설치 재시도 중지** — $stopReason');
        return;
      }
    }

    if (bundleMismatchRepair &&
        _bundleMismatchRepairAttempted.contains(repairKey)) {
      job.appendLine(
        '▌ **자동 복구 중지** — 번들 ID 불일치 전체 재빌드는 이미 1회 실행했어요. '
        '같은 원인의 반복 설치를 막습니다.',
      );
      return;
    }

    if (prior >= max && !bundleMismatchRepair) {
      job.appendLine(
        '▌ **자동 재시도 중지** — 같은 작업을 이미 $max번 시도했어요. '
        '로그의 실제 오류 원인을 확인한 뒤 필요한 복구 경로를 선택하세요.',
      );
      return;
    }

    final bool dirtySourceBlocked =
        failureLogLooksLikeProjectInstallBlockedByDirtySource(logText);
    if (dirtySourceBlocked) {
      final String? dfProject = findDfDeployProjectNameForRoot(spec.projectRoot);
      if (dfProject != null) {
        final String home = Platform.environment['HOME'] ?? '';
        final String dfDeployBin = '$home/.local/bin/df-deploy';
        if (File(dfDeployBin).existsSync()) {
          final int next = prior + 1;
          _attemptsByLedgerKey[ledgerKey] = next;
          job.autoRetryCount = next;
          job.appendLine(
            '▌ **df-deploy 자동 우회** ($next/$max회) — release_source_guard로 중단되어 '
            '등록된 `df-deploy run $dfProject` 경로로 즉시 빌드·설치합니다.',
          );
          _inFlight.add(job.id);
          unawaited(() async {
            try {
              final bool ok = await launchDfDeployJob(
                title: 'df-deploy 자동 우회',
                dfProject: dfProject,
                projectRoot: spec.projectRoot,
                bundleId: spec.bundleId,
                deviceId: spec.deviceId,
                retrySpec: spec,
                reasonLabel: 'release_source_guard 우회',
              );
              if (ok) clearLedgerFor(spec);
            } finally {
              _inFlight.remove(job.id);
            }
          }());
          return;
        }
      }
    }

    final bool autoAiFix = await BuildRoutingPrefs.getAutoAiFixOnFailure();

    if (!autoAiFix && !bundleMismatchRepair && _shouldSkipAutoRetry(logText, spec)) {
      job.appendLine(
        '▌ **자동 재시도 안 함** — 이 오류는 같은 명령을 반복해도 '
        '거의 같아요. 로그·Android 설정을 고친 뒤 수동 **다시 시도**만 쓰세요.',
      );
      return;
    }

    final JobRetrySpec effective = _effectiveRetrySpec(spec, logText);
    final int next = prior + 1;
    _attemptsByLedgerKey[ledgerKey] = next;
    job.autoRetryCount = next;
    if (bundleMismatchRepair) _bundleMismatchRepairAttempted.add(repairKey);

    final int delaySec = (BuildRoutingPrefs.autoRetryDelaySeconds * next).clamp(
      10,
      120,
    );

    if (autoAiFix && !bundleMismatchRepair) {
      job.appendLine(
        '▌ **AI 자동 수정 및 재설치** ($next/$max회) — Only Chat이 오류를 자동 진단 및 수정한 뒤 '
        '설치를 재시도합니다.',
      );
    } else {
      job.appendLine(
        bundleMismatchRepair
            ? '▌ **자동 원인 복구** — install-only 캐시 앱의 번들 ID가 달라 '
                  '전체 빌드가 필요합니다. $delaySec초 후 앱 내 Xcode 빌드·설치를 1회 실행합니다.'
            : '▌ **자동 재시도** $next/$max — $delaySec초 후 '
                  '「${effective.buttonLabel}」 · ${effective.subtitleHint}',
      );
    }

    _inFlight.add(job.id);
    unawaited(() async {
      try {
        if (autoAiFix && !bundleMismatchRepair) {
          // AI fix mode: dispatch to Only Chat directly without waiting full plain delay
          await Future<void>.delayed(const Duration(seconds: 3));
          if (!JobRetryHub.hasHandler || !job.autoRetryAllowed || job.wasCancelled) {
            return;
          }

          await JobRepairAndRetry.run(
            job,
            openOnlyChatRepair: (JobRetrySpec retry, String projectRoot) async {
              await OnlyChatJobRepairWindowLauncher.openForJob(
                job,
                projectRoot: projectRoot,
                initialPrompt: OnlyChatFailureDiagnostic.buildRepairPrompt(job),
                retrySpec: retry,
              );
              job.appendLine(
                '✓ Only Chat AI 자동 수정 작업을 시작했습니다. 수정 완료 후 즉시 재빌드·설치됩니다 ($next/$max회).',
              );
            },
          );
        } else {
          // Plain auto retry
          await Future<void>.delayed(Duration(seconds: delaySec));
          if (!JobRetryHub.hasHandler ||
              !job.autoRetryAllowed ||
              job.wasCancelled) {
            if (bundleMismatchRepair) {
              _bundleMismatchRepairAttempted.remove(repairKey);
            }
            return;
          }
          await JobRetryHub.run(effective);
        }
      } catch (e, st) {
        debugPrint('JobAutoRetry: $e\n$st');
      } finally {
        _inFlight.remove(job.id);
      }
    }());
  }

  /// Call when a job succeeds to reset the ledger for that project.
  static void clearLedgerFor(JobRetrySpec spec) {
    final String key = _ledgerKey(spec);
    _attemptsByLedgerKey.remove(key);
    _bundleMismatchRepairAttempted.remove(spec.projectRoot);
  }

  static bool _shouldSkipAutoRetry(String logText, JobRetrySpec spec) {
    if (failureLogLooksLikeIosNoXcodeAccount(logText)) return true;
    if (spec.kind == JobRetryKind.androidApkExport) {
      if (failureLogLooksLikeAndroidApkGradleNotProduced(logText)) {
        return true;
      }
    }
    if (logText.contains('invalid config file path') ||
        logText.contains('Spec validations errors')) {
      return true;
    }
    if (failureLogLooksLikeTerminalScriptSedBroken(logText)) return true;
    if (logText.contains('Swift Compiler Error')) return true;
    if (failureLogLooksLikeIosDeviceInstallCodeSignature(logText) &&
        logText.contains('requires a development team')) {
      return true;
    }
    if (failureLogLooksLikeAndroidApkGradleNotProduced(logText)) {
      return true;
    }
    return false;
  }

  static JobRetrySpec _effectiveRetrySpec(JobRetrySpec spec, String logText) {
    if (spec.kind != JobRetryKind.terminalInstall) return spec;
    final TerminalBuildRecoveryAdvice advice =
        IosTerminalBuildOrchestrator.recoveryAdviceForLog(logText);
    if (!advice.suggestInAppRebuild) return spec;
    return JobRetrySpec(
      kind: JobRetryKind.iosReinstall,
      projectRoot: spec.projectRoot,
      bundleId: spec.bundleId,
      deviceId: spec.deviceId,
      deviceDisplayName: spec.deviceDisplayName,
      wirelessDeploy: spec.wirelessDeploy,
      siblingBundleSuffix: spec.siblingBundleSuffix,
      busyIosBundleId: spec.busyIosBundleId,
      productNameGuess: spec.productNameGuess,
      nativeIos: spec.nativeIos,
    );
  }
}
