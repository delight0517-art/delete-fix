import 'dart:async';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';

import 'app_build_identity.dart';
import 'deploy_backlog_sheet.dart';
import 'deploy_backlog_window_launcher.dart';
import 'deploy_track_store.dart';
import 'unified_scan_coordinator.dart';
import 'delete_fix_ui_theme.dart';

/// Pushes a near full-screen route so the deploy list uses most of the display.
Future<void> showDeployBacklogExpandedPage(
  BuildContext context, {
  required Future<void> Function() onRefreshSources,
  required String? iphoneDeviceId,
  String? iphoneDeviceName,
  DeployPlatform? initialPlatform,
}) async {
  await DeployTrackStore.instance.load();
  if (!context.mounted) return;
  await Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (BuildContext ctx) => DeployBacklogWindowScreen(
        standaloneWindow: false,
        onRefreshSources: onRefreshSources,
        spec: DeployBacklogWindowSpec(
          iphoneDeviceId: iphoneDeviceId,
          iphoneDeviceName: iphoneDeviceName,
          initialPlatform: initialPlatform?.name,
        ),
      ),
    ),
  );
}

/// Full-window **Update all apps** UI (secondary engine or pushed route).
class DeployBacklogWindowScreen extends StatefulWidget {
  const DeployBacklogWindowScreen({
    super.key,
    required this.spec,
    this.standaloneWindow = false,
    this.onRefreshSources,
  });

  final DeployBacklogWindowSpec spec;
  final bool standaloneWindow;
  final Future<void> Function()? onRefreshSources;

  @override
  State<DeployBacklogWindowScreen> createState() =>
      _DeployBacklogWindowScreenState();
}

class _DeployBacklogWindowScreenState extends State<DeployBacklogWindowScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(_initialScan());
  }

  Future<void> _initialScan() async {
    await UnifiedScanCoordinator.instance.refresh(
      refreshDeployBacklog: true,
      force: true,
    );
    if (mounted) setState(() {});
  }

  Future<void> _refreshSources() async {
    if (widget.onRefreshSources != null) {
      await widget.onRefreshSources!();
    } else {
      await UnifiedScanCoordinator.instance.refresh(
        refreshDeployBacklog: true,
        force: true,
      );
    }
    if (mounted) setState(() {});
  }

  DeployPlatform? _initialPlatform() {
    final String? name = widget.spec.initialPlatform;
    if (name == null || name.isEmpty) return null;
    for (final DeployPlatform p in DeployPlatform.values) {
      if (p.name == name) return p;
    }
    return null;
  }

  Future<void> _closeSurface() async {
    if (widget.standaloneWindow) {
      try {
        final WindowController c = await WindowController.fromCurrentEngine();
        await c.hide();
      } catch (_) {
        // ignore
      }
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: deleteFixTheme(),
      child: Scaffold(
        backgroundColor: kDeployBacklogSurface,
        appBar: AppBar(
          title: const Text('앱 일괄 업데이트'),
          backgroundColor: Colors.white,
          foregroundColor: const Color(0xFF1A237E),
          surfaceTintColor: Colors.transparent,
          leading: widget.standaloneWindow
              ? IconButton(
                  tooltip: '창 닫기',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: _closeSurface,
                )
              : null,
          actions: <Widget>[
            const Padding(
              padding: EdgeInsets.only(right: 8),
              child: Center(child: AppBuildIdentityFooter(dense: true)),
            ),
            if (!widget.standaloneWindow)
              IconButton(
                tooltip: '닫기',
                icon: const Icon(Icons.close_rounded),
                onPressed: _closeSurface,
              ),
          ],
        ),
        body: ColoredBox(
          color: kDeployBacklogSurface,
          child: DeployBacklogPanel(
            onRefreshSources: _refreshSources,
            iphoneDeviceId: widget.spec.iphoneDeviceId,
            iphoneDeviceName: widget.spec.iphoneDeviceName,
            initialPlatform: _initialPlatform(),
            presentation: DeployBacklogPresentation.window,
          ),
        ),
      ),
    );
  }
}
