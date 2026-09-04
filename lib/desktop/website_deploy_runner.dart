import 'dart:async';

import 'deploy_track_store.dart';
import 'external_terminal_website_runner.dart';
import 'jobs.dart';
import 'terminal_ram_gate.dart';
import 'website_deploy_prefs.dart';
import 'website_dev_browser_launcher.dart';
import 'website_project.dart';

/// Runs a website dev command in Terminal (Update all apps queue).
class WebsiteDeployRunner {
  WebsiteDeployRunner._();

  static Future<bool> runDevInTerminal({
    required String projectRoot,
    String? devCommand,
    Job? attachJob,
    bool deployBatchQueue = false,
  }) async {
    final Job job = attachJob ??
        JobController.instance.add(
          title: 'Website dev',
          subtitle: projectRoot.split('/').where((String s) => s.isNotEmpty).last,
        );
    job.bindProjectRoot(projectRoot);

    final String cmd =
        devCommand ?? await WebsiteDeployPrefs.devCommandFor(projectRoot);
    final String local =
        await readPackageJsonVersionLabel(projectRoot) ?? '?';

    await TerminalRamGate.waitBeforeTerminalLaunch(
      job,
      deployBatchQueue: deployBatchQueue,
    );
    if (job.wasCancelled) return false;

    final ext = await ExternalTerminalWebsiteRunner.launch(
      projectRoot: projectRoot,
      devCommand: cmd,
      log: job.appendLine,
    );

    if (ext == null) {
      if (job.isRunning) job.finishFailed();
      return false;
    }

    job.appendLine(
      '▌ Terminal에서 `$cmd` 실행 중 — dev 서버는 창을 닫을 때까지 유지됩니다.',
    );
    job.appendLine('▌ 로그: ${ext.logPath}');
    job.appendLine(
      '▌ localhost 주소가 로그에 나오면 **브라우저를 자동으로 엽니다** '
      '(Chrome → Firefox → Safari → 기본 순). '
      '작업 서랍 상단 「브라우저 열기」로 언제든 다시 시도할 수 있어요.',
    );

    await DeployTrackStore.instance.recordDeploy(
      projectRoot: projectRoot,
      platform: DeployPlatform.website,
      localVersionLabel: local,
      success: true,
      routeLabel: 'terminal_dev',
    );

    if (job.isRunning) job.finishSuccess();

    unawaited(
      pollLogAndOpenBrowserOnce(
        logPath: ext.logPath,
        onLogLine: job.appendLine,
      ),
    );
    return true;
  }
}
