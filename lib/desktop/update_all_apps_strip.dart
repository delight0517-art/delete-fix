import 'package:flutter/material.dart';

import 'deploy_backlog_service.dart';
import 'deploy_track_store.dart';
import 'website_deploy_prefs.dart';

/// Top-of-home control: **Update all apps** → platform pick + rebuild queue.
class UpdateAllAppsStrip extends StatelessWidget {
  const UpdateAllAppsStrip({
    super.key,
    required this.onOpenHub,
    required this.onOpenHubForPlatform,
  });

  final VoidCallback onOpenHub;
  final void Function(DeployPlatform platform) onOpenHubForPlatform;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: DeployBacklogService.instance,
      builder: (BuildContext context, Widget? _) {
        return FutureBuilder<bool>(
          future: WebsiteDeployPrefs.getFeatureEnabled(),
          builder: (BuildContext context, AsyncSnapshot<bool> webSnap) {
            final bool websiteOn = webSnap.data ?? true;
            return _buildStrip(context, websiteOn: websiteOn);
          },
        );
      },
    );
  }

  Widget _buildStrip(BuildContext context, {required bool websiteOn}) {
    final DeployBacklogService svc = DeployBacklogService.instance;
    final int needs = svc.needsDeployCount;
    final int iphone = svc.countForPlatform(DeployPlatform.iphone);
    final int mac = svc.countForPlatform(DeployPlatform.mac);
    final int android = svc.countForPlatform(DeployPlatform.android);
    final int website = svc.countForPlatform(DeployPlatform.website);

    return Material(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: Colors.grey.shade200),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: <Widget>[
            Icon(
              Icons.system_update_alt_rounded,
              color: Colors.indigo.shade700,
              size: 20,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                needs > 0 ? 'Update all apps · $needs' : 'Update all apps',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: Colors.grey.shade900,
                    ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    _PlatformChip(
                      label: 'iPhone',
                      icon: Icons.phone_iphone_rounded,
                      count: iphone,
                      onPressed: () =>
                          onOpenHubForPlatform(DeployPlatform.iphone),
                    ),
                    const SizedBox(width: 6),
                    _PlatformChip(
                      label: 'Mac',
                      icon: Icons.desktop_mac_rounded,
                      count: mac,
                      onPressed: () =>
                          onOpenHubForPlatform(DeployPlatform.mac),
                    ),
                    const SizedBox(width: 6),
                    _PlatformChip(
                      label: 'Android',
                      icon: Icons.android_rounded,
                      count: android,
                      onPressed: () =>
                          onOpenHubForPlatform(DeployPlatform.android),
                    ),
                    if (websiteOn) ...<Widget>[
                      const SizedBox(width: 6),
                      _PlatformChip(
                        label: 'Web',
                        icon: Icons.language_rounded,
                        count: website,
                        onPressed: () => onOpenHubForPlatform(
                          DeployPlatform.website,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Badge(
              isLabelVisible: needs > 0,
              label: Text('$needs'),
              child: FilledButton(
                onPressed: onOpenHub,
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.indigo.shade700,
                  foregroundColor: Colors.white,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  minimumSize: const Size(0, 34),
                ),
                child: Text(needs > 0 ? '열기' : '열기'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlatformChip extends StatelessWidget {
  const _PlatformChip({
    required this.label,
    required this.icon,
    required this.count,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final int count;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Badge(
      isLabelVisible: count > 0,
      label: Text('$count', style: const TextStyle(fontSize: 9)),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 16, color: Colors.grey.shade700),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                  color: Colors.grey.shade800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
