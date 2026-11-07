import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/ai_chat_screen.dart';
import 'agent_live_context.dart';
import 'developer_problem_guide_panel.dart';
import 'job_log_paths.dart';
import 'job_repair_and_retry.dart';
import 'job_retry.dart';
import 'jobs.dart';
import 'only_chat_job_repair_launcher.dart';
import 'only_chat_failure_diagnostic.dart';
import 'silent_log.dart';
import 'terminal_job_commands.dart';
import 'terminal_build_log_diagnosis.dart';
import 'terminal_log_timestamps.dart';
import 'verified_clipboard.dart';
import 'website_dev_browser_launcher.dart';

/// Floating bottom drawer that shows the live log of all jobs.
class JobDrawer extends StatefulWidget {
  const JobDrawer({super.key, required this.expanded, required this.onToggle});

  final bool expanded;
  final VoidCallback onToggle;

  @override
  State<JobDrawer> createState() => _JobDrawerState();
}

class _JobDrawerState extends State<JobDrawer> {
  Job? _selected;

  static const double _minExpandedTotal = 260;
  static const double _defaultExpandedTotal = 360;
  double _expandedTotalHeight = _defaultExpandedTotal;

  @override
  void initState() {
    super.initState();
    unawaited(_loadHeight());
  }

  Future<void> _loadHeight() async {
    try {
      final SharedPreferences sp = await SharedPreferences.getInstance();
      final double? v = sp.getDouble('job_drawer_expanded_height_v1');
      if (v != null && v >= _minExpandedTotal && v <= 2000 && mounted) {
        setState(() => _expandedTotalHeight = v);
      }
    } catch (_) {}
  }

  Future<void> _saveHeight() async {
    try {
      final SharedPreferences sp = await SharedPreferences.getInstance();
      await sp.setDouble('job_drawer_expanded_height_v1', _expandedTotalHeight);
    } catch (_) {}
  }

  double _maxTotal(BuildContext context) {
    final double screenH = MediaQuery.sizeOf(context).height;
    return (screenH * 0.92).clamp(_minExpandedTotal, 1400);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: JobController.instance,
      builder: (BuildContext _, _) {
        final jobs = JobController.instance.jobs;
        if (jobs.isEmpty) return const SizedBox.shrink();
        final selected = _selected != null && jobs.contains(_selected)
            ? _selected!
            : jobs.first;
        final double maxTotal = _maxTotal(context);
        final double totalH = widget.expanded
            ? _expandedTotalHeight.clamp(_minExpandedTotal, maxTotal)
            : 56;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          height: totalH,
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Colors.lightBlue.shade100)),
            boxShadow: const <BoxShadow>[
              BoxShadow(
                color: Color(0x14000000),
                blurRadius: 8,
                offset: Offset(0, -2),
              ),
            ],
          ),
          child: Column(
            children: <Widget>[
              if (widget.expanded)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragUpdate: (DragUpdateDetails d) {
                    setState(() {
                      _expandedTotalHeight = (_expandedTotalHeight - d.delta.dy)
                          .clamp(_minExpandedTotal, maxTotal);
                    });
                  },
                  onVerticalDragEnd: (_) => unawaited(_saveHeight()),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeUpDown,
                    child: Container(
                      height: 12,
                      width: double.infinity,
                      alignment: Alignment.center,
                      color: Colors.lightBlue.shade50,
                      child: Container(
                        width: 48,
                        height: 5,
                        decoration: BoxDecoration(
                          color: Colors.lightBlue.shade300,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                  ),
                ),
              _Header(
                jobs: jobs,
                expanded: widget.expanded,
                onToggle: widget.onToggle,
                onClear: JobController.instance.runningCount > 0
                    ? null
                    : () {
                        JobController.instance.clearFinished();
                        setState(() => _selected = null);
                      },
              ),
              if (widget.expanded)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 2,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(
                          '로그 높이',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Colors.blueGrey.shade700,
                          ),
                        ),
                        _HeightChip(
                          label: '기본',
                          selected: (_expandedTotalHeight - 360).abs() < 25,
                          onTap: () {
                            setState(() => _expandedTotalHeight = 360);
                            unawaited(_saveHeight());
                          },
                        ),
                        _HeightChip(
                          label: '반',
                          onTap: () {
                            setState(
                              () => _expandedTotalHeight = (maxTotal * 0.45)
                                  .clamp(_minExpandedTotal, maxTotal),
                            );
                            unawaited(_saveHeight());
                          },
                        ),
                        _HeightChip(
                          label: '큼',
                          onTap: () {
                            setState(
                              () => _expandedTotalHeight = (maxTotal * 0.62)
                                  .clamp(_minExpandedTotal, maxTotal),
                            );
                            unawaited(_saveHeight());
                          },
                        ),
                        _HeightChip(
                          label: '거의 전체',
                          onTap: () {
                            setState(() => _expandedTotalHeight = maxTotal);
                            unawaited(_saveHeight());
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              if (widget.expanded)
                Expanded(
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 240,
                        child: _JobsList(
                          jobs: jobs,
                          selectedId: selected.id,
                          onSelect: (Job j) => setState(() => _selected = j),
                        ),
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(child: _LogView(job: selected)),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _HeightChip extends StatelessWidget {
  const _HeightChip({
    required this.label,
    required this.onTap,
    this.selected = false,
  });
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? Colors.lightBlue.shade100 : Colors.grey.shade100,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Colors.blueGrey.shade800,
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.jobs,
    required this.expanded,
    required this.onToggle,
    required this.onClear,
  });
  final List<Job> jobs;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final running = jobs.where((Job j) => j.isRunning).length;
    final failed = jobs.where((Job j) => j.status == JobStatus.failed).length;
    final cancelled = jobs
        .where((Job j) => j.status == JobStatus.cancelled)
        .length;
    final success = jobs.where((Job j) => j.status == JobStatus.success).length;
    // Pick one running job (newest) to surface its phase in the header so
    // the user gets a "what is it doing right now" cue even before they
    // expand the drawer.
    final Job? activeJob = running == 0
        ? null
        : jobs.firstWhere((Job j) => j.isRunning);
    final String? activePhase = activeJob?.currentPhase;
    return InkWell(
      onTap: onToggle,
      child: Container(
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: <Widget>[
            if (running > 0)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.lightBlue.shade700,
                ),
              )
            else if (failed > 0 || cancelled > 0)
              Icon(
                cancelled > 0 && failed == 0
                    ? Icons.cancel_rounded
                    : Icons.error_outline_rounded,
                color: Colors.red.shade700,
              )
            else
              Icon(
                Icons.check_circle_outline_rounded,
                color: Colors.green.shade700,
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Text(
                    running > 0
                        ? '진행 중 $running건'
                        : _finishedSummary(
                            failed: failed,
                            cancelled: cancelled,
                            success: success,
                          ),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (activeJob != null)
                    Text(
                      activePhase != null
                          ? '${activeJob.title} · $activePhase · '
                                '경과 ${_fmtElapsed(activeJob.startedAt)} · '
                                '${_fmtCount(activeJob.linesSeen)}줄'
                          : '${activeJob.title} · '
                                '경과 ${_fmtElapsed(activeJob.startedAt)} · '
                                '${_fmtCount(activeJob.linesSeen)}줄',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.lightBlue.shade800,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            if (onClear != null)
              TextButton.icon(
                onPressed: onClear,
                icon: const Icon(Icons.clear_all_rounded, size: 18),
                label: const Text('완료 항목 지우기'),
              ),
            const SizedBox(width: 8),
            Icon(
              expanded ? Icons.expand_more_rounded : Icons.expand_less_rounded,
            ),
          ],
        ),
      ),
    );
  }
}

class _JobsList extends StatelessWidget {
  const _JobsList({
    required this.jobs,
    required this.selectedId,
    required this.onSelect,
  });
  final List<Job> jobs;
  final String selectedId;
  final ValueChanged<Job> onSelect;

  /// Returns "#N" suffix when multiple jobs share the same list title.
  /// N counts from 1 (oldest = #1) so the user can tell runs apart.
  String _seqSuffix(int index) {
    final String baseTitle = _jobListTitle(jobs[index]);
    int seq = 0;
    for (int k = 0; k <= index; k++) {
      if (_jobListTitle(jobs[k]) == baseTitle) seq++;
    }
    // Only show suffix when there are duplicates in the list.
    final int total = jobs
        .where((Job j) => _jobListTitle(j) == baseTitle)
        .length;
    if (total <= 1) return '';
    return ' #$seq';
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: jobs.length,
      itemBuilder: (BuildContext _, int i) {
        final j = jobs[i];
        final isSelected = j.id == selectedId;
        final _StatusVisual v = _statusVisualFor(j);
        final bool hasIdentityLine = _jobIdentityLine(j).isNotEmpty;
        final String seqSuffix = _seqSuffix(i);
        return Material(
          color: isSelected ? Colors.lightBlue.shade50 : Colors.transparent,
          child: ListTile(
            dense: true,
            isThreeLine: j.isRunning || hasIdentityLine,
            leading: j.status == JobStatus.running
                ? (j.installQueueWait
                      ? Icon(
                          Icons.hourglass_top_rounded,
                          color: Colors.amber.shade800,
                          size: 22,
                        )
                      : j.externalTerminalActive
                      ? Icon(
                          Icons.terminal_rounded,
                          color: Colors.deepPurple.shade700,
                          size: 22,
                        )
                      : SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: v.color,
                          ),
                        ))
                : Icon(v.icon, color: v.color, size: 22),
            title: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _jobListTitle(j),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: j.installQueueWait ? Colors.amber.shade900 : null,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (seqSuffix.isNotEmpty)
                  Text(
                    seqSuffix,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: isSelected
                          ? Colors.lightBlue.shade700
                          : Colors.blueGrey.shade400,
                    ),
                  ),
              ],
            ),
            subtitle: j.isRunning
                ? _RunningSubtitle(job: j)
                : _FinishedSubtitle(job: j, visual: v),
            trailing: j.isRunning
                ? IconButton(
                    tooltip: j.installQueueWait
                        ? (j.title.contains('Terminal')
                              ? '대기열에서 빼기 (앞 Terminal이 끝나면 다음이 시작됨)'
                              : '대기 취소 (다른 설치가 끝날 때까지 대기 중)')
                        : j.externalTerminalActive
                        ? '작업 창 연결 해제 (Terminal 빌드는 계속)'
                        : '작업 취소',
                    iconSize: 20,
                    color: j.installQueueWait
                        ? Colors.amber.shade800
                        : Colors.red.shade700,
                    onPressed: j.cancel,
                    icon: Icon(
                      j.installQueueWait
                          ? Icons.pause_circle_filled_rounded
                          : Icons.stop_circle_outlined,
                    ),
                  )
                : j.canRetry
                ? IconButton(
                    tooltip: j.retrySpec!.buttonLabel,
                    iconSize: 18,
                    color: Colors.blueGrey.shade400,
                    onPressed: () {
                      onSelect(j);
                      unawaited(JobRetryHub.run(j.retrySpec!));
                    },
                    icon: const Icon(Icons.refresh_rounded),
                  )
                : null,
            onTap: () => onSelect(j),
          ),
        );
      },
    );
  }
}

/// Subtitle for a *running* job — shows the detected build phase, total
/// lines, last-activity timer, and a yellow "혹시 멈춤?" hint when there
/// hasn't been any output for >10s. This is the answer to "log keeps
/// repeating, is it stuck?".
class _RunningSubtitle extends StatefulWidget {
  const _RunningSubtitle({required this.job});
  final Job job;

  @override
  State<_RunningSubtitle> createState() => _RunningSubtitleState();
}

class _RunningSubtitleState extends State<_RunningSubtitle>
    with WidgetsBindingObserver {
  Timer? _tick;
  bool _appIsResumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final AppLifecycleState? state = WidgetsBinding.instance.lifecycleState;
    _appIsResumed = state == null || state == AppLifecycleState.resumed;
    _syncTick();
  }

  void _syncTick() {
    if (!_appIsResumed) {
      _tick?.cancel();
      _tick = null;
      return;
    }
    // The subtitle displays whole seconds, so a one-second cadence is enough.
    _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bool resumed = state == AppLifecycleState.resumed;
    if (_appIsResumed == resumed) return;
    _appIsResumed = resumed;
    _syncTick();
    // Recompute the elapsed label immediately on return to the app.
    if (resumed && mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Job j = widget.job;
    final String? phase = j.currentPhase;
    final String identityLine = _jobIdentityLine(j);
    final DateTime? lastChild = j.lastChildOutputAt ?? j.lastLineAt;
    final Duration sinceLast = lastChild == null
        ? Duration.zero
        : DateTime.now().difference(lastChild);
    final bool stalled =
        !j.buildLooksAlive && lastChild != null && sinceLast.inSeconds > 90;
    final String quietLabel = lastChild == null
        ? '출력 없음'
        : sinceLast.inSeconds < 2
        ? '방금 출력'
        : sinceLast.inSeconds < 60
        ? '${sinceLast.inSeconds}초 전 출력'
        : '${sinceLast.inMinutes}분 전 출력';
    final String? probe = j.liveProbeSummary;
    final bool terminalLive = j.externalTerminalActive && !j.installQueueWait;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (terminalLive) ...<Widget>[
          _TerminalRunningStrip(
            phase: j.externalTerminalPhase,
            donePercent: j.terminalDonePercent,
            remainingPercent: j.terminalRemainingPercent,
            label: j.terminalProgressLabel,
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              minHeight: 4,
              value: j.terminalDonePercent > 0
                  ? j.terminalDonePercent / 100.0
                  : null,
              backgroundColor: Colors.deepPurple.shade50,
              color: Colors.deepPurple.shade400,
            ),
          ),
          const SizedBox(height: 4),
        ],
        if (j.installQueueWait) ...<Widget>[
          Text(
            j.title.contains('Terminal') || j.title.contains('Android APK')
                ? 'Terminal 대기열 — 앞 작업이 끝나면 자동 시작 (⏸ 오류 아님)'
                : '다른 iPhone 설치 대기 중 (⏸ 일시정지·멈춤 아님)',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: Colors.amber.shade900,
            ),
          ),
          const SizedBox(height: 2),
        ],
        Text(
          j.subtitle,
          style: const TextStyle(fontSize: 11),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (identityLine.isNotEmpty) ...<Widget>[
          const SizedBox(height: 2),
          Text(
            identityLine,
            style: TextStyle(
              fontSize: 10,
              color: Colors.blueGrey.shade700,
              fontWeight: FontWeight.w700,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
        const SizedBox(height: 2),
        Wrap(
          spacing: 4,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            if (phase != null)
              _MiniChip(
                label: phase,
                color: Colors.lightBlue.shade50,
                textColor: Colors.lightBlue.shade900,
              ),
            _MiniChip(
              label: '${_fmtCount(j.linesSeen)}줄',
              color: Colors.grey.shade100,
              textColor: Colors.grey.shade800,
            ),
            if (j.staleFileWarningCount > 0)
              _MiniChip(
                label: '캐시정리 ${j.staleFileWarningCount}',
                color: Colors.amber.shade50,
                textColor: Colors.amber.shade900,
              ),
            _MiniChip(
              label: quietLabel,
              color: stalled ? Colors.amber.shade100 : Colors.grey.shade100,
              textColor: stalled ? Colors.amber.shade900 : Colors.grey.shade700,
            ),
            if (probe != null && probe.isNotEmpty)
              _MiniChip(
                label: j.buildLooksAlive ? '진행 $probe' : probe,
                color: j.buildLooksAlive
                    ? Colors.green.shade50
                    : Colors.amber.shade50,
                textColor: j.buildLooksAlive
                    ? Colors.green.shade900
                    : Colors.amber.shade900,
              ),
            if (stalled)
              _MiniChip(
                label: '멈춘 것 같음 — 취소 후 다시 시도',
                color: Colors.amber.shade100,
                textColor: Colors.amber.shade900,
              ),
            if (!stalled && j.buildLooksAlive && sinceLast.inSeconds > 25)
              _MiniChip(
                label: '조용하지만 컴파일 중',
                color: Colors.green.shade50,
                textColor: Colors.green.shade900,
              ),
          ],
        ),
      ],
    );
  }
}

class _FinishedSubtitle extends StatelessWidget {
  const _FinishedSubtitle({required this.job, required this.visual});
  final Job job;
  final _StatusVisual visual;

  @override
  Widget build(BuildContext context) {
    final Duration? took = job.finishedAt?.difference(job.startedAt);
    final String tookLabel = took == null
        ? ''
        : ' · ${took.inSeconds < 60 ? '${took.inSeconds}초' : '${took.inMinutes}분 ${took.inSeconds % 60}초'} 걸림';
    final String identityLine = _jobIdentityLine(job);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          '${visual.label}$tookLabel · ${job.subtitle}',
          style: TextStyle(
            fontSize: 11,
            color: visual.color,
            fontWeight: FontWeight.w600,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (identityLine.isNotEmpty)
          Text(
            identityLine,
            style: TextStyle(
              fontSize: 10,
              color: Colors.blueGrey.shade700,
              fontWeight: FontWeight.w700,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
  }
}

class _SelectedJobIdentityBar extends StatelessWidget {
  const _SelectedJobIdentityBar({required this.job});
  final Job job;

  @override
  Widget build(BuildContext context) {
    final _StatusVisual visual = _statusVisualFor(job);
    final bool terminalLike = _jobLooksTerminalLike(job);
    final String app = _jobAppLabel(job);
    final String project = _jobProjectLabel(job);
    final String? device = _jobDeviceLabel(job);
    final String? bundle = _jobBundleLabel(job);
    final String? phase =
        job.currentPhase ??
        (job.externalTerminalActive ? job.externalTerminalPhase : null);
    final Color accent = terminalLike
        ? Colors.deepPurple.shade700
        : (job.isRunning ? Colors.lightBlue.shade700 : visual.color);
    final Color bg = terminalLike
        ? Colors.deepPurple.shade50
        : (job.status == JobStatus.success
              ? Colors.green.shade50
              : job.status == JobStatus.failed ||
                    job.status == JobStatus.cancelled
              ? Colors.red.shade50
              : Colors.lightBlue.shade50);
    final List<Widget> chips = <Widget>[
      _IdentityChip(
        icon: Icons.apps_rounded,
        label: app,
        color: Colors.deepPurple.shade900,
        background: Colors.white,
      ),
      if (project != app)
        _IdentityChip(
          icon: Icons.folder_open_rounded,
          label: project,
          color: Colors.blueGrey.shade800,
          background: Colors.white,
        ),
      if (device != null)
        _IdentityChip(
          icon: Icons.phone_iphone_rounded,
          label: device,
          color: Colors.indigo.shade900,
          background: Colors.indigo.shade50,
        ),
      if (bundle != null)
        _IdentityChip(
          icon: Icons.badge_outlined,
          label: bundle,
          color: Colors.teal.shade900,
          background: Colors.teal.shade50,
        ),
      if (phase != null && phase.isNotEmpty)
        _IdentityChip(
          icon: Icons.playlist_play_rounded,
          label: phase,
          color: Colors.orange.shade900,
          background: Colors.orange.shade50,
        ),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 8),
      decoration: BoxDecoration(
        color: bg,
        border: Border(
          bottom: BorderSide(color: accent.withValues(alpha: 0.22)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: accent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              terminalLike ? Icons.terminal_rounded : visual.icon,
              color: Colors.white,
              size: 19,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      terminalLike ? '설치/빌드한 앱' : '작업 대상 앱',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: accent,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        job.isRunning
                            ? '${_jobListTitle(job)} · ${_fmtElapsed(job.startedAt)} 경과'
                            : '${visual.label} · ${_jobListTitle(job)}',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.blueGrey.shade700,
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: chips,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _IdentityChip extends StatelessWidget {
  const _IdentityChip({
    required this.icon,
    required this.label,
    required this.color,
    required this.background,
  });

  final IconData icon;
  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: color,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// Prominent purple strip: external Terminal build is active.
class _TerminalRunningStrip extends StatelessWidget {
  const _TerminalRunningStrip({
    required this.phase,
    this.donePercent = 0,
    this.remainingPercent = 100,
    this.label = '',
  });

  final String phase;
  final int donePercent;
  final int remainingPercent;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.deepPurple.shade50,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Row(
          children: <Widget>[
            Icon(
              Icons.terminal_rounded,
              size: 16,
              color: Colors.deepPurple.shade800,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    'Terminal에서 빌드·설치 중',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      color: Colors.deepPurple.shade900,
                    ),
                  ),
                  if (phase.isNotEmpty)
                    Text(
                      donePercent > 0
                          ? '진행 $donePercent% · 약 $remainingPercent% 남음${label.isNotEmpty ? ' · $label' : ''}'
                          : phase,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: Colors.deepPurple.shade700,
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniChip extends StatelessWidget {
  const _MiniChip({
    required this.label,
    required this.color,
    required this.textColor,
  });
  final String label;
  final Color color;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: textColor,
        ),
      ),
    );
  }
}

String _fmtCount(int n) {
  if (n < 1000) return '$n';
  if (n < 10000) {
    return '${(n / 1000).toStringAsFixed(1)}k';
  }
  return '${(n / 1000).round()}k';
}

String _fmtElapsed(DateTime startedAt) {
  final Duration d = DateTime.now().difference(startedAt);
  if (d.inHours >= 1) {
    return '${d.inHours}시간${d.inMinutes % 60}분';
  }
  if (d.inMinutes >= 1) {
    return '${d.inMinutes}분${d.inSeconds % 60}초';
  }
  return '${d.inSeconds}초';
}

bool _jobLooksTerminalLike(Job job) {
  final String title = job.title.toLowerCase();
  return job.externalTerminalActive ||
      title.contains('terminal') ||
      title.contains('터미널');
}

String _jobListTitle(Job job) {
  final String app = _jobAppLabel(job);
  if (app.isEmpty || app == job.title) return job.title;

  final String lowerTitle = job.title.toLowerCase();
  final bool genericBuildTitle =
      lowerTitle.contains('terminal') ||
      lowerTitle.contains('빌드') ||
      lowerTitle.contains('설치') ||
      lowerTitle.contains('재설치') ||
      lowerTitle.contains('rebuild');
  if (!genericBuildTitle) return job.title;

  return '$app · ${job.title}';
}

String _jobAppLabel(Job job) {
  final String? product = job.retrySpec?.productNameGuess?.trim();
  if (product != null && product.isNotEmpty) return product;

  final String subtitle = job.subtitle.trim();
  if (subtitle.isNotEmpty &&
      !subtitle.contains('/') &&
      !subtitle.contains('.') &&
      subtitle != '경로 없음' &&
      subtitle != '안전 검사 실패') {
    return subtitle;
  }

  final String? installPath = job.retrySpec?.installPath;
  if (installPath != null && installPath.trim().isNotEmpty) {
    return _stripAppExtension(_lastPathSegment(installPath));
  }

  final String project = _jobProjectLabel(job);
  if (project.isNotEmpty) return _stripAppExtension(project);
  return job.title;
}

String _jobProjectLabel(Job job) {
  final String? root = job.canonicalProjectRoot ?? job.retrySpec?.projectRoot;
  if (root != null && root.trim().isNotEmpty) {
    return _lastPathSegment(root);
  }
  if (job.subtitle.trim().isNotEmpty) {
    return _stripAppExtension(job.subtitle.trim());
  }
  return job.title;
}

String? _jobDeviceLabel(Job job) {
  final String? display = job.retrySpec?.deviceDisplayName?.trim();
  if (display != null && display.isNotEmpty) return display;
  final String? id = job.retrySpec?.deviceId?.trim();
  if (id == null || id.isEmpty) return null;
  return id.length > 8 ? '${id.substring(0, 8)}...' : id;
}

String? _jobBundleLabel(Job job) {
  final String? bundle = job.retrySpec?.bundleId?.trim();
  if (bundle == null || bundle.isEmpty) return null;
  return bundle;
}

String _jobIdentityLine(Job job) {
  final List<String> bits = <String>[];
  final String app = _jobAppLabel(job);
  if (app.isNotEmpty) bits.add('앱 $app');
  final String? device = _jobDeviceLabel(job);
  if (device != null) bits.add(device);
  // Bundle ID excluded — it's too long for a list tile and visible in the
  // detail panel's chip row. Only show if there is no device label at all.
  if (device == null) {
    final String? bundle = _jobBundleLabel(job);
    if (bundle != null) bits.add(bundle);
  }
  if (job.externalTerminalActive) bits.add('Terminal 창 연결됨');
  // Append start time so duplicate-title jobs are distinguishable at a glance.
  final String hm = _fmtHm(job.startedAt);
  if (hm.isNotEmpty) bits.add(hm);
  return bits.join(' · ');
}

String _fmtHm(DateTime t) {
  final String h = t.hour.toString().padLeft(2, '0');
  final String m = t.minute.toString().padLeft(2, '0');
  return '$h:$m';
}

String _lastPathSegment(String path) {
  final List<String> parts = path
      .split(RegExp(r'[/\\]+'))
      .where((String part) => part.trim().isNotEmpty)
      .toList(growable: false);
  return parts.isEmpty ? path : parts.last;
}

String _stripAppExtension(String label) {
  if (label.toLowerCase().endsWith('.app')) {
    return label.substring(0, label.length - 4);
  }
  return label;
}

String _finishedSummary({
  required int failed,
  required int cancelled,
  required int success,
}) {
  final parts = <String>[];
  if (failed > 0) parts.add('$failed건 실패');
  if (cancelled > 0) parts.add('$cancelled건 사용자 취소');
  if (success > 0) parts.add('$success건 완료');
  if (parts.isEmpty) return '완료된 작업 없음';
  return parts.join(' · ');
}

/// Centralised mapping from job status to (icon, color, label). Used by
/// both the header and per-job tiles so the visual language stays in sync.
class _StatusVisual {
  const _StatusVisual({
    required this.icon,
    required this.color,
    required this.label,
  });
  final IconData icon;
  final Color color;
  final String label;
}

_StatusVisual _statusVisualFor(Job j) {
  switch (j.status) {
    case JobStatus.running:
      return _StatusVisual(
        icon: Icons.autorenew_rounded,
        color: Colors.lightBlue.shade700,
        label: '진행 중',
      );
    case JobStatus.success:
      return _StatusVisual(
        icon: Icons.check_circle_rounded,
        color: Colors.green.shade700,
        label: '✓ 완료',
      );
    case JobStatus.failed:
      return _StatusVisual(
        icon: Icons.error_rounded,
        color: Colors.red.shade700,
        label: '✗ 실패',
      );
    case JobStatus.cancelled:
      // Bold red X — user-cancelled is *distinct* from a real failure, but
      // both signal "do not proceed". A loud color makes it impossible to
      // miss when scrolling through the drawer.
      return _StatusVisual(
        icon: Icons.cancel_rounded,
        color: Colors.red.shade700,
        label: '✗ 사용자가 멈춤',
      );
  }
}

class _LogView extends StatefulWidget {
  const _LogView({required this.job});
  final Job job;

  @override
  State<_LogView> createState() => _LogViewState();
}

class _LogViewState extends State<_LogView> {
  final ScrollController _ctrl = ScrollController();
  final PageStorageBucket _scrollBucket = PageStorageBucket();
  bool _repairing = false;
  bool _onlyChatDiagnosing = false;

  @override
  void initState() {
    super.initState();
    widget.job.addListener(_scrollDown);
  }

  @override
  void didUpdateWidget(covariant _LogView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.job != widget.job) {
      oldWidget.job.removeListener(_scrollDown);
      widget.job.addListener(_scrollDown);
    }
  }

  @override
  void dispose() {
    widget.job.removeListener(_scrollDown);
    _ctrl.dispose();
    super.dispose();
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_ctrl.hasClients) return;
      _ctrl.jumpTo(_ctrl.position.maxScrollExtent);
    });
  }

  Future<void> _copyFullLog() async {
    final text = widget.job.log.join('\n');
    final bool ok = await setClipboardTextVerified(text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? '로그 전체 복사 완료 · ${widget.job.log.length}줄'
              : '✗ 복사 실패 — 클립보드에 다른 앱이 끼어들었을 수 있어요. 다시 눌러 주세요.',
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _copyAgentPrompt() async {
    final prompt = buildAgentPrompt(widget.job);
    await Clipboard.setData(ClipboardData(text: prompt));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('AI 에이전트에 붙여넣을 프롬프트를 복사했어요'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _openInAppAi(BuildContext context) async {
    try {
      await AiChatScreen.openForJob(context, widget.job);
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('AI 채팅 창을 열지 못했어요: $error'),
        ),
      );
    }
  }

  Future<void> _requestOnlyChatDiagnosis() async {
    if (_onlyChatDiagnosing) return;
    setState(() => _onlyChatDiagnosing = true);
    try {
      final OnlyChatFailureDiagnosis diagnosis =
          await OnlyChatFailureDiagnostic.run(widget.job);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: const Text('Only Chat · 실패 원인 진단'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    'Qwen2.5 3B · 이 Mac에서 실행 · 읽기 전용',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Colors.teal.shade800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _OnlyChatDiagnosisSection(
                    title: '요약',
                    child: SelectableText(diagnosis.summary),
                  ),
                  _OnlyChatDiagnosisSection(
                    title: '원인',
                    child: SelectableText(diagnosis.rootCause),
                  ),
                  if (diagnosis.evidence.isNotEmpty)
                    _OnlyChatDiagnosisSection(
                      title: '확인 근거',
                      child: _OnlyChatDiagnosisList(diagnosis.evidence),
                    ),
                  if (diagnosis.nextSteps.isNotEmpty)
                    _OnlyChatDiagnosisSection(
                      title: '다음 단계',
                      child: _OnlyChatDiagnosisList(diagnosis.nextSteps),
                    ),
                  if (diagnosis.ownerActionRequired &&
                      diagnosis.ownerAction != null)
                    _OnlyChatDiagnosisSection(
                      title: '소유자 조치 필요',
                      child: SelectableText(diagnosis.ownerAction!),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    '확신도 ${(diagnosis.confidence * 100).round()}% · 이 진단은 파일 수정·명령 실행·빌드·설치·재시도를 하지 않았습니다.',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.blueGrey.shade700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('닫기'),
            ),
          ],
        ),
      );
    } on OnlyChatDiagnosticException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 5),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Only Chat 진단을 완료하지 못했습니다. 자동 재시도는 하지 않았습니다.'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 5),
        ),
      );
    } finally {
      if (mounted) setState(() => _onlyChatDiagnosing = false);
    }
  }

  Future<void> _repairAndDownload() async {
    if (_repairing) return;
    setState(() => _repairing = true);
    try {
      await JobRepairAndRetry.run(
        widget.job,
        onNoRegisteredFix: (JobRetrySpec retry, String projectRoot) async {
          await OnlyChatJobRepairWindowLauncher.openForJob(
            widget.job,
            projectRoot: projectRoot,
            initialPrompt: OnlyChatFailureDiagnostic.buildRepairPrompt(
              widget.job,
            ),
            retrySpec: retry,
          );
          widget.job.appendLine(
            '✓ Only Chat 작업 채팅을 열었습니다. 진행 상태와 입력은 별도 창에서 이어집니다.',
          );
        },
      );
    } catch (error) {
      widget.job.appendLine('▌ 자동 복구를 완료하지 못했습니다: $error');
    } finally {
      if (mounted) setState(() => _repairing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.job,
      builder: (BuildContext _, _) {
        final showFix =
            widget.job.status == JobStatus.failed &&
            widget.job.failureActions.isNotEmpty;
        final String? macLaunch = inferHostRunnableMacAppFromLog(
          widget.job.log,
        );
        final String? finderArtifact = inferLastArtifactPathForFinder(
          widget.job.log,
        );
        final String? finderAny = inferLastAnyAbsolutePathFromLog(
          widget.job.log,
        );
        final String? finderTarget = finderArtifact ?? macLaunch ?? finderAny;
        final String? websiteDevLog = inferWebsiteDevTerminalLogFromJob(
          widget.job.log,
        );
        return LayoutBuilder(
          builder: (BuildContext _, BoxConstraints constraints) {
            final double footerMaxHeight = (constraints.maxHeight * 0.52).clamp(
              96.0,
              320.0,
            );
            return Column(
              children: <Widget>[
                _SelectedJobIdentityBar(job: widget.job),
                _LogToolbar(
                  job: widget.job,
                  onCopyAll: widget.job.log.isEmpty ? null : _copyFullLog,
                  onCopyPrompt: widget.job.log.isEmpty
                      ? null
                      : _copyAgentPrompt,
                  onCopyTerminal: widget.job.canonicalProjectRoot != null
                      ? () => unawaited(
                          TerminalJobCommands.copyForJob(widget.job),
                        )
                      : null,
                  onOpenInAppAi: widget.job.log.isEmpty
                      ? null
                      : () => _openInAppAi(context),
                  onOnlyChatDiagnosis:
                      widget.job.status == JobStatus.failed &&
                          widget.job.canonicalProjectRoot != null &&
                          widget.job.log.isNotEmpty
                      ? () => unawaited(_requestOnlyChatDiagnosis())
                      : null,
                  onlyChatDiagnosisRunning: _onlyChatDiagnosing,
                  onLaunchMacApp:
                      widget.job.status == JobStatus.success &&
                          macLaunch != null
                      ? () async {
                          await launchHostMacApp(macLaunch);
                          if (!context.mounted) return;
                          await showPathActionSnack(context, '앱을 실행했어요');
                        }
                      : null,
                  onRevealInFinder: finderTarget != null
                      ? () async {
                          await revealPathInFinder(finderTarget);
                          if (!context.mounted) return;
                          await showPathActionSnack(context, 'Finder에서 표시했어요');
                        }
                      : null,
                  onOpenWebsiteDev:
                      websiteDevLog != null &&
                          (widget.job.title == 'Website dev') &&
                          (widget.job.status == JobStatus.success ||
                              widget.job.status == JobStatus.running)
                      ? () async {
                          final String logPath = websiteDevLog;
                          try {
                            final File f = File(logPath);
                            if (!await f.exists()) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  behavior: SnackBarBehavior.floating,
                                  content: Text('아직 터미널 로그 파일이 없어요.'),
                                ),
                              );
                              return;
                            }
                            final String content = await f.readAsString();
                            final String? url = pickBestUrlFromDevServerLog(
                              content,
                            );
                            if (url == null) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  behavior: SnackBarBehavior.floating,
                                  duration: const Duration(seconds: 5),
                                  content: const Text(
                                    '로그에 localhost 주소가 아직 없어요 — '
                                    'dev 서버가 Ready 될 때까지 잠시 후 다시 눌러 주세요.',
                                  ),
                                ),
                              );
                              return;
                            }
                            await openUrlInPreferredBrowser(url);
                            if (!context.mounted) return;
                            await showPathActionSnack(
                              context,
                              '브라우저에서 열었어요 · $url',
                            );
                          } catch (e) {
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                behavior: SnackBarBehavior.floating,
                                content: Text('열기 실패: $e'),
                              ),
                            );
                          }
                        }
                      : null,
                ),
                Expanded(
                  child: Container(
                    color: const Color(0xFF0D1B2A),
                    padding: const EdgeInsets.all(12),
                    child: PageStorage(
                      bucket: _scrollBucket,
                      child: ListView.builder(
                        controller: _ctrl,
                        itemCount: widget.job.log.length,
                        itemBuilder: (BuildContext _, int i) {
                          final String line = widget.job.log[i];
                          final String payload = line.startsWith('│ ')
                              ? line.substring(2)
                              : line;
                          final String core =
                              TerminalLogTimestamps.stripLeadingPrefix(payload);
                          Color color = Colors.white;
                          if (core.startsWith('✓')) color = Colors.greenAccent;
                          if (core.startsWith('✗')) color = Colors.redAccent;
                          if (core.startsWith('▶︎') ||
                              core.startsWith('▶') ||
                              core.startsWith('▌')) {
                            color = Colors.lightBlueAccent;
                          }
                          return _ClickableLogLine(
                            key: ValueKey<String>('${widget.job.id}:$i:$line'),
                            line: line,
                            style: TextStyle(
                              color: color,
                              fontSize: 12,
                              fontFamily: 'Menlo',
                              height: 1.3,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
                if (widget.job.canRetry ||
                    showFix ||
                    widget.job.developerProblemReport != null ||
                    widget.job.failureGuide != null)
                  Flexible(
                    fit: FlexFit.loose,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: footerMaxHeight),
                      child: SingleChildScrollView(
                        child: Column(
                          children: <Widget>[
                            if (widget.job.canRetry || showFix)
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(12),
                                color: Colors.red.shade50,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    if (widget.job.canRetry) ...<Widget>[
                                      SizedBox(
                                        width: double.infinity,
                                        child: FilledButton.icon(
                                          onPressed: () => unawaited(
                                            JobRetryHub.run(
                                              widget.job.retrySpec!,
                                            ),
                                          ),
                                          icon: const Icon(
                                            Icons.refresh_rounded,
                                            size: 22,
                                          ),
                                          label: Text(
                                            widget.job.retrySpec!.buttonLabel,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 15,
                                            ),
                                          ),
                                          style: FilledButton.styleFrom(
                                            backgroundColor:
                                                Colors.red.shade700,
                                            foregroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 14,
                                              horizontal: 16,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        widget
                                            .job
                                            .retrySpec!
                                            .retryDescriptionKo,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.red.shade900,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      if (showFix) const SizedBox(height: 12),
                                    ],
                                    if (widget.job.status == JobStatus.failed &&
                                        widget.job.canRetry) ...<Widget>[
                                      SizedBox(
                                        width: double.infinity,
                                        child: FilledButton.icon(
                                          onPressed: _repairing
                                              ? null
                                              : _repairAndDownload,
                                          icon: _repairing
                                              ? const SizedBox(
                                                  width: 18,
                                                  height: 18,
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                      ),
                                                )
                                              : const Icon(
                                                  Icons.build_circle_outlined,
                                                ),
                                          label: Text(
                                            _repairing
                                                ? '오류를 고치는 중…'
                                                : '안전 복구 후 다시 빌드·설치',
                                          ),
                                          style: FilledButton.styleFrom(
                                            backgroundColor:
                                                Colors.teal.shade700,
                                            foregroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 13,
                                            ),
                                            textStyle: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Text(
                                        '등록된 안전 수정이 성공한 경우에만 새 빌드·설치 작업을 시작합니다. 인식된 수정이 없으면 같은 작업을 반복하지 않아요.',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.teal.shade900,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      SizedBox(
                                        width: double.infinity,
                                        child: OutlinedButton.icon(
                                          onPressed: () =>
                                              _openInAppAi(context),
                                          icon: const Icon(
                                            Icons.chat_bubble_outline_rounded,
                                            size: 18,
                                          ),
                                          label: const Text(
                                            'AI 채팅으로 이 문제 바로 해결하기',
                                          ),
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor:
                                                Colors.deepPurple.shade900,
                                            side: BorderSide(
                                              color: Colors.deepPurple.shade300,
                                              width: 1.2,
                                            ),
                                            backgroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 12,
                                              horizontal: 14,
                                            ),
                                            textStyle: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 14,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        '이 실패의 로그와 프로젝트 진단을 담아 별도 AI 창을 띄웁니다.',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.deepPurple.shade700,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                    ],
                                    if (showFix) ...<Widget>[
                                      Row(
                                        children: <Widget>[
                                          Icon(
                                            Icons.build_rounded,
                                            color: Colors.red.shade700,
                                            size: 18,
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            '바로 시도해볼 수 있는 것',
                                            style: TextStyle(
                                              fontWeight: FontWeight.w700,
                                              color: Colors.red.shade900,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: widget.job.failureActions
                                            .where(
                                              (JobAction a) =>
                                                  a.tag != 'job_retry_primary',
                                            )
                                            .map(
                                              (JobAction a) =>
                                                  OutlinedButton.icon(
                                                    onPressed: () =>
                                                        SilentLog.run(
                                                          a.tag,
                                                          a.run,
                                                        ),
                                                    icon: const Icon(
                                                      Icons.bolt_rounded,
                                                      size: 16,
                                                    ),
                                                    label: Text(a.label),
                                                  ),
                                            )
                                            .toList(),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            if (widget.job.developerProblemReport != null)
                              DeveloperProblemGuidePanel(
                                report: widget.job.developerProblemReport!,
                              ),
                            if (widget.job.failureGuide != null)
                              _FailureGuideCard(
                                guide: widget.job.failureGuide!,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Visual step-by-step guide card shown above the failure action buttons
/// when a [FailureGuide] is attached to the job.
class _FailureGuideCard extends StatelessWidget {
  const _FailureGuideCard({required this.guide});
  final FailureGuide guide;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(0, 0, 0, 0),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E1),
        border: Border(
          top: BorderSide(color: Colors.orange.shade200),
          bottom: BorderSide(color: Colors.orange.shade200),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // ── Header ──────────────────────────────────────────────────────
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            decoration: BoxDecoration(
              color: Colors.orange.shade100,
              border: Border(bottom: BorderSide(color: Colors.orange.shade200)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(guide.emoji, style: const TextStyle(fontSize: 26)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        guide.headline,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF5D3A00),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        guide.subheadline,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.orange.shade900,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // ── Steps ────────────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: Column(
              children: <Widget>[
                for (int i = 0; i < guide.steps.length; i++) ...<Widget>[
                  _GuideStepRow(step: guide.steps[i]),
                  if (i < guide.steps.length - 1)
                    Divider(height: 16, color: Colors.orange.shade100),
                ],
              ],
            ),
          ),
          // ── Note ─────────────────────────────────────────────────────────
          if (guide.noteAfter != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: Colors.green.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.green.shade200),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text('✅ ', style: TextStyle(fontSize: 13)),
                    Expanded(
                      child: Text(
                        guide.noteAfter!,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.green.shade900,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _GuideStepRow extends StatelessWidget {
  const _GuideStepRow({required this.step});
  final FailureGuideStep step;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // Circle number badge
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: Colors.orange.shade700,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text(
            '${step.number}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text(step.emoji, style: const TextStyle(fontSize: 16)),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      step.title,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF3E2000),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                step.body,
                style: const TextStyle(
                  fontSize: 12,
                  color: Color(0xFF5D3A00),
                  height: 1.4,
                ),
              ),
              if (step.actionLabel != null &&
                  step.actionRun != null) ...<Widget>[
                const SizedBox(height: 6),
                FilledButton.icon(
                  onPressed: () => SilentLog.run(
                    step.actionTag ?? 'guide_step_${step.number}',
                    step.actionRun!,
                  ),
                  icon: const Icon(Icons.open_in_new_rounded, size: 14),
                  label: Text(
                    step.actionLabel!,
                    style: const TextStyle(fontSize: 12),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.orange.shade700,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// One log line: plain text, or [SelectableText.rich] with tappable paths.
class _ClickableLogLine extends StatefulWidget {
  const _ClickableLogLine({super.key, required this.line, required this.style});

  final String line;
  final TextStyle style;

  @override
  State<_ClickableLogLine> createState() => _ClickableLogLineState();
}

class _ClickableLogLineState extends State<_ClickableLogLine> {
  List<TapGestureRecognizer> _taps = <TapGestureRecognizer>[];
  List<_MergedLogTapSpan> _spans = <_MergedLogTapSpan>[];

  @override
  void initState() {
    super.initState();
    _rebuildRecognizers();
  }

  @override
  void didUpdateWidget(covariant _ClickableLogLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.line != widget.line) {
      for (final TapGestureRecognizer t in _taps) {
        t.dispose();
      }
      _rebuildRecognizers();
    }
  }

  void _rebuildRecognizers() {
    _spans = _mergeLogLineTapSpans(widget.line);
    _taps = _spans
        .map(
          (_MergedLogTapSpan s) => TapGestureRecognizer()
            ..onTap = () async {
              if (s.url != null) {
                await openUrlInPreferredBrowser(s.url!);
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    behavior: SnackBarBehavior.floating,
                    content: Text('브라우저에서 열었어요 · ${s.url}'),
                  ),
                );
              } else if (s.path != null) {
                await revealPathInFinder(s.path!);
                if (!mounted) return;
                await showPathActionSnack(context, 'Finder에서 표시했어요');
              }
            },
        )
        .toList();
  }

  @override
  void dispose() {
    for (final TapGestureRecognizer t in _taps) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_spans.isEmpty) {
      return SelectableText(widget.line, style: widget.style);
    }
    final List<InlineSpan> children = <InlineSpan>[];
    int cursor = 0;
    for (int i = 0; i < _spans.length; i++) {
      final _MergedLogTapSpan s = _spans[i];
      if (s.start > cursor) {
        children.add(
          TextSpan(
            text: widget.line.substring(cursor, s.start),
            style: widget.style,
          ),
        );
      }
      final bool isUrl = s.url != null;
      children.add(
        TextSpan(
          text: widget.line.substring(s.start, s.end),
          style: widget.style.copyWith(
            color: isUrl ? Colors.lightGreenAccent : Colors.cyanAccent,
            decoration: TextDecoration.underline,
            decorationColor: isUrl
                ? Colors.lightGreenAccent.withValues(alpha: 0.9)
                : Colors.cyanAccent.withValues(alpha: 0.9),
          ),
          recognizer: _taps[i],
          mouseCursor: SystemMouseCursors.click,
        ),
      );
      cursor = s.end;
    }
    if (cursor < widget.line.length) {
      children.add(
        TextSpan(text: widget.line.substring(cursor), style: widget.style),
      );
    }
    return SelectableText.rich(
      TextSpan(children: children),
      style: widget.style,
    );
  }
}

/// Path (Finder) or http(s) URL (browser) tap target inside one log line.
class _MergedLogTapSpan {
  const _MergedLogTapSpan.path(this.start, this.end, this.path) : url = null;
  const _MergedLogTapSpan.url(this.start, this.end, this.url) : path = null;

  final int start;
  final int end;
  final String? path;
  final String? url;
}

List<_MergedLogTapSpan> _mergeLogLineTapSpans(String line) {
  final List<WebsiteDevUrlRange> urls = findDevServerUrlRangesInLogLine(line);
  final List<LogPathRange> paths = findPathRangesInLogLine(line);
  final List<_MergedLogTapSpan> out = <_MergedLogTapSpan>[];
  for (final WebsiteDevUrlRange u in urls) {
    out.add(_MergedLogTapSpan.url(u.start, u.end, u.url));
  }
  for (final LogPathRange p in paths) {
    final bool overlaps = out.any(
      (_MergedLogTapSpan t) => !(p.end <= t.start || p.start >= t.end),
    );
    if (!overlaps) {
      out.add(_MergedLogTapSpan.path(p.start, p.end, p.path));
    }
  }
  out.sort(
    (_MergedLogTapSpan a, _MergedLogTapSpan b) => a.start.compareTo(b.start),
  );
  return out;
}

class _OnlyChatDiagnosisSection extends StatelessWidget {
  const _OnlyChatDiagnosisSection({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          child,
        ],
      ),
    );
  }
}

class _OnlyChatDiagnosisList extends StatelessWidget {
  const _OnlyChatDiagnosisList(this.items);

  final List<String> items;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: items
          .map(
            (String item) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: SelectableText('• $item'),
            ),
          )
          .toList(growable: false),
    );
  }
}

/// Toolbar above the dark log area. Hosts the two big asks from real-world
/// use: "give me the whole console" and "give me a prompt I can paste into
/// Cursor / ChatGPT to fix this exact failure".
class _LogToolbar extends StatelessWidget {
  const _LogToolbar({
    required this.job,
    required this.onCopyAll,
    required this.onCopyPrompt,
    this.onCopyTerminal,
    this.onOpenInAppAi,
    this.onOnlyChatDiagnosis,
    this.onlyChatDiagnosisRunning = false,
    this.onLaunchMacApp,
    this.onRevealInFinder,
    this.onOpenWebsiteDev,
  });

  final Job job;
  final VoidCallback? onCopyAll;
  final VoidCallback? onCopyPrompt;
  final VoidCallback? onCopyTerminal;
  final VoidCallback? onOpenInAppAi;
  final VoidCallback? onOnlyChatDiagnosis;
  final bool onlyChatDiagnosisRunning;
  final VoidCallback? onLaunchMacApp;
  final VoidCallback? onRevealInFinder;
  final VoidCallback? onOpenWebsiteDev;

  @override
  Widget build(BuildContext context) {
    final _StatusVisual v = _statusVisualFor(job);
    final bool failed =
        job.status == JobStatus.failed || job.status == JobStatus.cancelled;
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: failed
            ? Colors.red.shade50
            : (job.status == JobStatus.success
                  ? Colors.green.shade50
                  : Colors.grey.shade100),
        border: Border(
          bottom: BorderSide(
            color: failed
                ? Colors.red.shade200
                : (job.status == JobStatus.success
                      ? Colors.green.shade200
                      : Colors.grey.shade300),
          ),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            Icon(
              job.isRunning
                  ? (job.installQueueWait
                        ? Icons.hourglass_top_rounded
                        : Icons.terminal_rounded)
                  : v.icon,
              size: 18,
              color: job.isRunning
                  ? (job.installQueueWait
                        ? Colors.amber.shade800
                        : Colors.grey.shade700)
                  : v.color,
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Text(
                job.isRunning
                    ? '${job.title} · ${job.subtitle}'
                    : '${v.label} · ${job.title} · ${job.subtitle}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: job.isRunning ? Colors.grey.shade800 : v.color,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton.icon(
              onPressed: onCopyAll,
              icon: const Icon(Icons.copy_all_rounded, size: 16),
              label: const Text('로그 전체 복사'),
              style: TextButton.styleFrom(
                foregroundColor: Colors.grey.shade900,
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (onCopyTerminal != null) ...<Widget>[
              const SizedBox(width: 4),
              OutlinedButton.icon(
                onPressed: onCopyTerminal,
                icon: const Icon(Icons.terminal_rounded, size: 16),
                label: const Text('터미널 명령'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.deepPurple.shade900,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
            const SizedBox(width: 4),
            FilledButton.icon(
              onPressed: onCopyPrompt,
              icon: const Icon(Icons.auto_awesome_rounded, size: 16),
              label: const Text('AI 프롬프트 복사'),
              style: FilledButton.styleFrom(
                backgroundColor: failed
                    ? Colors.red.shade600
                    : Colors.lightBlue.shade700,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (onLaunchMacApp != null) ...<Widget>[
              const SizedBox(width: 4),
              Tooltip(
                message: '로그에 나온 Mac .app 을 바로 실행합니다',
                child: FilledButton.tonalIcon(
                  onPressed: onLaunchMacApp,
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('앱 실행'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.teal.shade100,
                    foregroundColor: Colors.teal.shade900,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
            if (onOpenWebsiteDev != null) ...<Widget>[
              const SizedBox(width: 4),
              Tooltip(
                message: 'term_web 로그에서 localhost 주소를 읽어 브라우저로 엽니다',
                child: FilledButton.tonalIcon(
                  onPressed: onOpenWebsiteDev,
                  icon: const Icon(Icons.public_rounded, size: 18),
                  label: const Text('브라우저 열기'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.indigo.shade100,
                    foregroundColor: Colors.indigo.shade900,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
            if (onRevealInFinder != null) ...<Widget>[
              const SizedBox(width: 4),
              Tooltip(
                message: '산출물·경로를 Finder에서 엽니다 (Mac / iPhone 작업 공통)',
                child: OutlinedButton.icon(
                  onPressed: onRevealInFinder,
                  icon: const Icon(Icons.folder_open_rounded, size: 16),
                  label: const Text('Finder'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.blueGrey.shade900,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
            if (onOpenInAppAi != null) ...<Widget>[
              const SizedBox(width: 4),
              OutlinedButton.icon(
                onPressed: onOpenInAppAi,
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                label: const Text('앱에서 해결'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.deepPurple.shade800,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
            if (onOnlyChatDiagnosis != null) ...<Widget>[
              const SizedBox(width: 4),
              Tooltip(
                message:
                    '선택한 실패 로그 일부와 프로젝트 경로를 로컬 Only Chat에 전달합니다. 파일 읽기만 허용하며 수정·명령 실행은 하지 않습니다.',
                child: OutlinedButton.icon(
                  onPressed: onlyChatDiagnosisRunning
                      ? null
                      : onOnlyChatDiagnosis,
                  icon: onlyChatDiagnosisRunning
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.hub_outlined, size: 16),
                  label: Text(
                    onlyChatDiagnosisRunning ? '진단 중…' : 'Only Chat 진단',
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.teal.shade900,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Builds a Korean prompt that wraps the failed job's context into something
/// the user can paste directly into Cursor / ChatGPT / Claude.
///
/// The prompt:
/// 1. Tells the agent who's running, what command failed, and what the exit
///    looked like.
/// 2. Pre-classifies common Mac/Flutter failures (CocoaPods missing, signing,
///    Xcode CLT missing, simulator boot, etc.) so the agent has a head-start.
/// 3. Caps the embedded log so we don't paste a 2000-line block into chat —
///    we keep the first build line plus the last ~120 lines (where the real
///    error message lives).
String buildAgentPrompt(Job job) {
  final tail = _tailLog(job.log, maxLines: 120);
  final hints = _detectKnownIssues(job.log);
  final TerminalBuildLogDiagnosis? diagnosis = diagnoseTerminalBuildLog(
    job.log.join('\n'),
  );
  final status = switch (job.status) {
    JobStatus.running => '진행 중',
    JobStatus.success => '성공',
    JobStatus.failed => '실패',
    JobStatus.cancelled => '취소됨',
  };
  final platform =
      '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';

  final buf = StringBuffer()
    ..writeln('# Delete Fix 작업 실패 — 분석 & 수정 요청')
    ..writeln()
    ..writeln('아래 콘솔 로그를 보고 **원인을 한 줄로 요약**한 다음,')
    ..writeln('**터미널에 그대로 붙여 넣을 수 있는 단계별 수정 명령**을 알려줘.')
    ..writeln('확실하지 않은 부분은 추측하지 말고 "확인 필요"라고 표시해줘.')
    ..writeln()
    ..writeln('## 컨텍스트')
    ..writeln('- 작업: ${job.title}')
    ..writeln('- 대상: ${job.subtitle}')
    ..writeln('- 상태: $status')
    ..writeln('- 시작: ${job.startedAt.toIso8601String()}')
    ..writeln('- 종료: ${job.finishedAt?.toIso8601String() ?? '-'}')
    ..writeln('- 머신: $platform')
    ..writeln('- 호스트 앱: Delete Fix (Flutter macOS 데스크톱)')
    ..writeln('- Cursor 라이브 컨텍스트: ${AgentLiveContext.globalMarkdownPath}');

  const Set<TerminalBuildLogKind> iosInstallDiagnosisKinds =
      <TerminalBuildLogKind>{
        TerminalBuildLogKind.codeSigning,
        TerminalBuildLogKind.networkExtensionSigning,
        TerminalBuildLogKind.deviceConnectionWait,
        TerminalBuildLogKind.provisioningTeam,
      };
  if (diagnosis != null && iosInstallDiagnosisKinds.contains(diagnosis.kind)) {
    buf
      ..writeln()
      ..writeln('## Delete Fix 로그 분류 (규칙 기반 참고)')
      ..writeln('- ${diagnosis.headlineKo}')
      ..writeln('- ${diagnosis.detailKo}');
  }

  if (diagnosis != null && iosInstallDiagnosisKinds.contains(diagnosis.kind)) {
    buf
      ..writeln()
      ..writeln('## 설치 안전 경계')
      ..writeln(
        '- 후보 조회·검색은 설치를 시작하지 않습니다. 실제 iPhone 설치는 현재 기기 연결과 최신 설치 앱 목록을 다시 확인하고, 사용자의 명시적 설치 확인을 받은 뒤에만 진행합니다.',
      )
      ..writeln(
        '- iPhone 연결 대기/빌드 대상 오류와 Apple 계정·팀·서명·프로비저닝 오류를 구분하세요. 한 종류의 오류를 다른 종류로 진단하거나 같은 빌드·설치를 자동 반복하지 마세요.',
      );
  }

  if (job.canonicalProjectRoot != null) {
    buf.writeln('- 프로젝트 루트: ${job.canonicalProjectRoot}');
  }

  if (hints.isNotEmpty) {
    buf
      ..writeln()
      ..writeln('## 자동 감지된 단서')
      ..writeln('(Delete Fix가 로그에서 인식한 패턴 — 참고용)');
    for (final h in hints) {
      buf.writeln('- $h');
    }
  }

  buf
    ..writeln()
    ..writeln('## 콘솔 로그 (마지막 ${tail.length}줄)')
    ..writeln('```')
    ..writeln(tail.join('\n'))
    ..writeln('```')
    ..writeln()
    ..writeln('## 답해줘')
    ..writeln('1. 한 줄 원인 요약')
    ..writeln('2. 복사-붙여넣기 가능한 셸 명령 (한 블록씩, 주석 포함)')
    ..writeln('3. 다시 빌드하려면 무엇을 눌러야 하는지 (Delete Fix UI 기준)')
    ..writeln('4. 재발 방지를 위해 한 줄짜리 체크리스트');

  return buf.toString();
}

List<String> _tailLog(List<String> log, {required int maxLines}) {
  if (log.length <= maxLines) return List<String>.from(log);
  return log.sublist(log.length - maxLines);
}

/// Pattern-matches the log against the failure modes Delete Fix actually
/// sees in the wild. Conservative on purpose — we'd rather emit zero hints
/// than a wrong one, so each hint requires a fairly specific marker.
List<String> _detectKnownIssues(List<String> log) {
  final hits = <String>{};
  final blob = log.join('\n');
  void mark(String pattern, String hint) {
    if (blob.contains(pattern)) hits.add(hint);
  }

  mark(
    'CocoaPods not installed',
    'CocoaPods가 설치돼 있지 않음. `sudo gem install cocoapods` 또는 `brew install cocoapods` 후 `pod setup` 필요.',
  );
  mark(
    'pod install',
    'iOS 의존성 설치(pod install) 단계에서 막혔을 가능성. ios/ 폴더에서 `pod install --repo-update` 시도.',
  );
  mark(
    'xcrun devicectl',
    'Xcode 명령행 도구(`xcrun devicectl`)가 없거나 폰 신뢰가 안 됨. `xcode-select --install` 또는 Xcode 정식 설치 + 폰 "이 컴퓨터를 신뢰" 확인.',
  );
  mark(
    'Code Sign',
    '코드 서명(Code Signing) 문제. Xcode → Runner → Signing & Capabilities에서 Team을 다시 선택.',
  );
  mark(
    'No provisioning profile',
    '프로비저닝 프로파일 없음. Xcode에서 Automatically manage signing 켜고 Team 선택.',
  );
  mark(
    'flutter not found',
    '`flutter` 명령이 PATH에 없음. `/opt/homebrew/bin` 또는 `/usr/local/bin`에 심볼릭 링크 확인.',
  );
  mark('Error (Xcode): ', 'Xcode 빌드 에러. 로그에서 `Error (Xcode):` 다음 줄이 실제 원인.');
  mark('Permission denied', '권한 거부. 해당 경로의 소유자/실행 권한 확인.');
  mark(
    'command not found',
    'PATH에 없는 명령어 사용 — Delete Fix가 호출하는 셸 명령을 다시 찾아야 함.',
  );
  mark(
    'Error running pod install',
    'CocoaPods pod install 실패. 로그에 "minimum deployment" / cloud_firestore 가 보이면 ios/Podfile에 platform :ios, \'15.0\' 등으로 최소 버전을 올리세요.',
  );

  return hits.toList();
}
