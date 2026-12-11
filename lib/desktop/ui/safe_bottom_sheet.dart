import 'package:flutter/material.dart';

/// Modal bottom sheets with an **isolated** [PageStorageBucket] so scroll
/// offsets (double) never collide with expansion state (bool).
class DeleteFixBottomSheet {
  DeleteFixBottomSheet._();

  static Future<T?> show<T>({
    required BuildContext context,
    required Widget child,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => child,
    );
  }
}

/// Standard [DraggableScrollableSheet] used across Delete Fix — always wraps
/// scroll content in a fresh page-storage bucket.
class DeleteFixDraggableSheet extends StatelessWidget {
  const DeleteFixDraggableSheet({
    super.key,
    required this.scrollBuilder,
    this.initialChildSize = 0.88,
    this.maxChildSize = 0.95,
    this.minChildSize = 0.45,
    this.expand = false,
  });

  final Widget Function(BuildContext context, ScrollController scroll)
      scrollBuilder;
  final double initialChildSize;
  final double maxChildSize;
  final double minChildSize;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: initialChildSize,
      maxChildSize: maxChildSize,
      minChildSize: minChildSize,
      expand: expand,
      builder: (BuildContext ctx, ScrollController scroll) {
        return PageStorage(
          bucket: PageStorageBucket(),
          child: scrollBuilder(ctx, scroll),
        );
      },
    );
  }
}

/// Collapsible row **without** [ExpansionTile] / [PageStorageKey] — safe inside
/// [ListView] driven by [DraggableScrollableSheet].
class DeleteFixCollapsibleCard extends StatelessWidget {
  const DeleteFixCollapsibleCard({
    super.key,
    required this.expanded,
    required this.onToggle,
    required this.leading,
    required this.title,
    this.subtitle,
    required this.children,
  });

  final bool expanded;
  final VoidCallback onToggle;
  final Widget leading;
  final Widget title;
  final Widget? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ListTile(
            onTap: onToggle,
            leading: leading,
            title: title,
            subtitle: subtitle,
            trailing: Icon(
              expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
            ),
          ),
          if (expanded) ...children,
        ],
      ),
    );
  }
}
