import 'dart:async';

import 'package:flutter/foundation.dart';

import 'build_routing_prefs.dart';
import 'failure_patterns.dart';
import 'ios_terminal_build_orchestrator.dart';
import 'job_retry.dart';
import 'jobs.dart';

/// When a job fails, optionally re-run the same pipeline without the user
/// pressing **다시 시도**.
class JobAutoRetry {
  JobAutoRetry._();

  static final Set<String> _inFlight = <String>{};

  /// Per project+kind attempt count (survives new [Job] instances).
  static final Map<String, int> _attemptsByLedgerKey = <String, int>{};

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
    final int prior = _attemptsByLedgerKey[ledgerKey] ?? 0;

    if (prior >= max) {
      job.appendLine(
        '▌ **자동 재시도 중지** — 같은 작업을 이미 $max번 시도했어요. '
        '같은 Gradle/APK 오류면 설정을 고친 뒤 **다시 시도** 버튼만 누르세요.',
      );
      return;
    }

    final String logText = job.log.join('\n');
    if (_shouldSkipAutoRetry(logText, spec)) {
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

    final int delaySec =
        (BuildRoutingPrefs.autoRetryDelaySeconds * next).clamp(10, 120);
    job.appendLine(
      '▌ **자동 재시도** $next/$max (마지막) — ${delaySec}초 후 '
      '「${effective.buttonLabel}」 · ${effective.subtitleHint}',
    );

    _inFlight.add(job.id);
    unawaited(() async {
      try {
        await Future<void>.delayed(Duration(seconds: delaySec));
        if (!JobRetryHub.hasHandler || !job.autoRetryAllowed || job.wasCancelled) return;
        await JobRetryHub.run(effective);
      } catch (e, st) {
        debugPrint('JobAutoRetry: $e\n$st');
      } finally {
        _inFlight.remove(job.id);
      }
    }());
  }

  /// Call when a job succeeds to reset the ledger for that project.
  static void clearLedgerFor(JobRetrySpec spec) {
    _attemptsByLedgerKey.remove(_ledgerKey(spec));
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
    );
  }
}
