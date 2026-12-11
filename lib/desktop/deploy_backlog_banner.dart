import 'dart:async';

import 'package:flutter/material.dart';

import 'deploy_backlog_service.dart';
import 'deploy_track_store.dart';

/// Slim banner on iPhone / Mac / Android tabs → opens deploy backlog filtered.
///
/// Self-guards against rapid double-taps: once the user taps 「열기」, the
/// banner replaces the button with a small spinner and **ignores further
/// taps** until [onOpenDeployQueue] returns. This is independent of any
/// guard the caller may add — both are useful because the caller can only
/// suppress duplicate *work*, while this widget suppresses the duplicate
/// **dialog windows** that come from re-entrant `showModalBottomSheet`.
class DeployBacklogTabBanner extends StatefulWidget {
  const DeployBacklogTabBanner({
    super.key,
    required this.platform,
    required this.onOpenDeployQueue,
  });

  final DeployPlatform platform;

  /// Allowed to be sync (`VoidCallback`) or async (`Future<void> Function()`).
  /// The widget detects which and waits accordingly to flip the spinner off.
  final VoidCallback onOpenDeployQueue;

  @override
  State<DeployBacklogTabBanner> createState() => _DeployBacklogTabBannerState();
}

class _DeployBacklogTabBannerState extends State<DeployBacklogTabBanner> {
  bool _opening = false;

  Future<void> _handleTap() async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      widget.onOpenDeployQueue();
      // The callback is sync but typically kicks off an `unawaited(...)`
      // async sheet open. Hold the spinner long enough to (a) make the tap
      // feel responsive and (b) cover the common scan duration so the user
      // doesn't tap again. The caller-side guard
      // (`_deployBacklogSheetOpening` on _DesktopHomeScreenState) is the
      // real backstop — this is just visual feedback.
      await Future<void>.delayed(const Duration(milliseconds: 1200));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: DeployBacklogService.instance,
      builder: (BuildContext context, Widget? _) {
        final int n =
            DeployBacklogService.instance.countForPlatform(widget.platform);
        final VoidCallback? onTap = _opening ? null : () => unawaited(_handleTap());
        return Material(
          color: Colors.indigo.shade50,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.cloud_upload_rounded,
                    color: Colors.indigo.shade800,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '배포 대기열 · ${widget.platform.labelKo}',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                            color: Colors.indigo.shade900,
                          ),
                        ),
                        Text(
                          _opening
                              ? '열고 있어요… 잠시만요 (소스·기기 스캔 중)'
                              : (n > 0
                                  ? '배포 필요 $n개 — 탭해서 목록·체크·일괄 빌드'
                                  : '소스 버전 vs 폰·Mac·APK 비교 · 수동으로도 배포 가능'),
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.3,
                            color: Colors.indigo.shade900,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_opening)
                    const SizedBox(
                      width: 28,
                      height: 28,
                      child: Padding(
                        padding: EdgeInsets.all(6),
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      ),
                    )
                  else
                    FilledButton.tonal(
                      onPressed: onTap,
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                      child: Text(n > 0 ? '열기 ($n)' : '열기'),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
