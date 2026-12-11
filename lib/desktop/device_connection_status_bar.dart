import 'package:flutter/material.dart';

import '../l10n/delete_fix_strings.dart';
import 'device_connection_monitor.dart';

/// Green / red / blue connection pill for iPhone tab + AppBar.
class DeviceConnectionStatusBar extends StatelessWidget {
  const DeviceConnectionStatusBar({
    super.key,
    required this.strings,
    required this.status,
    this.deviceName,
    this.wirelessConnected = false,
    this.compact = false,
    this.onRefresh,
  });

  final DeleteFixStrings strings;
  final DeviceLinkStatus status;
  final String? deviceName;
  final bool wirelessConnected;
  final bool compact;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final _Style s = _styleFor(status);
    final String label = _label(strings, status, deviceName, wirelessConnected);

    final Widget dot = Container(
      width: compact ? 7 : 10,
      height: compact ? 7 : 10,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: s.dot,
        boxShadow: status == DeviceLinkStatus.connected
            ? <BoxShadow>[
                BoxShadow(color: s.dot.withValues(alpha: 0.45), blurRadius: 4),
              ]
            : null,
      ),
    );

    final Widget text = Text(
      label,
      style: TextStyle(
        fontSize: compact ? 12 : 14,
        fontWeight: FontWeight.w800,
        color: s.fg,
        height: 1.2,
      ),
      maxLines: compact ? 1 : 2,
      overflow: TextOverflow.ellipsis,
    );

    final Widget row = Row(
      mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
      children: <Widget>[
        dot,
        SizedBox(width: compact ? 6 : 10),
        if (compact) Flexible(child: text) else Expanded(child: text),
        if (status == DeviceLinkStatus.disconnected &&
            onRefresh != null) ...<Widget>[
          const SizedBox(width: 8),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: s.fg,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            ),
            onPressed: onRefresh,
            child: Text(
              strings.deviceLinkRefresh,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
            ),
          ),
        ],
      ],
    );

    return Material(
      color: s.bg,
      borderRadius: BorderRadius.circular(compact ? 20 : 12),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 10 : 14,
          vertical: compact ? 5 : 10,
        ),
        child: row,
      ),
    );
  }

  String _label(
    DeleteFixStrings strings,
    DeviceLinkStatus status,
    String? name,
    bool wirelessConnected,
  ) {
    final String n = (name ?? '').trim();
    switch (status) {
      case DeviceLinkStatus.connected:
        if (wirelessConnected) {
          return n.isEmpty
              ? strings.deviceLinkWirelessConnected
              : strings.deviceLinkWirelessConnectedNamed(n);
        }
        return n.isEmpty
            ? strings.deviceLinkConnected
            : strings.deviceLinkConnectedNamed(n);
      case DeviceLinkStatus.disconnected:
        return strings.deviceLinkDisconnected;
      case DeviceLinkStatus.checking:
        return strings.deviceLinkChecking;
      case DeviceLinkStatus.recovering:
        return strings.deviceLinkRecovering;
      case DeviceLinkStatus.unknown:
        return strings.deviceLinkUnknown;
    }
  }

  _Style _styleFor(DeviceLinkStatus status) {
    switch (status) {
      case DeviceLinkStatus.connected:
        return _Style(
          bg: Colors.green.shade50,
          fg: Colors.green.shade900,
          dot: Colors.green.shade600,
          border: Colors.green.shade300,
        );
      case DeviceLinkStatus.disconnected:
        return _Style(
          bg: Colors.red.shade50,
          fg: Colors.red.shade900,
          dot: Colors.red.shade700,
          border: Colors.red.shade300,
        );
      case DeviceLinkStatus.checking:
        return _Style(
          bg: Colors.blue.shade50,
          fg: Colors.blue.shade900,
          dot: Colors.blue.shade600,
          border: Colors.blue.shade200,
        );
      case DeviceLinkStatus.recovering:
        return _Style(
          bg: Colors.amber.shade50,
          fg: Colors.amber.shade900,
          dot: Colors.amber.shade700,
          border: Colors.amber.shade300,
        );
      case DeviceLinkStatus.unknown:
        return _Style(
          bg: Colors.grey.shade100,
          fg: Colors.grey.shade800,
          dot: Colors.grey.shade500,
          border: Colors.grey.shade300,
        );
    }
  }
}

class _Style {
  const _Style({
    required this.bg,
    required this.fg,
    required this.dot,
    required this.border,
  });

  final Color bg;
  final Color fg;
  final Color dot;
  final Color border;
}
