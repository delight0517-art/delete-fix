import 'dart:async';

import 'jobs.dart';

/// Fires during `devicectl install` — kills the child if there is no output.
class IosInstallWatchdog {
  IosInstallWatchdog({
    required this.job,
    required this.stallSeconds,
    this.tickSeconds = 15,
  });

  final Job job;
  final int stallSeconds;
  final int tickSeconds;

  Timer? _timer;
  DateTime? _attemptStartedAt;
  bool _fired = false;

  bool get fired => _fired;

  void start() {
    stop();
    _fired = false;
    job.clearInstallDeployWatchdogKillFlag();
    _attemptStartedAt = DateTime.now();
    _timer = Timer.periodic(Duration(seconds: tickSeconds), (_) {
      _tick();
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void _tick() {
    if (job.wasCancelled || _fired) return;
    final DateTime? start = _attemptStartedAt;
    if (start == null) return;
    if (job.activeChildProcess == null) return;

    final Duration sinceStart = DateTime.now().difference(start);
    final DateTime? lastOut = job.lastChildOutputAt;
    final Duration sinceOutput =
        lastOut != null ? DateTime.now().difference(lastOut) : sinceStart;

    if (sinceStart.inSeconds < stallSeconds) return;
    if (sinceOutput.inSeconds < 20) return;

    _fired = true;
    job.markInstallDeployWatchdogKillFlag();
    final int? pid = job.activeChildProcess?.pid;
    job.appendLine(
      '▌ **자동 파일럿** (사용자 조작 없음): 배포·설치 ${sinceStart.inSeconds}초째 '
      '무응답 → 자식 프로세스에 SIGTERM 후 **다른 방법**으로 이어갑니다 '
      '(flutter·devicectl 등 공통).',
    );
    job.appendLine(
      '▌ [진단·무응답] 시작 후 ${sinceStart.inSeconds}s · '
      '마지막 자식 로그 ${sinceOutput.inSeconds}s 전 · stall임계=${stallSeconds}s · '
      'tick=${tickSeconds}s · pid=${pid ?? "—"} · SIGTERM 전송',
    );
    job.killActiveChildProcess();
    stop();
  }
}
