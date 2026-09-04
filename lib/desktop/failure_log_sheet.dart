import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'agent_diagnostic_bundle.dart';
import 'failure_log_store.dart';
import 'ui/safe_bottom_sheet.dart';

/// Full-screen sheet: browse failures, mark resolved/stale, copy for agents.
Future<void> showFailureLogSheet(BuildContext context) async {
  await DeleteFixBottomSheet.show<void>(
    context: context,
    child: const _FailureLogSheet(),
  );
}

class _FailureLogSheet extends StatefulWidget {
  const _FailureLogSheet();

  @override
  State<_FailureLogSheet> createState() => _FailureLogSheetState();
}

class _FailureLogSheetState extends State<_FailureLogSheet> {
  FailureRecord? _expanded;

  Future<void> _copy({required bool includeResolved}) async {
    final String text = await AgentDiagnosticBundle.buildClipboardBundle(
      includeResolvedAndStale: includeResolved,
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          includeResolved
              ? '전체 기록 + errors.log·ai.log·AI 대화 요약을 복사했어요.'
              : '미해결(open) + errors.log·ai.log·AI 대화 요약을 복사했어요.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: FailureLogStore.instance,
      builder: (BuildContext _, _) {
        final List<FailureRecord> rows = FailureLogStore.instance.records;
        return DeleteFixDraggableSheet(
          scrollBuilder: (BuildContext ctx, ScrollController scroll) {
            return Container(
              decoration: const BoxDecoration(
                color: Color(0xFFF4FAFF),
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: Column(
                children: <Widget>[
                  const SizedBox(height: 8),
                  Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                    child: Row(
                      children: <Widget>[
                        const Expanded(
                          child: Text(
                            '실패 · 오류 기록',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: () => _copy(includeResolved: false),
                          icon: const Icon(Icons.copy_all_rounded, size: 18),
                          label: const Text('미해결만 복사'),
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton(
                          onPressed: () => _copy(includeResolved: true),
                          child: const Text('전체 복사'),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      '재설치·빌드·내부 오류가 여기에 쌓여요. 「미해결만 복사」는 실패 기록뿐 아니라 '
                      'errors.log·ai.log 꼬리와 저장된 AI 대화 요약도 함께 넣습니다. '
                      'Delete Fix를 업데이트하면 이전 버전에서 열린 기록은 자동으로「만료(stale)」되어 '
                      '미해결 복사에서 빠져요.',
                      style: TextStyle(fontSize: 13, color: Colors.grey.shade800),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () async {
                          await FailureLogStore.instance
                              .deleteResolvedAndStale();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('해결됨·만료 항목을 삭제했어요.'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        },
                        icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                        label: const Text('해결됨·만료 항목 삭제'),
                      ),
                    ),
                  ),
                  Expanded(
                    child: rows.isEmpty
                        ? Center(
                            child: Text(
                              '아직 기록된 실패가 없어요.',
                              style: TextStyle(color: Colors.grey.shade700),
                            ),
                          )
                        : ListView.builder(
                            controller: scroll,
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                            itemCount: rows.length,
                            itemBuilder: (BuildContext _, int i) {
                              final FailureRecord r = rows[i];
                              final bool isExpanded = _expanded?.id == r.id;
                              final bool open = r.isActiveForAgentCopy;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: DeleteFixCollapsibleCard(
                                  expanded: isExpanded,
                                  onToggle: () {
                                    setState(() {
                                      _expanded =
                                          isExpanded ? null : r;
                                    });
                                  },
                                  leading: Icon(
                                    open
                                        ? Icons.error_outline_rounded
                                        : r.status ==
                                                FailureRecordStatus.resolved
                                            ? Icons.check_circle_outline_rounded
                                            : Icons.schedule_rounded,
                                    color: open
                                        ? Colors.red.shade700
                                        : Colors.grey.shade600,
                                  ),
                                  title: Text(
                                    r.title,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 15,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${r.subtitle} · ${_statusLabel(r.status)}',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  children: <Widget>[
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                          16, 0, 16, 12),
                                      child: SelectableText(
                                        r.body,
                                        style: const TextStyle(
                                          fontFamily: 'Menlo',
                                          fontSize: 11,
                                        ),
                                      ),
                                    ),
                                    if (r.staleNote != null)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 16),
                                        child: Text(
                                          r.staleNote!,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Colors.orange.shade900,
                                          ),
                                        ),
                                      ),
                                    OverflowBar(
                                      alignment: MainAxisAlignment.end,
                                      spacing: 8,
                                      overflowSpacing: 8,
                                      children: <Widget>[
                                        if (open) ...<Widget>[
                                          TextButton(
                                            onPressed: () async {
                                              await FailureLogStore.instance
                                                  .markResolved(
                                                r.id,
                                                note: '사용자가 해결됨으로 표시',
                                              );
                                            },
                                            child: const Text('해결됨'),
                                          ),
                                        ],
                                        TextButton(
                                          onPressed: () async {
                                            await FailureLogStore.instance
                                                .markStale(
                                              r.id,
                                              note: '사용자가 더 이상 문제 아님(만료)',
                                            );
                                          },
                                          child: const Text('만료'),
                                        ),
                                        TextButton(
                                          onPressed: () async {
                                            await FailureLogStore.instance
                                                .deleteRecord(r.id);
                                          },
                                          child: Text(
                                            '삭제',
                                            style: TextStyle(
                                              color: Colors.red.shade800,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  static String _statusLabel(FailureRecordStatus s) {
    switch (s) {
      case FailureRecordStatus.open:
        return '미해결';
      case FailureRecordStatus.resolved:
        return '해결됨';
      case FailureRecordStatus.stale:
        return '만료(앱업데이트 등)';
    }
  }
}
