import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';

import 'app_build_identity.dart';
import 'app_icon_resolver.dart';
import 'jobs.dart';
import 'launcher_ipc.dart';
import 'launcher_polling.dart';
import 'mac_app_store.dart';
import 'mac_apps.dart';

/// Full-screen launcher grid for installed Mac apps (icons + names + 실행).
class MacAppLauncherScreen extends StatefulWidget {
  const MacAppLauncherScreen({super.key}) : ipcChild = false;

  /// Separate macOS window — syncs with main window via [LauncherIpc].
  const MacAppLauncherScreen.ipcChild({super.key}) : ipcChild = true;

  final bool ipcChild;

  @override
  State<MacAppLauncherScreen> createState() => _MacAppLauncherScreenState();
}

class _MacAppLauncherScreenState extends State<MacAppLauncherScreen> {
  final TextEditingController _query = TextEditingController();

  LauncherPolling? _ipcPoll;
  String? _lastSnapshotFingerprint;
  List<MacApp> _ipcApps = <MacApp>[];
  bool _ipcScanning = false;

  @override
  void initState() {
    super.initState();
    if (!widget.ipcChild) {
      MacAppStore.instance.addListener(_onStore);
    } else {
      _ipcPoll = LauncherPolling(
        interval: const Duration(seconds: 2),
        refresh: _refreshFromMain,
      )..resume();
      unawaited(_ipcPoll!.bindCurrentWindow());
    }
    _query.addListener(() => setState(() {}));
  }

  Future<void> _refreshFromMain() async {
    try {
      final Map<String, dynamic> snap =
          await LauncherIpcClient.instance.getMacSnapshot();
      if (!mounted || _ipcPoll?.isRunning != true) return;
      final String fingerprint = jsonEncode(snap);
      if (fingerprint == _lastSnapshotFingerprint) return;
      _lastSnapshotFingerprint = fingerprint;
      setState(() {
        _ipcApps = macAppsFromSnapshot(snap);
        _ipcScanning = macSnapshotScanning(snap);
      });
    } on WindowChannelException catch (_) {
      // Keep the last good snapshot until the main window is reachable again.
    } catch (_) {
      // Keep the last good snapshot until the main window is reachable again.
    }
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    if (_ipcPoll != null) unawaited(_ipcPoll!.disposeCurrentWindowHandler());
    if (!widget.ipcChild) {
      MacAppStore.instance.removeListener(_onStore);
    }
    _query.dispose();
    super.dispose();
  }

  List<MacApp> _sourceApps() {
    return widget.ipcChild ? _ipcApps : MacAppStore.instance.apps;
  }

  bool _storeScanning() {
    return widget.ipcChild ? _ipcScanning : MacAppStore.instance.scanning;
  }

  List<MacApp> _filtered(List<MacApp> all) {
    final String q = _query.text.trim().toLowerCase();
    if (q.isEmpty) return all;
    return all.where((MacApp a) {
      return a.name.toLowerCase().contains(q) ||
          (a.bundleId ?? '').toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _closeSurface() async {
    if (widget.ipcChild) {
      _ipcPoll?.pause();
      try {
        final WindowController c = await WindowController.fromCurrentEngine();
        await c.hide();
      } catch (_) {/* ignore */}
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final List<MacApp> apps = _filtered(_sourceApps());

    return Scaffold(
      backgroundColor: const Color(0xFFF0F4F8),
      appBar: AppBar(
        title: Text(widget.ipcChild ? '앱 형식으로 보기 · Mac (별도 창)' : '앱 형식으로 보기 · Mac'),
        actions: <Widget>[
          IconButton(
            tooltip: '닫기',
            onPressed: () => unawaited(_closeSurface()),
            icon: const Icon(Icons.close_rounded),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(84),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const AppBuildIdentityFooter(dense: true),
                const SizedBox(height: 8),
                TextField(
                  controller: _query,
                  decoration: InputDecoration(
                    hintText: '검색',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      body: apps.isEmpty
          ? Center(
              child: Text(
                _storeScanning()
                    ? 'Mac 앱 목록을 읽는 중…'
                    : '앱이 없어요. Mac 탭에서 목록이 채워질 때까지 기다리거나\n전체 스캔을 한 번 실행해 주세요.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey.shade700),
              ),
            )
          : LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final int cols =
                    (constraints.maxWidth / 120).floor().clamp(3, 12);
                return GridView.builder(
                  padding: const EdgeInsets.all(20),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisSpacing: 18,
                    crossAxisSpacing: 14,
                    childAspectRatio: 0.85,
                  ),
                  itemCount: apps.length,
                  itemBuilder: (BuildContext context, int index) {
                    return _MacTile(
                      app: apps[index],
                      ipcChild: widget.ipcChild,
                    );
                  },
                );
              },
            ),
    );
  }
}

class _MacTile extends StatefulWidget {
  const _MacTile({
    required this.app,
    required this.ipcChild,
  });

  final MacApp app;
  final bool ipcChild;

  @override
  State<_MacTile> createState() => _MacTileState();
}

class _MacTileState extends State<_MacTile> {
  ImageProvider? _img;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ImageProvider? p = await AppIconResolver.launcherImageForMacApp(
      bundlePath: widget.app.bundlePath,
      cacheKey: widget.app.bundlePath,
    );
    if (!mounted) return;
    setState(() => _img = p);
  }

  void _openSheet() {
    final MacApp app = widget.app;
    showModalBottomSheet<void>(
      context: context,
      builder: (BuildContext ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              leading: const Icon(Icons.play_arrow_rounded),
              title: const Text('실행'),
              onTap: () {
                Navigator.pop(ctx);
                _launch();
              },
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_rounded),
              title: const Text('Finder에서 보기'),
              onTap: () {
                Navigator.pop(ctx);
                if (widget.ipcChild) {
                  unawaited(LauncherIpcClient.instance.macReveal(app.bundlePath));
                } else {
                  unawaited(
                    Process.run('open', <String>['-R', app.bundlePath]),
                  );
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _launch() async {
    final MacApp app = widget.app;
    if (!Directory(app.bundlePath).existsSync()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '.app 경로가 없어요. Mac 탭에서 재스캔하거나 프로젝트를 다시 빌드해 주세요.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    if (widget.ipcChild) {
      await LauncherIpcClient.instance.macLaunch(app.bundlePath);
    } else {
      await launchMacApp(app.bundlePath);
    }
  }

  @override
  Widget build(BuildContext context) {
    final MacApp app = widget.app;
    final bool exists = Directory(app.bundlePath).existsSync();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _openSheet,
        borderRadius: BorderRadius.circular(18),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                color: Colors.white,
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.1),
                    blurRadius: 6,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: _img != null
                  ? Image(image: _img!, fit: BoxFit.cover)
                  : _MacLetterAvatar(name: app.name),
            ),
            const SizedBox(height: 8),
            Text(
              app.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: exists ? Colors.black87 : Colors.grey,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MacLetterAvatar extends StatelessWidget {
  const _MacLetterAvatar({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final String letter =
        name.isNotEmpty ? String.fromCharCode(name.runes.first) : '?';
    return Container(
      color: Colors.blueGrey.shade100,
      alignment: Alignment.center,
      child: Text(
        letter,
        style: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w800,
          color: Colors.blueGrey.shade800,
        ),
      ),
    );
  }
}
