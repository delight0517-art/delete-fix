import 'package:flutter/material.dart';

/// Secondary actions (command copy, folders) — hidden under **더 보기**.
class PlatformDeliveryAdvancedAction {
  const PlatformDeliveryAdvancedAction({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.enabled = true,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool enabled;
}

/// **보내기** vs **내 기기** × iOS / Android — two primary buttons per platform.
class PlatformDeliveryPanel extends StatelessWidget {
  const PlatformDeliveryPanel({
    super.key,
    required this.busy,
    this.hasIos = false,
    this.hasAndroid = true,
    this.androidDeviceConnected = false,
    this.iosMyDeviceEnabled = true,
    this.androidMyDeviceEnabled = true,
    this.iosDeviceHint,
    this.onIosSend,
    this.onIosMyDevice,
    this.onAndroidSend,
    this.onAndroidMyDevice,
    this.advancedActions = const <PlatformDeliveryAdvancedAction>[],
  });

  final bool busy;
  final bool hasIos;
  final bool hasAndroid;
  final bool androidDeviceConnected;
  final bool iosMyDeviceEnabled;
  final bool androidMyDeviceEnabled;
  final String? iosDeviceHint;
  final VoidCallback? onIosSend;
  final VoidCallback? onIosMyDevice;
  final VoidCallback? onAndroidSend;
  final VoidCallback? onAndroidMyDevice;
  final List<PlatformDeliveryAdvancedAction> advancedActions;

  @override
  Widget build(BuildContext context) {
    final List<Widget> rows = <Widget>[];
    if (hasIos && onIosSend != null && onIosMyDevice != null) {
      rows.add(
        _PlatformDeliveryRow(
          busy: busy,
          platformLabel: 'iPhone',
          platformIcon: Icons.phone_iphone_rounded,
          accent: Colors.indigo.shade700,
          sendLabel: '보내기',
          sendSubtitle: 'TestFlight 등',
          myDeviceLabel: '내 기기',
          myDeviceSubtitle: iosDeviceHint ?? 'USB · Terminal',
          myDeviceEnabled: iosMyDeviceEnabled,
          onSend: onIosSend!,
          onMyDevice: onIosMyDevice!,
        ),
      );
    }
    if (hasAndroid && onAndroidSend != null && onAndroidMyDevice != null) {
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 10));
      rows.add(
        _PlatformDeliveryRow(
          busy: busy,
          platformLabel: 'Android',
          platformIcon: Icons.android_rounded,
          accent: Colors.green.shade700,
          sendLabel: '보내기',
          sendSubtitle: '카톡 APK',
          myDeviceLabel: '내 기기',
          myDeviceSubtitle: androidDeviceConnected
              ? 'USB · adb'
              : 'USB · adb (연결 확인)',
          myDeviceEnabled: androidMyDeviceEnabled,
          onSend: onAndroidSend!,
          onMyDevice: onAndroidMyDevice!,
        ),
      );
    }

    if (rows.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '배포',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: Colors.grey.shade700,
            letterSpacing: 0.3,
          ),
        ),
        const SizedBox(height: 6),
        ...rows,
        if (advancedActions.isNotEmpty) ...<Widget>[
          const SizedBox(height: 4),
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 4),
              title: Text(
                '더 보기 (명령 복사 · 폴더)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade700,
                ),
              ),
              children: <Widget>[
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: advancedActions
                      .map(
                        (PlatformDeliveryAdvancedAction a) =>
                            OutlinedButton.icon(
                          onPressed: busy || !a.enabled ? null : a.onPressed,
                          icon: Icon(a.icon, size: 16),
                          label: Text(a.label),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            textStyle: const TextStyle(fontSize: 11),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _PlatformDeliveryRow extends StatelessWidget {
  const _PlatformDeliveryRow({
    required this.busy,
    required this.platformLabel,
    required this.platformIcon,
    required this.accent,
    required this.sendLabel,
    required this.sendSubtitle,
    required this.myDeviceLabel,
    required this.myDeviceSubtitle,
    this.myDeviceEnabled = true,
    required this.onSend,
    required this.onMyDevice,
  });

  final bool busy;
  final String platformLabel;
  final IconData platformIcon;
  final Color accent;
  final String sendLabel;
  final String sendSubtitle;
  final String myDeviceLabel;
  final String myDeviceSubtitle;
  final bool myDeviceEnabled;
  final VoidCallback onSend;
  final VoidCallback onMyDevice;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(platformIcon, size: 20, color: accent),
              const SizedBox(width: 8),
              Text(
                platformLabel,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                  color: accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _DeliveryModeButton(
                  busy: busy,
                  icon: Icons.ios_share_rounded,
                  title: sendLabel,
                  subtitle: sendSubtitle,
                  filled: false,
                  accent: accent,
                  onPressed: onSend,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _DeliveryModeButton(
                  busy: busy,
                  enabled: myDeviceEnabled,
                  icon: Icons.phonelink_setup_rounded,
                  title: myDeviceLabel,
                  subtitle: myDeviceSubtitle,
                  filled: true,
                  accent: accent,
                  onPressed: onMyDevice,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DeliveryModeButton extends StatelessWidget {
  const _DeliveryModeButton({
    required this.busy,
    this.enabled = true,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.filled,
    required this.accent,
    required this.onPressed,
  });

  final bool busy;
  final bool enabled;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool filled;
  final Color accent;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final Widget iconWidget = busy
        ? SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: filled ? Colors.white : accent,
            ),
          )
        : Icon(icon, size: 18);

    final Widget child = Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        iconWidget,
        const SizedBox(height: 4),
        Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 12,
            color: filled ? Colors.white : accent,
          ),
        ),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 9,
            height: 1.2,
            color: filled ? Colors.white70 : Colors.grey.shade600,
          ),
        ),
      ],
    );

    if (filled) {
      return FilledButton(
        onPressed: busy || !enabled ? null : onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        child: child,
      );
    }
    return OutlinedButton(
      onPressed: busy || !enabled ? null : onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: accent,
        side: BorderSide(color: accent.withValues(alpha: 0.5)),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: child,
    );
  }
}
