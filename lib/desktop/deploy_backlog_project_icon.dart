import 'package:flutter/material.dart';

import 'app_icon_resolver.dart';
import 'deploy_track_store.dart';

/// Small project icon for deploy backlog rows (from assets or built .app).
class DeployBacklogProjectIcon extends StatelessWidget {
  const DeployBacklogProjectIcon({
    super.key,
    required this.projectRoot,
    required this.platform,
    this.macBuiltAppPath,
    this.size = 40,
  });

  final String projectRoot;
  final DeployPlatform platform;
  final String? macBuiltAppPath;
  final double size;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ImageProvider?>(
      future: _load(),
      builder: (BuildContext context, AsyncSnapshot<ImageProvider?> snap) {
        final Widget fallback = Icon(
          _fallbackIcon(),
          size: size * 0.55,
          color: Colors.blueGrey.shade600,
        );
        if (snap.connectionState != ConnectionState.done) {
          return SizedBox(
            width: size,
            height: size,
            child: Center(
              child: SizedBox(
                width: size * 0.45,
                height: size * 0.45,
                child: const CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        final ImageProvider? img = snap.data;
        if (img == null) {
          return SizedBox(
            width: size,
            height: size,
            child: fallback,
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image(
            image: img,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => fallback,
          ),
        );
      },
    );
  }

  Future<ImageProvider?> _load() async {
    if (platform == DeployPlatform.mac &&
        macBuiltAppPath != null &&
        macBuiltAppPath!.isNotEmpty) {
      return AppIconResolver.launcherImageForMacApp(
        bundlePath: macBuiltAppPath!,
        cacheKey: 'backlog_mac_$macBuiltAppPath',
      );
    }
    final bytes = await AppIconResolver.projectIconBytes(projectRoot);
    if (bytes == null) return null;
    return MemoryImage(bytes);
  }

  IconData _fallbackIcon() {
    switch (platform) {
      case DeployPlatform.iphone:
        return Icons.phone_iphone_rounded;
      case DeployPlatform.mac:
        return Icons.desktop_mac_rounded;
      case DeployPlatform.android:
        return Icons.android_rounded;
      case DeployPlatform.website:
        return Icons.language_rounded;
    }
  }
}
