import 'package:flutter/material.dart';

/// Big picture of what you can drop where: **install** files go in the top
/// area; **script** files are shown as “go to the app row below” so users
/// don’t have to read a wall of text.
class DropKindTiles extends StatelessWidget {
  const DropKindTiles({
    super.key,
    required this.compact,
    this.showCaption = true,
    this.showCommandAsOwnRowHint = true,
  });

  final bool compact;
  final bool showCaption;
  /// If true, the orange “.command” type is not mixed with install tiles;
  /// we show a separate “drop on app row” strip (clearer for young kids).
  final bool showCommandAsOwnRowHint;

  static const List<_Kind> _installKinds = <_Kind>[
    _Kind(
      label: '.ipa',
      hint: '앱 꾸러미',
      icon: Icons.archive_rounded,
      fg: Color(0xFF1565C0),
      bg: Color(0xFFE3F2FD),
    ),
    _Kind(
      label: '.app',
      hint: '앱 한 덩어리',
      icon: Icons.apps_rounded,
      fg: Color(0xFF2E7D32),
      bg: Color(0xFFE8F5E9),
    ),
    _Kind(
      label: 'Flutter',
      hint: '만든 앱 폴더',
      icon: Icons.folder_special_rounded,
      fg: Color(0xFF0277BD),
      bg: Color(0xFFE1F5FE),
    ),
  ];

  static const _Kind _commandKind = _Kind(
    label: '.command',
    hint: '자동 실행 글',
    icon: Icons.terminal_rounded,
    fg: Color(0xFFEF6C00),
    bg: Color(0xFFFFF3E0),
  );

  @override
  Widget build(BuildContext context) {
    final double iconSize = compact ? 26 : 44;
    final EdgeInsets pad = EdgeInsets.symmetric(
      horizontal: compact ? 10 : 16,
      vertical: compact ? 8 : 14,
    );
    final List<_Kind> kinds = showCommandAsOwnRowHint
        ? _installKinds
        : <_Kind>[..._installKinds, _commandKind];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: compact ? 8 : 12,
          runSpacing: compact ? 8 : 12,
          alignment: WrapAlignment.start,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: kinds.map((_Kind k) {
            return Tooltip(
              message: k.hint,
              child: Container(
                padding: pad,
                decoration: BoxDecoration(
                  color: k.bg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: k.fg.withValues(alpha: 0.35)),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: k.fg.withValues(alpha: 0.08),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(k.icon, size: iconSize, color: k.fg),
                    SizedBox(height: compact ? 4 : 6),
                    Text(
                      k.label,
                      style: TextStyle(
                        fontSize: compact ? 11 : 13,
                        fontWeight: FontWeight.w800,
                        color: k.fg,
                        fontFamily: 'Menlo',
                      ),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
        if (showCommandAsOwnRowHint) ...<Widget>[
          SizedBox(height: compact ? 10 : 14),
          ScriptAttachHintBar(compact: compact),
        ],
        if (showCaption) ...<Widget>[
          SizedBox(height: compact ? 8 : 12),
          Row(
            children: <Widget>[
              Icon(Icons.swipe_rounded,
                  size: compact ? 18 : 22, color: Colors.lightBlue.shade700),
              SizedBox(width: compact ? 6 : 8),
              Expanded(
                child: Text(
                  compact
                      ? '위 세 칸은 여기(맨 위)로 끌어오기'
                      : '위 세 가지는 창 위쪽으로 놓기',
                  style: TextStyle(
                    fontSize: compact ? 12 : 15,
                    fontWeight: FontWeight.w700,
                    color: Colors.lightBlue.shade900,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Strong visual: terminal file → arrow → app row (words stay tiny).
class ScriptAttachHintBar extends StatelessWidget {
  const ScriptAttachHintBar({super.key, required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final double iconSz = compact ? 30 : 40;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 14,
        vertical: compact ? 10 : 14,
      ),
      decoration: BoxDecoration(
        color: Colors.deepOrange.shade50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.deepOrange.shade200, width: 2),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.terminal_rounded,
              size: iconSz, color: Colors.deepOrange.shade800),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Icon(Icons.arrow_downward_rounded,
                size: compact ? 22 : 28, color: Colors.deepOrange.shade700),
          ),
          Icon(Icons.smartphone_rounded,
              size: iconSz, color: Colors.deepOrange.shade800),
          SizedBox(width: compact ? 8 : 12),
          Expanded(
            child: Text(
              compact
                  ? '실행 파일·한 앱용 폴더 → 줄 위 / 상위 폴더 → 창 빈 곳'
                  : '실행 파일(.command)과 한 앱용 코드 폴더는\n아래 앱 줄 위로 놓기 · 상위 폴더(여러 앱)는 창 빈 곳',
              style: TextStyle(
                fontSize: compact ? 13 : 15,
                fontWeight: FontWeight.w800,
                color: Colors.deepOrange.shade900,
                height: compact ? 1.2 : 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Kind {
  const _Kind({
    required this.label,
    required this.hint,
    required this.icon,
    required this.fg,
    required this.bg,
  });
  final String label;
  final String hint;
  final IconData icon;
  final Color fg;
  final Color bg;
}
