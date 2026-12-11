import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'external_terminal_live_state.dart';
import 'app_activity_console.dart';
import 'app_build_identity.dart';
import 'crash_session_tracker.dart';
import 'diagnostic_classifier.dart';
import 'failure_log_store.dart';
import 'job_log_persistence.dart';
import 'jobs.dart';
import 'lag_event_store.dart';
import 'lag_operation_tracker.dart';
import 'silent_log.dart';
import 'ui_responsiveness_monitor.dart';
import 'verified_clipboard.dart';

/// In-app **앱 콘솔** — what Delete Fix is doing right now (jobs, live feed,
/// `errors.log`, disk job log). Copy-friendly like a terminal transcript.
class InternalLogView extends StatefulWidget {
  const InternalLogView({super.key});

  @override
  State<InternalLogView> createState() => _InternalLogViewState();
}

class _InternalLogViewState extends State<InternalLogView>
    with SingleTickerProviderStateMixin {
  static const Duration _refreshInterval = Duration(seconds: 4);

  late final TabController _tabs;
  bool _autoRefresh = true;
  Timer? _timer;
  final ScrollController _scrollCtrl = ScrollController();
  final PageStorageBucket _nowTabBucket = PageStorageBucket();

  String _errorsLog = '';
  String _activeJobLog = '';
  String _snapshotText = '';
  String _lagLogText = '';
  Map<String, dynamic>? _session;
  DiagnosticReport? _diagnosis;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) {
        unawaited(_refreshAll());
      }
    });
    JobController.instance.addListener(_onJobs);
    AppActivityConsole.instance.addListener(_onJobs);
    ExternalTerminalLiveState.instance.addListener(_onJobs);
    unawaited(_refreshAll());
    _timer = Timer.periodic(_refreshInterval, (_) {
      if (_autoRefresh) unawaited(_refreshAll());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    JobController.instance.removeListener(_onJobs);
    AppActivityConsole.instance.removeListener(_onJobs);
    ExternalTerminalLiveState.instance.removeListener(_onJobs);
    _tabs.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onJobs() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshAll() async {
    try {
      final int tab = _tabs.index;
      final String errors = tab == 2
          ? await AppActivityConsole.readErrorsLogFull()
          : await AppActivityConsole.readErrorsLogTail(maxLines: 120);
      final List<String> active = await JobLogPersistence.readTail(maxLines: 200);
      final Map<String, dynamic>? session =
          await CrashSessionTracker.instance.readCurrentSession();
      final String snap = await AppActivityConsole.instance.buildFullSnapshot(
        logTailLines: 80,
        includeLagReport: false,
      );
      String lag = _lagLogText;
      if (tab == 1) {
        lag = await LagEventStore.buildClipboardReport(
          openEpisode: UiResponsivenessMonitor.instance.openEpisode,
          activeOps: LagOperationTracker.instance.activeOperations,
        );
      }
      final DiagnosticReport diagnosis =
          await DiagnosticClassifier.analyzeFromLiveSources(
        errorsLogTail: errors.length > 12000
            ? errors.substring(errors.length - 12000)
            : errors,
        activeJobLog: active.join('\n'),
        failuresBundle: '',
        recentJobsSection: _jobsSnippet(),
        sessionState: session,
        pendingCrash: CrashSessionTracker.instance.pendingCrashReport,
        openFailureCount: FailureLogStore.instance.openCount,
      );
      if (!mounted) return;
      setState(() {
        _errorsLog = errors;
        _activeJobLog = active.join('\n');
        _lagLogText = lag;
        _session = session;
        _snapshotText = snap;
        _diagnosis = diagnosis;
      });
      if (_tabs.index == 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scrollCtrl.hasClients) {
            _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
          }
        });
      }
    } catch (_) {}
  }

  String _jobsSnippet() {
    final StringBuffer b = StringBuffer();
    for (final Job j in JobController.instance.jobs.take(3)) {
      b.writeln('${j.title} ${j.status.name}');
      b.writeln(j.log.join('\n'));
    }
    return b.toString();
  }

  Future<void> _copyAll() async {
    final String text = await AppActivityConsole.instance.buildFullSnapshot(
      includeLagReport: true,
    );
    final bool ok = await setClipboardTextVerified(text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? '앱 콘솔 전체를 복사했어요 (${text.length}자).'
              : '✗ 복사 실패 — 클립보드에 다른 앱이 끼어들었을 수 있어요. 다시 눌러 주세요.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final int running = JobController.instance.runningCount;
    final String phase = (_session?['phase'] as String?) ?? '—';
    final String? jobTitle = _session?['activeJobTitle'] as String?;
    final String build = AppBuildIdentity.instance.versionPlusBuild;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.9,
      maxChildSize: 0.96,
      minChildSize: 0.55,
      builder: (BuildContext _, ScrollController dragScroll) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFFF4FAFF),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 4),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.teal.shade100,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.terminal_rounded,
                        color: Colors.teal.shade800,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text(
                            '앱 콘솔',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            running > 0
                                ? '작업 $running개 실행 중 · phase=$phase'
                                : '대기 중 · phase=$phase · $build',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.black54,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (jobTitle != null && jobTitle.isNotEmpty)
                            Text(
                              jobTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.teal.shade800,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '전체 복사',
                      onPressed: _copyAll,
                      icon: const Icon(Icons.copy_all_rounded),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        const Text('자동', style: TextStyle(fontSize: 11)),
                        Switch(
                          value: _autoRefresh,
                          onChanged: (bool v) =>
                              setState(() => _autoRefresh = v),
                        ),
                      ],
                    ),
                    IconButton(
                      tooltip: '새로고침',
                      onPressed: () => unawaited(_refreshAll()),
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                    IconButton(
                      tooltip: '닫기',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              TabBar(
                controller: _tabs,
                labelColor: Colors.teal.shade900,
                tabs: const <Tab>[
                  Tab(text: '지금'),
                  Tab(text: '렉 로그'),
                  Tab(text: 'errors.log'),
                  Tab(text: '작업 파일'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabs,
                  children: <Widget>[
                    _NowTab(
                      scrollCtrl: _scrollCtrl,
                      bucket: _nowTabBucket,
                      snapshot: _snapshotText,
                      diagnosis: _diagnosis,
                      runningJobs: JobController.instance.jobs,
                      liveFeed: AppActivityConsole.instance.liveFeed,
                      terminalLive: ExternalTerminalLiveState.instance,
                    ),
                    _LogTab(
                      path: LagEventStore.eventsPath,
                      content: _lagLogText.isEmpty
                          ? '렉 이벤트를 불러오는 중…'
                          : _lagLogText,
                      onReveal: LagEventStore.revealInFinder,
                    ),
                    _LogTab(
                      path: SilentLog.logFilePath,
                      content: _errorsLog,
                      onReveal: SilentLog.reveal,
                    ),
                    _LogTab(
                      path: JobLogPersistence.activeLogPath,
                      content: _activeJobLog.isEmpty
                          ? '(아직 저장된 작업 로그 없음 — 재설치·자체 빌드 시작 후 여기에 쌓입니다)'
                          : _activeJobLog,
                      onReveal: () async {
                        final String dir = File(
                          JobLogPersistence.activeLogPath,
                        ).parent.path;
                        await Process.run('open', <String>[dir]);
                      },
                    ),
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

class _NowTab extends StatelessWidget {
  const _NowTab({
    required this.scrollCtrl,
    required this.bucket,
    required this.snapshot,
    required this.diagnosis,
    required this.runningJobs,
    required this.liveFeed,
    required this.terminalLive,
  });

  final ScrollController scrollCtrl;
  final PageStorageBucket bucket;
  final String snapshot;
  final DiagnosticReport? diagnosis;
  final List<Job> runningJobs;
  final List<String> liveFeed;
  final ExternalTerminalLiveState terminalLive;

  @override
  Widget build(BuildContext context) {
    return PageStorage(
      bucket: bucket,
      child: ListView(
      controller: scrollCtrl,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        if (diagnosis != null && diagnosis!.findings.isNotEmpty)
          _DiagnosisCard(report: diagnosis!),
        if (terminalLive.active) ...<Widget>[
          _TerminalLiveCard(state: terminalLive),
          const SizedBox(height: 12),
        ],
        if (runningJobs.any((Job j) => j.isRunning))
          ...runningJobs.where((Job j) => j.isRunning).map(
                (Job j) => Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: const SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                    title: Text(
                      j.title,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      j.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
        _ConsolePanel(
          title: '복사용 요약 (2초마다 갱신)',
          body: snapshot.isEmpty ? '불러오는 중…' : snapshot,
        ),
        if (liveFeed.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          _ConsolePanel(
            title: '실시간 피드 (Terminal ↔ 앱 동기화)',
            body: liveFeed.join('\n'),
          ),
        ],
      ],
      ),
    );
  }
}

class _TerminalLiveCard extends StatelessWidget {
  const _TerminalLiveCard({required this.state});

  final ExternalTerminalLiveState state;

  @override
  Widget build(BuildContext context) {
    final List<String> tail = state.tail;
  final String tailText = tail.isEmpty
        ? '(Terminal 출력 대기 중…)'
        : tail.reversed.take(40).toList().reversed.join('\n');
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: Colors.deepPurple.shade50,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.terminal_rounded, color: Colors.deepPurple.shade800),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Terminal 라이브 · ${state.projectLabel ?? "?"}',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: Colors.deepPurple.shade900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (state.donePercent > 0) ...<Widget>[
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  minHeight: 6,
                  value: state.donePercent / 100.0,
                  backgroundColor: Colors.deepPurple.shade100,
                  color: Colors.deepPurple.shade600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '진행 ${state.donePercent}% · 약 ${state.remainingPercent}% 남음',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Colors.deepPurple.shade800,
                ),
              ),
              const SizedBox(height: 4),
            ],
            Text(
              state.phase,
              style: TextStyle(
                fontSize: 11,
                color: Colors.deepPurple.shade700,
              ),
            ),
            if (state.logPath != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                state.logPath!,
                style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 10),
            SelectableText(
              tailText,
              style: const TextStyle(
                fontFamily: 'Menlo',
                fontSize: 10.5,
                height: 1.35,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DiagnosisCard extends StatelessWidget {
  const _DiagnosisCard({required this.report});

  final DiagnosticReport report;

  @override
  Widget build(BuildContext context) {
    final DiagnosticFinding primary = report.primary ?? report.findings.first;
    final Color border = switch (primary.severity) {
      DiagnosticSeverity.critical => Colors.red.shade300,
      DiagnosticSeverity.warning => Colors.orange.shade300,
      _ => Colors.teal.shade200,
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: border, width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.auto_awesome_rounded, color: Colors.teal.shade800),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '자동 진단',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                ),
                Text(
                  primary.severity.labelKo,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Colors.teal.shade900,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              primary.titleKo,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
            ),
            const SizedBox(height: 6),
            Text(
              primary.bodyKo,
              style: const TextStyle(fontSize: 12.5, height: 1.35),
            ),
            if (report.findings.length > 1) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                '+ ${report.findings.length - 1}개 유형 더 (전체 복사에 포함)',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LogTab extends StatelessWidget {
  const _LogTab({
    required this.path,
    required this.content,
    required this.onReveal,
  });

  final String path;
  final String content;
  final Future<void> Function() onReveal;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Row(
            children: <Widget>[
              Expanded(
                child: SelectableText(
                  path,
                  style: TextStyle(
                    fontFamily: 'Menlo',
                    fontSize: 10,
                    color: Colors.grey.shade700,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () => unawaited(onReveal()),
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: const Text('Finder'),
              ),
              TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: content));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('이 탭 내용을 복사했어요.'),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('복사'),
              ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: _ConsolePanel(title: '', body: content, expand: true),
          ),
        ),
      ],
    );
  }
}

class _ConsolePanel extends StatelessWidget {
  const _ConsolePanel({
    required this.title,
    required this.body,
    this.expand = false,
  });

  final String title;
  final String body;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final Widget text = SelectableText(
      body,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 11.5,
        fontFamily: 'Menlo',
        height: 1.35,
      ),
    );
    final Widget panel = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0D1B2A),
        borderRadius: BorderRadius.circular(14),
      ),
      child: body.isEmpty
          ? Center(
              child: Text(
                '아직 내용이 없어요.',
                style: TextStyle(
                  color: Colors.grey.shade500,
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          : text,
    );
    if (expand) return panel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (title.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6, left: 4),
            child: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            ),
          ),
        panel,
      ],
    );
  }
}

/// Opens the app console sheet (toolbar · 더보기 메뉴).
Future<void> showAppActivityConsole(BuildContext context) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const InternalLogView(),
  );
}
