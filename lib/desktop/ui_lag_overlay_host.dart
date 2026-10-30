import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'lag_event_store.dart';
import 'lag_operation_tracker.dart';
import 'lag_workload_class.dart';
import 'ui_responsiveness_monitor.dart';

/// Full-screen persuasion overlay during severe lag or expected heavy work.
class UiLagOverlayHost extends StatefulWidget {
  const UiLagOverlayHost({super.key, required this.child});

  final Widget child;

  @override
  State<UiLagOverlayHost> createState() => _UiLagOverlayHostState();
}

class _UiLagOverlayHostState extends State<UiLagOverlayHost>
    with WidgetsBindingObserver {
  Timer? _heavyPoll;
  Timer? _elapsedTick;
  bool _appIsResumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final AppLifecycleState? lifecycleState =
        WidgetsBinding.instance.lifecycleState;
    _appIsResumed = lifecycleState == null ||
        lifecycleState == AppLifecycleState.resumed;
    UiResponsivenessMonitor.instance.addListener(_onMonitor);
    LagOperationTracker.instance.addListener(_onMonitor);
    _heavyPoll = Timer.periodic(const Duration(seconds: 3), (_) {
      UiResponsivenessMonitor.instance.notifyHeavyWorkOverlay();
      UiResponsivenessMonitor.instance.endHeavyWorkOverlayIfIdle();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _heavyPoll?.cancel();
    _elapsedTick?.cancel();
    UiResponsivenessMonitor.instance.removeListener(_onMonitor);
    LagOperationTracker.instance.removeListener(_onMonitor);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bool resumed = state == AppLifecycleState.resumed;
    if (_appIsResumed == resumed) return;
    _appIsResumed = resumed;
    if (mounted) setState(() {});
  }

  void _onMonitor() {
    if (!mounted) return;
    final bool visible = UiResponsivenessMonitor.instance.overlayVisible;
    if (visible) {
      _elapsedTick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && UiResponsivenessMonitor.instance.overlayVisible) {
          setState(() {});
        }
      });
    } else {
      _elapsedTick?.cancel();
      _elapsedTick = null;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final bool show = UiResponsivenessMonitor.instance.overlayVisible;
    return TickerMode(
      key: const ValueKey<String>('ui-lag-overlay-lifecycle-ticker-mode'),
      enabled: _appIsResumed,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          widget.child,
          if (show)
            Positioned.fill(
              child: _LagOverlayPanel(
                episode: UiResponsivenessMonitor.instance.openEpisode,
                primaryOp: LagOperationTracker.instance.primaryOperation,
                cpuPercent: UiResponsivenessMonitor.instance.lastCpuPercent,
                onDismiss: UiResponsivenessMonitor.instance.dismissOverlay,
              ),
            ),
        ],
      ),
    );
  }
}

class _LagOverlayPanel extends StatelessWidget {
  const _LagOverlayPanel({
    required this.episode,
    required this.primaryOp,
    required this.cpuPercent,
    required this.onDismiss,
  });

  final LagEpisode? episode;
  final ActiveLagOperation? primaryOp;
  final double? cpuPercent;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final ActiveLagOperation? op = primaryOp;
    final LagWorkloadClass klass = episode?.classification ??
        op?.workloadClass ??
        LagWorkloadClass.unexpectedJank;
    final bool legitimate = klass == LagWorkloadClass.expectedHeavy;
    final Duration elapsed =
        episode?.duration ?? op?.elapsed ?? Duration.zero;
    final MaterialColor accent = legitimate ? Colors.teal : Colors.deepOrange;

    return Material(
      color: Colors.black.withValues(alpha: 0.62),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Card(
              elevation: 12,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: accent.shade200, width: 2),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 22, 24, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(
                          legitimate
                              ? Icons.engineering_rounded
                              : Icons.warning_amber_rounded,
                          color: accent.shade800,
                          size: 28,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            legitimate
                                ? '중요 작업 진행 중'
                                : 'UI 응답이 느려요',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: accent.shade900,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '닫고 백그라운드로 계속',
                          onPressed: onDismiss,
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: accent.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        klass.badgeKo,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                          color: accent.shade900,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      op?.titleKo ?? 'Delete Fix 처리 중',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      op?.detailKo ??
                          (legitimate
                              ? 'Mac이 Xcode·Flutter 빌드를 처리하는 동안 '
                                  '화면이 잠시 멈출 수 있어요. 지금 이 작업이 최우선입니다.'
                              : '등록된 무거운 작업 없이 UI가 멈췄어요. '
                                  '렉 로그를 복사해 Cursor에 붙여넣으면 '
                                  '다음에 자동으로 고칠 수 있어요.'),
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.4,
                        color: Colors.grey.shade800,
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (op?.progress != null) ...<Widget>[
                      LinearProgressIndicator(
                        value: op!.progress!.clamp(0.0, 1.0),
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(6),
                        backgroundColor: accent.shade100,
                        color: accent.shade600,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '약 ${op.remainingPercent}% 남음 · ${op.donePercent}% 완료',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: accent.shade900,
                        ),
                      ),
                    ] else
                      LinearProgressIndicator(
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(6),
                        backgroundColor: accent.shade100,
                        color: accent.shade600,
                      ),
                    const SizedBox(height: 12),
                    Text(
                      '경과 ${_fmtDuration(elapsed)}'
                      '${cpuPercent != null ? ' · CPU ${cpuPercent!.toStringAsFixed(0)}%' : ''}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.grey.shade700,
                      ),
                    ),
                    if (_externalDeviceHint(op) != null) ...<Widget>[
                      const SizedBox(height: 10),
                      Text(
                        _externalDeviceHint(op)!,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.35,
                          color: Colors.blueGrey.shade800,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => unawaited(_copyReport()),
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            label: const Text('렉 로그 복사'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: onDismiss,
                            icon: const Icon(Icons.visibility_off_rounded, size: 18),
                            label: const Text('닫기'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String? _externalDeviceHint(ActiveLagOperation? op) {
    if (op?.externalTerminalHandoff == true) {
      return '▌ **설치·빌드는 Mac Terminal 창**에서 진행됩니다. '
          '이 팝업은 **닫기**만 눌러도 되고, 폰 설치와 무관합니다. '
          'Terminal이 멈춘 것 같으면 Cmd+Tab으로 Terminal 창을 확인하세요.';
    }
    final String? p = op?.platformHint;
    if (p == 'ios') {
      return '▌ iPhone 설치가 안 될 때만 「렉 로그 복사」→ Cursor에 붙여넣기. '
          '평소에는 **Terminal 창** 출력을 보세요.';
    }
    if (p == 'android') {
      return '▌ Android 설치 문제가 있을 때만 「렉 로그 복사」→ Cursor에 붙여넣기.';
    }
    return null;
  }

  Future<void> _copyReport() async {
    final String text = await LagEventStore.buildClipboardReport(
      openEpisode: episode,
      activeOps: LagOperationTracker.instance.activeOperations,
    );
    await Clipboard.setData(ClipboardData(text: text));
  }

  static String _fmtDuration(Duration d) {
    final int s = d.inSeconds;
    if (s < 60) return '$s초';
    final int m = s ~/ 60;
    final int rem = s % 60;
    if (m < 60) return '$m분 $rem초';
    return '${m ~/ 60}시간 ${m % 60}분';
  }
}
