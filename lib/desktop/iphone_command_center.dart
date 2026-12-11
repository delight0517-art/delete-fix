import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'external_terminal_install_queue.dart';
import 'external_terminal_live_state.dart';
import 'job_retry.dart';
import 'jobs.dart';
import 'models.dart';

class IphoneCommandCenter extends StatelessWidget {
  const IphoneCommandCenter({
    super.key,
    required this.projects,
    required this.phoneAppCount,
    required this.scanning,
    required this.targetReady,
    required this.deviceName,
    required this.busyRoots,
    required this.onRescan,
  });

  final List<FlutterProject> projects;
  final int phoneAppCount;
  final bool scanning;
  final bool targetReady;
  final String? deviceName;
  final Set<String> busyRoots;
  final VoidCallback onRescan;

  @override
  Widget build(BuildContext context) {
    return _IphoneActivityPanel(
      projects: projects,
      phoneAppCount: phoneAppCount,
      scanning: scanning,
      targetReady: targetReady,
      deviceName: deviceName,
      busyRoots: busyRoots,
      onRescan: onRescan,
    );
  }
}

class IphoneActionHeader extends StatelessWidget {
  const IphoneActionHeader({
    super.key,
    required this.targetReady,
    required this.deviceName,
    required this.scanning,
    required this.onRescan,
  });

  final bool targetReady;
  final String? deviceName;
  final bool scanning;
  final VoidCallback onRescan;

  @override
  Widget build(BuildContext context) {
    final Color accent = targetReady
        ? Colors.indigo.shade700
        : Colors.red.shade700;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              targetReady ? Icons.phone_iphone_rounded : Icons.usb_off_rounded,
              color: accent,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  targetReady ? 'iPhone 빌드 준비됨' : 'iPhone 선택 필요',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    color: Colors.grey.shade900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  targetReady
                      ? '${deviceName ?? 'iPhone'} · Terminal 빌드·설치'
                      : 'USB 연결·신뢰·개발자 모드를 확인한 뒤 새로고침',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '기기·프로젝트 새로고침',
            onPressed: scanning ? null : onRescan,
            icon: scanning
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
    );
  }
}

class _IphoneActivityPanel extends StatelessWidget {
  const _IphoneActivityPanel({
    required this.projects,
    required this.phoneAppCount,
    required this.scanning,
    required this.targetReady,
    required this.deviceName,
    required this.busyRoots,
    required this.onRescan,
  });

  final List<FlutterProject> projects;
  final int phoneAppCount;
  final bool scanning;
  final bool targetReady;
  final String? deviceName;
  final Set<String> busyRoots;
  final VoidCallback onRescan;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        JobController.instance,
        ExternalTerminalLiveState.instance,
        ExternalTerminalInstallQueue.instance,
      ]),
      builder: (BuildContext context, Widget? _) {
        final _IphoneActivitySnapshot s = _IphoneActivitySnapshot.resolve();
        final Color accent = _statusColor(s.status);
        return Container(
          constraints: const BoxConstraints(minHeight: 420),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    Icons.phone_iphone_rounded,
                    color: Colors.indigo.shade700,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '지금 설치 중인 것',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: Colors.grey.shade900,
                      ),
                    ),
                  ),
                  _StatusPill(label: s.statusLabel, color: accent),
                ],
              ),
              const SizedBox(height: 12),
              _ActiveBuildCard(
                snapshot: s,
                accent: accent,
                targetReady: targetReady,
                deviceName: deviceName,
                onRescan: onRescan,
              ),
              const SizedBox(height: 12),
              _IphoneStatsStrip(
                projects: projects.length,
                phoneApps: phoneAppCount,
                running: JobController.instance.runningCount,
                queued: ExternalTerminalInstallQueue.instance.pendingCount,
                busy: busyRoots.length,
              ),
              const SizedBox(height: 12),
              SizedBox(height: 230, child: _TerminalTail(snapshot: s)),
            ],
          ),
        );
      },
    );
  }

  static Color _statusColor(JobStatus? status) {
    switch (status) {
      case JobStatus.success:
        return Colors.green.shade700;
      case JobStatus.failed:
        return Colors.red.shade700;
      case JobStatus.cancelled:
        return Colors.grey.shade700;
      case JobStatus.running:
      case null:
        return Colors.indigo.shade700;
    }
  }
}

class _ActiveBuildCard extends StatelessWidget {
  const _ActiveBuildCard({
    required this.snapshot,
    required this.accent,
    required this.targetReady,
    required this.deviceName,
    required this.onRescan,
  });

  final _IphoneActivitySnapshot snapshot;
  final Color accent;
  final bool targetReady;
  final String? deviceName;
  final VoidCallback onRescan;

  @override
  Widget build(BuildContext context) {
    final bool hasJob = snapshot.hasActivity;
    final int progress = snapshot.progressPercent;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  hasJob ? Icons.terminal_rounded : Icons.touch_app_rounded,
                  color: accent,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      hasJob ? snapshot.title : '프로젝트를 고르면 여기에 바로 따라붙어요',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: Colors.grey.shade900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      hasJob
                          ? snapshot.subtitle
                          : targetReady
                          ? '${deviceName ?? 'iPhone'}에 설치할 프로젝트를 왼쪽 패널에서 선택하세요.'
                          : 'iPhone 연결이 준비되면 왼쪽 패널 빌드 버튼이 활성화됩니다.',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.3,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              minHeight: 10,
              // An indeterminate bar animates continuously while the panel
              // says "대기". Keep the idle state visually empty and reserve
              // progress updates for real jobs.
              value: hasJob ? progress / 100 : 0,
              backgroundColor: Colors.white,
              color: accent,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  snapshot.phase,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Colors.grey.shade800,
                  ),
                ),
              ),
              Text(
                hasJob ? '$progress%' : '대기',
                style: TextStyle(fontWeight: FontWeight.w900, color: accent),
              ),
            ],
          ),
          if (snapshot.metaLine.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              snapshot.metaLine,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
            ),
          ],
          if (snapshot.failedJob != null || !targetReady) ...<Widget>[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                if (snapshot.failedJob != null)
                  FilledButton.icon(
                    onPressed: snapshot.failedJob!.canRetry
                        ? () => unawaited(
                            JobRetryHub.run(snapshot.failedJob!.retrySpec!),
                          )
                        : null,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('실패한 작업 다시 시도'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.red.shade700,
                      foregroundColor: Colors.white,
                    ),
                  ),
                if (!targetReady)
                  OutlinedButton.icon(
                    onPressed: onRescan,
                    icon: const Icon(Icons.usb_rounded, size: 18),
                    label: const Text('iPhone 다시 확인'),
                  ),
                if (snapshot.tail.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: snapshot.tail.join('\n')),
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('현재 로그 tail 복사됨')),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('로그 복사'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _TerminalTail extends StatelessWidget {
  const _TerminalTail({required this.snapshot});

  final _IphoneActivitySnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final List<String> tail = snapshot.tail;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF101318),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.black.withValues(alpha: 0.08)),
      ),
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 10, 7),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.terminal_rounded,
                  color: Colors.white70,
                  size: 17,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    snapshot.logPath ?? '통합 Terminal 콘솔',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 11,
                      fontFamily: 'Menlo',
                    ),
                  ),
                ),
                if (snapshot.lastLineAt != null)
                  Text(
                    _ago(snapshot.lastLineAt!),
                    style: const TextStyle(color: Colors.white54, fontSize: 11),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
          Expanded(
            child: tail.isEmpty
                ? Center(
                    child: Text(
                      'Terminal 빌드·설치 로그가 여기로 모입니다.',
                      style: TextStyle(color: Colors.grey.shade500),
                    ),
                  )
                : ListView.builder(
                    reverse: true,
                    padding: const EdgeInsets.all(12),
                    itemCount: tail.length,
                    itemBuilder: (BuildContext context, int i) {
                      final String line = tail[tail.length - 1 - i];
                      return Text(
                        line,
                        style: const TextStyle(
                          color: Color(0xFFE7EDF7),
                          fontSize: 11,
                          height: 1.35,
                          fontFamily: 'Menlo',
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  static String _ago(DateTime t) {
    final int sec = DateTime.now().difference(t).inSeconds;
    if (sec < 5) return '방금 출력';
    if (sec < 60) return '${sec}s 전';
    final int min = sec ~/ 60;
    if (min < 60) return '${min}m 전';
    return '${min ~/ 60}h 전';
  }
}

class _IphoneStatsStrip extends StatelessWidget {
  const _IphoneStatsStrip({
    required this.projects,
    required this.phoneApps,
    required this.running,
    required this.queued,
    required this.busy,
  });

  final int projects;
  final int phoneApps;
  final int running;
  final int queued;
  final int busy;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: _StatTile(label: '프로젝트', value: '$projects'),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatTile(label: '폰 매칭', value: '$phoneApps'),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatTile(label: '진행', value: '$running'),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatTile(label: '대기', value: '$queued'),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatTile(label: '잠금', value: '$busy'),
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        children: <Widget>[
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w900,
              color: Colors.grey.shade900,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w900,
          color: color,
        ),
      ),
    );
  }
}

class _IphoneActivitySnapshot {
  const _IphoneActivitySnapshot({
    required this.title,
    required this.subtitle,
    required this.phase,
    required this.progressPercent,
    required this.status,
    required this.statusLabel,
    required this.tail,
    required this.metaLine,
    this.logPath,
    this.lastLineAt,
    this.failedJob,
  });

  final String title;
  final String subtitle;
  final String phase;
  final int progressPercent;
  final JobStatus? status;
  final String statusLabel;
  final List<String> tail;
  final String metaLine;
  final String? logPath;
  final DateTime? lastLineAt;
  final Job? failedJob;

  bool get hasActivity => status != null;

  static _IphoneActivitySnapshot resolve() {
    final List<Job> jobs = JobController.instance.jobs;
    Job? active = jobs.cast<Job?>().firstWhere(
      (Job? j) => j != null && j.isRunning && _looksIphoneRelated(j),
      orElse: () => null,
    );
    active ??= jobs.cast<Job?>().firstWhere(
      (Job? j) => j != null && j.isRunning,
      orElse: () => null,
    );

    final Job? failed = jobs.cast<Job?>().firstWhere(
      (Job? j) =>
          j != null && j.status == JobStatus.failed && _looksIphoneRelated(j),
      orElse: () => null,
    );

    if (active != null) {
      return _fromJob(active);
    }

    final ExternalTerminalLiveState live = ExternalTerminalLiveState.instance;
    if (live.active || live.tail.isNotEmpty) {
      return _fromTerminalLive(live, failed);
    }

    if (failed != null) {
      return _fromJob(failed);
    }

    return const _IphoneActivitySnapshot(
      title: '대기 중',
      subtitle: '',
      phase: '왼쪽 패널에서 프로젝트를 선택해 Terminal 빌드·설치를 시작하세요.',
      progressPercent: 0,
      status: null,
      statusLabel: '대기',
      tail: <String>[],
      metaLine: '',
    );
  }

  static _IphoneActivitySnapshot _fromJob(Job j) {
    final int progress = _progressForJob(j);
    final String phase =
        j.currentPhase ??
        (j.externalTerminalActive
            ? j.externalTerminalPhase
            : _statusLabel(j.status));
    return _IphoneActivitySnapshot(
      title: j.subtitle.isEmpty ? j.title : j.subtitle,
      subtitle: j.title,
      phase: phase,
      progressPercent: progress,
      status: j.status,
      statusLabel: _statusLabel(j.status),
      tail: j.log.length <= 120
          ? List<String>.from(j.log)
          : j.log.sublist(j.log.length - 120),
      metaLine: _jobMeta(j),
      lastLineAt: j.lastLineAt,
      failedJob: j.status == JobStatus.failed ? j : null,
    );
  }

  static _IphoneActivitySnapshot _fromTerminalLive(
    ExternalTerminalLiveState live,
    Job? failed,
  ) {
    final int progress = _progressForTerminalLive(live);
    return _IphoneActivitySnapshot(
      title: live.projectLabel ?? 'Terminal 빌드',
      subtitle: '앱 안으로 미러링 중',
      phase: live.phase,
      progressPercent: progress,
      status: live.active ? JobStatus.running : failed?.status,
      statusLabel: live.active ? '진행 중' : '최근 로그',
      tail: live.tail.length <= 120
          ? List<String>.from(live.tail)
          : live.tail.sublist(live.tail.length - 120),
      metaLine: live.active
          ? '별도 Terminal 로그를 Delete Fix가 따라 읽고 있습니다.'
          : '최근 Terminal 로그입니다.',
      logPath: live.logPath,
      lastLineAt: live.lastLineAt,
      failedJob: failed,
    );
  }

  static int _progressForTerminalLive(ExternalTerminalLiveState live) {
    final int parsed = live.donePercent.clamp(0, 100);
    if (parsed > 0) return parsed;
    final String phase = live.phase;
    if (phase.contains('완료')) return 100;
    if (phase.contains('실행')) return 95;
    if (phase.contains('설치')) return 86;
    if (phase.contains('빌드 완료')) return 78;
    if (phase.contains('Xcode') || phase.contains('컴파일')) return 52;
    if (phase.contains('Flutter')) return 28;
    if (live.active) return 8;
    return 0;
  }

  static bool _looksIphoneRelated(Job j) {
    final String t = '${j.title} ${j.subtitle}'.toLowerCase();
    return t.contains('iphone') ||
        t.contains('ios') ||
        t.contains('terminal') ||
        t.contains('설치') ||
        t.contains('재설치');
  }

  static int _progressForJob(Job j) {
    if (j.status == JobStatus.success) return 100;
    if (j.status == JobStatus.failed || j.status == JobStatus.cancelled) {
      return j.terminalDonePercent > 0 ? j.terminalDonePercent : 100;
    }
    if (j.terminalDonePercent > 0) return j.terminalDonePercent;
    final String? phase = j.currentPhase;
    if (phase == null) return 8;
    if (phase.contains('의존성') || phase.contains('Pods')) return 18;
    if (phase.contains('Flutter')) return 28;
    if (phase.contains('Xcode') || phase.contains('컴파일')) return 52;
    if (phase.contains('링크')) return 70;
    if (phase.contains('설치')) return 86;
    if (phase.contains('실행')) return 95;
    return 35;
  }

  static String _statusLabel(JobStatus status) {
    switch (status) {
      case JobStatus.running:
        return '진행 중';
      case JobStatus.success:
        return '완료';
      case JobStatus.failed:
        return '실패';
      case JobStatus.cancelled:
        return '취소됨';
    }
  }

  static String _jobMeta(Job j) {
    final List<String> parts = <String>[];
    parts.add('로그 ${j.linesSeen}줄');
    if (j.lastLineAt != null) {
      final int sec = DateTime.now().difference(j.lastLineAt!).inSeconds;
      parts.add(sec < 60 ? '마지막 출력 ${sec}s 전' : '마지막 출력 ${sec ~/ 60}m 전');
    }
    if (j.externalTerminalActive) parts.add('외부 Terminal 미러링');
    if (j.installQueueWait) parts.add('대기열');
    if (j.liveProbeSummary != null) parts.add(j.liveProbeSummary!);
    return parts.join(' · ');
  }
}
