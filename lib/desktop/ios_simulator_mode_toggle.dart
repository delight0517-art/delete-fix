import 'package:flutter/material.dart';

import 'ios_simulator_mode_controller.dart';

/// Large, friendly toggle — **실제 iPhone** ↔ **시뮬 모드** (right side of tab).
class IosSimulatorModeToggle extends StatelessWidget {
  const IosSimulatorModeToggle({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: IosSimulatorModeController.instance,
      builder: (BuildContext context, Widget? _) {
        final IosSimulatorModeController c =
            IosSimulatorModeController.instance;
        final bool on = c.active;
        final bool busy = c.busy;

        final ColorScheme cs = Theme.of(context).colorScheme;
        final Color bg = on
            ? const Color(0xFFE8DEFF)
            : cs.surfaceContainerHighest.withValues(alpha: 0.65);
        final Color border = on
            ? const Color(0xFF7C4DFF)
            : cs.outlineVariant.withValues(alpha: 0.5);
        final Color fg = on ? const Color(0xFF4527A0) : cs.onSurfaceVariant;

        return Material(
          elevation: on ? 3 : 0,
          shadowColor: on ? const Color(0xFF7C4DFF).withValues(alpha: 0.35) : null,
          borderRadius: BorderRadius.circular(20),
          color: bg,
          child: InkWell(
            onTap: busy
                ? null
                : () => _onTap(context, c, !on),
            borderRadius: BorderRadius.circular(20),
            child: Container(
              width: 168,
              padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: border, width: on ? 2 : 1),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        on
                            ? Icons.developer_mode_rounded
                            : Icons.phone_iphone_rounded,
                        size: 26,
                        color: fg,
                      ),
                      const SizedBox(width: 8),
                      Transform.scale(
                        scale: 1.15,
                        child: Switch.adaptive(
                          value: on,
                          onChanged: busy
                              ? null
                              : (bool v) => _onTap(context, c, v),
                          activeThumbColor: const Color(0xFF7C4DFF),
                          activeTrackColor: const Color(0xFFB388FF),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    on ? '시뮬 모드 ✨' : '실제 iPhone',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: fg,
                      height: 1.1,
                    ),
                  ),
                  if (on && (c.selectedSimulatorName ?? '').isNotEmpty) ...<Widget>[
                    const SizedBox(height: 2),
                    Text(
                      c.selectedSimulatorName!,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: fg.withValues(alpha: 0.85),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                    ),
                  ],
                  if (busy)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _onTap(
    BuildContext context,
    IosSimulatorModeController c,
    bool next,
  ) async {
    final bool ok = await c.setActive(next);
    if (!context.mounted) return;
    if (!ok && next) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            c.statusKo ??
                '시뮬레이터를 찾지 못했어요. Xcode에서 iOS Simulator를 설치해 주세요.',
          ),
        ),
      );
    } else if (ok && next) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          content: Text(
            '▌ 시뮬 모드 — 빌드·실행 대상: ${c.selectedSimulatorName ?? c.selectedSimulatorId}',
          ),
        ),
      );
    }
  }
}

/// Banner under the toggle row when simulator mode is on.
class IosSimulatorModeBanner extends StatelessWidget {
  const IosSimulatorModeBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: IosSimulatorModeController.instance,
      builder: (BuildContext context, Widget? _) {
        final IosSimulatorModeController c =
            IosSimulatorModeController.instance;
        if (!c.active) return const SizedBox.shrink();
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF3E8FF),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFD1B3FF)),
          ),
          child: Row(
            children: <Widget>[
              const Icon(Icons.videogame_asset_rounded,
                  color: Color(0xFF6A1B9A), size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '시뮬 모드 — USB·devicectl 목록과 별개로 '
                  '${c.selectedSimulatorName ?? 'iOS Simulator'} 에 '
                  '빌드·실행합니다. 토글을 끄면 다시 실제 iPhone 모드예요.',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.purple.shade900,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
