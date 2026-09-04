import 'dart:io';

import 'package:flutter/material.dart';

import 'jobs.dart';
import 'mac_diagnostics.dart';
import 'mac_storage_hogs_sheet.dart';
import 'running_mac_apps.dart';

/// Big, child-friendly status panel for this Mac. Mirrors the iPhone
/// [DiagnosticsSheet] one-to-one so the user gets the same vocabulary on
/// both sides of the app.
///
/// Anchor points:
///   1. "이 Mac" card  ↔  "이 폰" card
///   2. 핵심 숫자 grid (에러 수, 실행 중 앱 수, 못 읽은 정보)
///   3. "지금 Delete Fix가 하는 일" — shared [JobController] panel
///   4. "지금 실행 중인 Mac 앱" — each row has 「에러 로그」, 「라이브 에러」
///   5. "최근 크래시/에러 리포트" — `.ips` / `.diag` files on disk
///   6. 명령어 로그 + 못 읽은 항목 (soft errors)
class MacDiagnosticsSheet extends StatefulWidget {
  const MacDiagnosticsSheet({super.key});

  @override
  State<MacDiagnosticsSheet> createState() => _MacDiagnosticsSheetState();
}

class _MacDiagnosticsSheetState extends State<MacDiagnosticsSheet> {
  @override
  void initState() {
    super.initState();
    MacDiagnosticsService.instance.addListener(_onUpdate);
    RunningAppsService.instance.addListener(_onUpdate);
    JobController.instance.addListener(_onUpdate);
    MacDiagnosticsService.instance.start();
    RunningAppsService.instance.start();
  }

  @override
  void dispose() {
    MacDiagnosticsService.instance.removeListener(_onUpdate);
    RunningAppsService.instance.removeListener(_onUpdate);
    JobController.instance.removeListener(_onUpdate);
    // We deliberately leave the singletons running so the rest of the app
    // (Mac tab live panel, toolbar chip) doesn't suddenly lose data the
    // moment we close this sheet.
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final MacDiagnosticsSnapshot snap = MacDiagnosticsService.instance.last ??
        MacDiagnosticsSnapshot.empty();
    return DraggableScrollableSheet(
      expand: false,
      maxChildSize: 0.95,
      initialChildSize: 0.88,
      minChildSize: 0.5,
      builder: (BuildContext _, ScrollController scroll) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFFF4FAFF),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: <Widget>[
              _Header(
                isPolling: MacDiagnosticsService.instance.isPolling,
                takenAt: snap.takenAt,
                onRefresh: MacDiagnosticsService.instance.refreshOnce,
                onClose: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: ListView(
                  controller: scroll,
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  children: <Widget>[
                    _HostCard(snap: snap),
                    const SizedBox(height: 14),
                    _MacStorageCard(),
                    const SizedBox(height: 14),
                    _GridStats(snap: snap),
                    const SizedBox(height: 14),
                    _RunningAppsCard(snap: snap),
                    const SizedBox(height: 14),
                    _CrashesCard(snap: snap),
                    const SizedBox(height: 14),
                    _CommandsCard(snap: snap),
                    if (snap.errors.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 14),
                      _SoftErrorsCard(errors: snap.errors),
                    ],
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

class _Header extends StatelessWidget {
  const _Header({
    required this.isPolling,
    required this.takenAt,
    required this.onRefresh,
    required this.onClose,
  });
  final bool isPolling;
  final DateTime takenAt;
  final Future<void> Function() onRefresh;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final hh = takenAt.hour.toString().padLeft(2, '0');
    final mm = takenAt.minute.toString().padLeft(2, '0');
    final ss = takenAt.second.toString().padLeft(2, '0');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
      child: Row(
        children: <Widget>[
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: Colors.lightBlue.shade100,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(Icons.desktop_mac_rounded,
                size: 28, color: Colors.lightBlue.shade800),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'Mac 상태 한눈에 보기',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  '마지막 확인: $hh:$mm:$ss · ${isPolling ? "6초마다 자동 새로고침" : "수동"}',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey.shade700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '지금 새로고침',
            onPressed: () => onRefresh(),
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: '닫기',
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}

class _HostCard extends StatelessWidget {
  const _HostCard({required this.snap});
  final MacDiagnosticsSnapshot snap;

  @override
  Widget build(BuildContext context) {
    return _RoundedCard(
      child: Row(
        children: <Widget>[
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: Colors.lightBlue.shade100,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(Icons.laptop_mac_rounded,
                size: 38, color: Colors.lightBlue.shade800),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  snap.hostName ?? '이 Mac',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'macOS ${snap.osVersion ?? "?"}',
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.grey.shade700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (snap.foregroundAppName != null) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    '맨 앞 앱: ${snap.foregroundAppName}',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.grey.shade600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MacStorageCard extends StatelessWidget {
  const _MacStorageCard();

  @override
  Widget build(BuildContext context) {
    return _RoundedCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.sd_storage_rounded,
                  color: Colors.teal.shade700, size: 26),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Mac 저장 공간 · 개발 캐시',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'DerivedData·build/·Flutter 임시 등 용량 큰 항목을 검사합니다. '
            'Mac 앱(.app)은 수동 확인만 — 자동 삭제하지 않습니다.',
            style: TextStyle(
              fontSize: 13,
              color: Colors.grey.shade700,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: () {
              Navigator.of(context).pop();
              showMacStorageHogsSheet(context);
            },
            icon: const Icon(Icons.folder_delete_outlined),
            label: const Text('용량 큰 항목 검사'),
          ),
        ],
      ),
    );
  }
}

class _GridStats extends StatelessWidget {
  const _GridStats({required this.snap});
  final MacDiagnosticsSnapshot snap;

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 3,
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
      childAspectRatio: 1.4,
      children: <Widget>[
        _StatTile(
          icon: Icons.error_outline_rounded,
          color: snap.crashesSince24h == 0
              ? Colors.green.shade700
              : Colors.red.shade700,
          title: '최근 24시간 에러',
          value: '${snap.crashesSince24h}건',
          subtitle: snap.crashesSince24h == 0
              ? '잠잠해요'
              : '아래 「에러 리포트」 확인',
        ),
        _StatTile(
          icon: Icons.memory_rounded,
          color: Colors.deepPurple.shade700,
          title: '실행 중인 Mac 앱',
          value: snap.runningApps.isEmpty
              ? '—'
              : '${snap.runningApps.length}개',
          subtitle: snap.foregroundAppName,
        ),
        _StatTile(
          icon: Icons.warning_amber_rounded,
          color: snap.errors.isEmpty
              ? Colors.grey.shade400
              : Colors.orange.shade800,
          title: '못 읽은 정보',
          value: snap.errors.isEmpty ? '없음' : '${snap.errors.length}개',
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.value,
    this.subtitle,
  });
  final IconData icon;
  final Color color;
  final String title;
  final String value;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return _RoundedCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, color: color, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Colors.grey.shade800,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w900,
              color: color,
              height: 1.0,
            ),
          ),
          if (subtitle != null && subtitle!.isNotEmpty)
            Text(
              subtitle!,
              style: TextStyle(
                fontSize: 11,
                color: Colors.grey.shade700,
                fontWeight: FontWeight.w600,
              ),
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
    );
  }
}

class _RunningAppsCard extends StatelessWidget {
  const _RunningAppsCard({required this.snap});
  final MacDiagnosticsSnapshot snap;

  @override
  Widget build(BuildContext context) {
    final apps = snap.runningApps;
    return _RoundedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.play_circle_fill_rounded,
                  color: Colors.green.shade700),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '지금 Mac에서 켜진 앱 (${apps.length})',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '한 줄을 누르면 그 앱의 최근 10분 에러 로그를 띄웁니다.\n'
            '오른쪽 「LIVE」 버튼은 종료할 때까지 에러/Fault만 실시간으로 보여줍니다.',
            style: TextStyle(
              fontSize: 11,
              color: Colors.grey.shade600,
            ),
          ),
          const SizedBox(height: 10),
          if (apps.isEmpty)
            Text(
              '아직 못 읽었어요. 잠시 후 다시 보여줄게요.',
              style: TextStyle(color: Colors.grey.shade700),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: Scrollbar(
                child: ListView.separated(
                  itemCount: apps.length,
                  separatorBuilder: (_, _) => const Divider(height: 12),
                  itemBuilder: (BuildContext _, int i) {
                    final RunningMacApp app = apps[i];
                    return _RunningAppRow(app: app);
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RunningAppRow extends StatelessWidget {
  const _RunningAppRow({required this.app});
  final RunningMacApp app;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => _openErrorLog(context, app),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          children: <Widget>[
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.deepPurple.shade50,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'pid ${app.pid}',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.deepPurple.shade800,
                  fontFamily: 'Menlo',
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    app.displayName,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '실행 파일 ${app.executableName}',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.grey.shade600,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            TextButton.icon(
              onPressed: () => _openErrorLog(context, app),
              icon: const Icon(Icons.bug_report_outlined, size: 16),
              label: const Text('에러 로그'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: Colors.red.shade700,
              ),
            ),
            IconButton(
              tooltip: '에러/Fault 실시간 보기 (작업 패널)',
              visualDensity: VisualDensity.compact,
              onPressed: () => streamMacProcessErrors(
                processName: app.executableName,
                bundlePath: app.bundlePath,
              ),
              icon: const Icon(Icons.flash_on_rounded,
                  size: 18, color: Colors.deepOrange),
            ),
          ],
        ),
      ),
    );
  }
}

void _openErrorLog(BuildContext context, RunningMacApp app) {
  showMacProcessErrorLogSheet(
    context,
    processName: app.executableName,
    displayName: app.displayName,
    bundlePath: app.bundlePath,
  );
}

/// Opens a bottom sheet that fetches and displays recent `log show` output
/// for a single process. Same UX whether the process is a running app or a
/// crashed one — we accept the executable name + a friendly display name.
///
/// Exposed at top-level so the Mac apps tab can call it without depending
/// on the diagnostics sheet widget.
Future<void> showMacProcessErrorLogSheet(
  BuildContext context, {
  required String processName,
  required String displayName,
  String? bundlePath,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _MacProcessLogSheet(
      processName: processName,
      displayName: displayName,
      bundlePath: bundlePath,
    ),
  );
}

class _MacProcessLogSheet extends StatefulWidget {
  const _MacProcessLogSheet({
    required this.processName,
    required this.displayName,
    required this.bundlePath,
  });

  final String processName;
  final String displayName;
  final String? bundlePath;

  @override
  State<_MacProcessLogSheet> createState() => _MacProcessLogSheetState();
}

class _MacProcessLogSheetState extends State<_MacProcessLogSheet> {
  Duration _window = const Duration(minutes: 10);
  bool _errorsOnly = true;
  bool _loading = false;
  MacLogFetchResult? _result;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final r = await fetchMacProcessLog(
      processName: widget.processName,
      window: _window,
      errorsOnly: _errorsOnly,
    );
    if (!mounted) return;
    setState(() {
      _result = r;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (BuildContext _, ScrollController scroll) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFFF7F8FA),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: <Widget>[
              _LogSheetHeader(
                displayName: widget.displayName,
                processName: widget.processName,
                window: _window,
                errorsOnly: _errorsOnly,
                loading: _loading,
                onWindowChanged: (Duration d) {
                  setState(() => _window = d);
                  _refresh();
                },
                onErrorsOnlyChanged: (bool v) {
                  setState(() => _errorsOnly = v);
                  _refresh();
                },
                onRefresh: _refresh,
                onLive: () => streamMacProcessErrors(
                  processName: widget.processName,
                  bundlePath: widget.bundlePath,
                ),
                onClose: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: _LogBody(
                  scroll: scroll,
                  loading: _loading,
                  result: _result,
                  displayName: widget.displayName,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LogSheetHeader extends StatelessWidget {
  const _LogSheetHeader({
    required this.displayName,
    required this.processName,
    required this.window,
    required this.errorsOnly,
    required this.loading,
    required this.onWindowChanged,
    required this.onErrorsOnlyChanged,
    required this.onRefresh,
    required this.onLive,
    required this.onClose,
  });

  final String displayName;
  final String processName;
  final Duration window;
  final bool errorsOnly;
  final bool loading;
  final ValueChanged<Duration> onWindowChanged;
  final ValueChanged<bool> onErrorsOnlyChanged;
  final Future<void> Function() onRefresh;
  final VoidCallback onLive;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: Colors.red.shade100,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(Icons.bug_report_outlined,
                    color: Colors.red.shade700, size: 26),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '$displayName 에러 로그',
                      style: const TextStyle(
                          fontSize: 19, fontWeight: FontWeight.w800),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'process == "$processName"',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade700,
                        fontFamily: 'Menlo',
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '닫기',
                onPressed: onClose,
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              for (final Duration d in const <Duration>[
                Duration(minutes: 5),
                Duration(minutes: 10),
                Duration(minutes: 30),
                Duration(hours: 1),
                Duration(hours: 6),
                Duration(hours: 24),
              ])
                ChoiceChip(
                  label: Text(_humanWindow(d)),
                  selected: d == window,
                  onSelected: (bool s) {
                    if (s) onWindowChanged(d);
                  },
                ),
              const SizedBox(width: 8),
              FilterChip(
                label: const Text('에러/Fault만'),
                selected: errorsOnly,
                onSelected: onErrorsOnlyChanged,
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: loading ? null : () => onRefresh(),
                icon: loading
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('다시 읽기'),
              ),
              FilledButton.icon(
                onPressed: onLive,
                icon: const Icon(Icons.flash_on_rounded, size: 16),
                label: const Text('라이브로 보기'),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.deepOrange.shade600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _humanWindow(Duration d) {
    if (d.inDays >= 1) return '${d.inDays}일';
    if (d.inHours >= 1) return '${d.inHours}시간';
    return '${d.inMinutes}분';
  }
}

class _LogBody extends StatelessWidget {
  const _LogBody({
    required this.scroll,
    required this.loading,
    required this.result,
    required this.displayName,
  });

  final ScrollController scroll;
  final bool loading;
  final MacLogFetchResult? result;
  final String displayName;

  @override
  Widget build(BuildContext context) {
    if (result == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final r = result!;
    return ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey.shade300),
          ),
          child: Row(
            children: <Widget>[
              Icon(Icons.terminal_rounded, color: Colors.grey.shade700),
              const SizedBox(width: 8),
              Expanded(
                child: SelectableText(
                  r.command,
                  style: const TextStyle(
                      fontFamily: 'Menlo', fontSize: 11),
                ),
              ),
              Text(
                '${r.tookMs}ms',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.grey.shade600,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        if (r.fellBackToAll) ...<Widget>[
          const SizedBox(height: 8),
          _BannerLine(
            color: Colors.amber,
            icon: Icons.info_outline_rounded,
            text:
                '$displayName 의 에러/Fault 기록은 이 시간 범위에 없었어요. 대신 일반 로그를 보여드립니다.',
          ),
        ],
        if (r.error != null) ...<Widget>[
          const SizedBox(height: 8),
          _BannerLine(
            color: Colors.red,
            icon: Icons.error_outline_rounded,
            text: r.error!,
          ),
        ],
        const SizedBox(height: 12),
        if (r.lines.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade300),
            ),
            child: Column(
              children: <Widget>[
                Icon(Icons.check_circle_outline_rounded,
                    color: Colors.green.shade600, size: 36),
                const SizedBox(height: 8),
                Text(
                  '이 시간 범위에서는 $displayName 에 에러/Fault 기록이 없어요.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Colors.grey.shade800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '필요하면 위쪽 시간 칩(30분 / 1시간 / 6시간)을 늘려서 다시 읽어 보세요.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey.shade600,
                  ),
                ),
              ],
            ),
          )
        else
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1A1B26),
              borderRadius: BorderRadius.circular(14),
            ),
            padding: const EdgeInsets.all(12),
            child: SelectableText.rich(
              TextSpan(
                children: <InlineSpan>[
                  for (final MacLogLine line in r.lines) ...<InlineSpan>[
                    TextSpan(
                      text: line.raw,
                      style: TextStyle(
                        fontFamily: 'Menlo',
                        fontSize: 12,
                        color: _colorForSeverity(line.severity),
                      ),
                    ),
                    const TextSpan(text: '\n'),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  Color _colorForSeverity(String sev) {
    switch (sev) {
      case 'fault':
        return const Color(0xFFFF7B7B);
      case 'error':
        return const Color(0xFFFFA257);
      case 'debug':
        return const Color(0xFF9AA5CE);
      default:
        return const Color(0xFFC0CAF5);
    }
  }
}

class _BannerLine extends StatelessWidget {
  const _BannerLine({
    required this.color,
    required this.icon,
    required this.text,
  });
  final MaterialColor color;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.shade200),
      ),
      child: Row(
        children: <Widget>[
          Icon(icon, color: color.shade800, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              text,
              style: TextStyle(
                fontSize: 12,
                color: color.shade900,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CrashesCard extends StatelessWidget {
  const _CrashesCard({required this.snap});
  final MacDiagnosticsSnapshot snap;

  @override
  Widget build(BuildContext context) {
    final list = snap.recentCrashes;
    return _RoundedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.report_gmailerrorred_rounded,
                  color: Colors.red.shade700),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Mac에 저장된 에러/크래시 리포트 (${list.length})',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'macOS가 자동으로 적은 보고서 (.ips / .crash / .hang / .spin / .diag) 입니다.\n'
            '한 줄을 누르면 Console.app으로 엽니다.',
            style: TextStyle(
              fontSize: 11,
              color: Colors.grey.shade600,
            ),
          ),
          const SizedBox(height: 10),
          if (list.isEmpty)
            Text(
              '최근 24시간 ~ 지금까지 저장된 보고서가 없어요. 잠잠한 상태입니다.',
              style: TextStyle(color: Colors.grey.shade700),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: Scrollbar(
                child: ListView.separated(
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const Divider(height: 8),
                  itemBuilder: (BuildContext _, int i) {
                    final MacCrashFile c = list[i];
                    return _CrashRow(file: c);
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CrashRow extends StatelessWidget {
  const _CrashRow({required this.file});
  final MacCrashFile file;

  @override
  Widget build(BuildContext context) {
    final Color sev = file.kind == 'ips' || file.kind == 'crash'
        ? Colors.red.shade700
        : file.kind == 'hang' || file.kind == 'spin'
            ? Colors.deepOrange.shade700
            : Colors.amber.shade800;
    return InkWell(
      onTap: () => Process.run('open', <String>[file.path]),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          children: <Widget>[
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: sev.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                file.kindLabel,
                style: TextStyle(
                  fontSize: 11,
                  color: sev,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    file.processName,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${_fmt(file.modifiedAt)} · ${_bytes(file.sizeBytes)} · ${file.scope}',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.grey.shade600,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Finder에서 보기',
              visualDensity: VisualDensity.compact,
              onPressed: () =>
                  Process.run('open', <String>['-R', file.path]),
              icon: const Icon(Icons.folder_open_rounded, size: 18),
            ),
            IconButton(
              tooltip: 'Console.app으로 열기',
              visualDensity: VisualDensity.compact,
              onPressed: () => Process.run('open', <String>[file.path]),
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
            ),
          ],
        ),
      ),
    );
  }

  String _fmt(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  String _bytes(int n) {
    if (n < 1024) return '$n B';
    if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(0)} KB';
    if (n < 1024 * 1024 * 1024) {
      return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(n / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }
}

class _CommandsCard extends StatelessWidget {
  const _CommandsCard({required this.snap});
  final MacDiagnosticsSnapshot snap;

  @override
  Widget build(BuildContext context) {
    return _RoundedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.terminal_rounded, color: Colors.grey.shade800),
              const SizedBox(width: 8),
              const Text(
                '방금 Mac에 실행한 명령어',
                style:
                    TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (snap.commandLog.isEmpty)
            Text('보낸 명령어 없음',
                style: TextStyle(color: Colors.grey.shade700))
          else
            ...snap.commandLog.map((String c) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: SelectableText(
                    c,
                    style: const TextStyle(
                      fontFamily: 'Menlo',
                      fontSize: 12,
                    ),
                  ),
                )),
        ],
      ),
    );
  }
}

class _SoftErrorsCard extends StatelessWidget {
  const _SoftErrorsCard({required this.errors});
  final List<String> errors;

  @override
  Widget build(BuildContext context) {
    return _RoundedCard(
      color: Colors.orange.shade50,
      borderColor: Colors.orange.shade200,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.warning_amber_rounded,
                  color: Colors.orange.shade800),
              const SizedBox(width: 8),
              Text(
                '못 읽은 항목 (참고)',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Colors.orange.shade900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ...errors.map((String e) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: SelectableText(
                  '• $e',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.orange.shade900,
                  ),
                ),
              )),
        ],
      ),
    );
  }
}

class _RoundedCard extends StatelessWidget {
  const _RoundedCard({
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color = Colors.white,
    this.borderColor,
  });
  final Widget child;
  final EdgeInsets padding;
  final Color color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: borderColor ?? Colors.lightBlue.shade100,
        ),
      ),
      child: child,
    );
  }
}
