import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';

import 'build_shortcut.dart';
import 'build_shortcuts_runner.dart';
import 'build_shortcuts_store.dart';

/// Compact **build shortcut** dock below 「Update all apps」.
class BuildShortcutsStrip extends StatelessWidget {
  const BuildShortcutsStrip({
    super.key,
    required this.defaultPlatform,
    required this.onRunShortcut,
    required this.onOpenWindow,
  });

  final BuildShortcutPlatform defaultPlatform;
  final Future<void> Function(BuildShortcut shortcut) onRunShortcut;
  final VoidCallback onOpenWindow;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: BuildShortcutsStore.instance,
      builder: (BuildContext context, Widget? _) {
        final List<BuildShortcut> items = BuildShortcutsStore.instance.items;
        return DropTarget(
          onDragDone: (DropDoneDetails d) async {
            if (d.files.isEmpty) return;
            final BuildShortcutPlatform platform =
                await _pickPlatform(context) ?? defaultPlatform;
            final BuildShortcut? added =
                await BuildShortcutsStore.instance.addFromDroppedPath(
              droppedPath: d.files.first.path,
              platform: platform,
            );
            if (added == null && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  behavior: SnackBarBehavior.floating,
                  content: Text('프로젝트 폴더를 인식하지 못했어요.'),
                ),
              );
            }
          },
          child: Material(
            color: Colors.deepPurple.shade50,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.bolt_rounded,
                        color: Colors.deepPurple.shade800,
                        size: 22,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          items.isEmpty
                              ? '빌드 바로가기 — 폴더를 끌어다 놓거나 ⚡로 추가'
                              : '빌드 바로가기 ${items.length}개 — 탭하면 폰에 설치',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                            color: Colors.deepPurple.shade900,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: onOpenWindow,
                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                        label: const Text('별도 창'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: Colors.deepPurple.shade800,
                        ),
                      ),
                    ],
                  ),
                  if (items.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 88,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 10),
                        itemBuilder: (BuildContext context, int i) {
                          final BuildShortcut s = items[i];
                          final bool busy =
                              BuildShortcutsRunner.isProjectBusy(s.projectRoot);
                          return _MiniTile(
                            shortcut: s,
                            busy: busy,
                            onTap: busy ? null : () => onRunShortcut(s),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static Future<BuildShortcutPlatform?> _pickPlatform(BuildContext ctx) async {
    return showDialog<BuildShortcutPlatform>(
      context: ctx,
      builder: (BuildContext dCtx) => AlertDialog(
        title: const Text('설치 대상'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (final BuildShortcutPlatform p in BuildShortcutPlatform.values)
              ListTile(
                title: Text(p.label),
                onTap: () => Navigator.pop(dCtx, p),
              ),
          ],
        ),
      ),
    );
  }
}

class _MiniTile extends StatelessWidget {
  const _MiniTile({
    required this.shortcut,
    required this.busy,
    required this.onTap,
  });

  final BuildShortcut shortcut;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 64,
        child: Column(
          children: <Widget>[
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.deepPurple.shade100),
              ),
              child: busy
                  ? const Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : Center(
                      child: Text(
                        shortcut.label.characters.first.toUpperCase(),
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 20,
                          color: Colors.deepPurple.shade500,
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: 4),
            Text(
              shortcut.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}
