import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';

import 'app_build_identity.dart';
import 'app_icon_resolver.dart';
import 'build_shortcut.dart';
import 'build_shortcuts_runner.dart';
import 'build_shortcuts_store.dart';
import 'launcher_ipc.dart';
import 'launcher_polling.dart';
import 'models.dart';

/// Springboard of **pinned build shortcuts** — tap icon → Terminal build + install.
class BuildShortcutsScreen extends StatefulWidget {
  const BuildShortcutsScreen({
    super.key,
    this.ipcChild = false,
    this.defaultPlatform = BuildShortcutPlatform.iphone,
    this.onRunShortcut,
    this.onAddFromProject,
  });

  const BuildShortcutsScreen.ipcChild({super.key})
      : ipcChild = true,
        defaultPlatform = BuildShortcutPlatform.iphone,
        onRunShortcut = null,
        onAddFromProject = null;

  final bool ipcChild;
  final BuildShortcutPlatform defaultPlatform;
  final Future<BuildShortcutRunResult> Function(BuildShortcut shortcut)?
      onRunShortcut;
  final Future<void> Function(
    FlutterProject project,
    BuildShortcutPlatform platform,
  )? onAddFromProject;

  @override
  State<BuildShortcutsScreen> createState() => _BuildShortcutsScreenState();
}

class _BuildShortcutsScreenState extends State<BuildShortcutsScreen> {
  bool _dragging = false;
  LauncherPolling? _poll;
  String? _lastSnapshotFingerprint;
  bool _refreshingSnapshot = false;

  List<BuildShortcut> _shortcuts = <BuildShortcut>[];
  Set<String> _busyRoots = <String>{};
  String _iphoneLabel = 'iPhone';
  String _androidLabel = 'Android';

  @override
  void initState() {
    super.initState();
    unawaited(BuildShortcutsStore.instance.load());
    BuildShortcutsStore.instance.addListener(_onStore);
    if (widget.ipcChild) {
      _poll = LauncherPolling(
        interval: const Duration(seconds: 2),
        refresh: _refreshFromMain,
      )..resume();
      unawaited(_poll!.bindCurrentWindow());
    } else {
      _syncFromStore();
    }
  }

  void _onStore() {
    if (!widget.ipcChild && mounted) _syncFromStore();
  }

  void _syncFromStore() {
    setState(() {
      _shortcuts = BuildShortcutsStore.instance.items;
      _busyRoots = _shortcuts
          .where((BuildShortcut s) => BuildShortcutsRunner.isProjectBusy(s.projectRoot))
          .map((BuildShortcut s) => s.projectRoot)
          .toSet();
    });
  }

  Future<void> _refreshFromMain() async {
    if (_refreshingSnapshot) return;
    _refreshingSnapshot = true;
    try {
      final Map<String, dynamic> snap =
          await LauncherIpcClient.instance.getBuildShortcutsSnapshot();
      if (!mounted || _poll?.isRunning != true) return;
      final String fingerprint = jsonEncode(snap);
      if (fingerprint == _lastSnapshotFingerprint) return;
      _lastSnapshotFingerprint = fingerprint;
      final List<dynamic> raw =
          (snap['shortcuts'] as List<dynamic>?) ?? const <dynamic>[];
      final List<BuildShortcut> parsed = <BuildShortcut>[];
      for (final dynamic e in raw) {
        if (e is! Map<String, dynamic>) continue;
        final BuildShortcut? s = BuildShortcut.fromJson(e);
        if (s != null) parsed.add(s);
      }
      setState(() {
        _shortcuts = parsed;
        _busyRoots = ((snap['busyRoots'] as List<dynamic>?) ?? const <dynamic>[])
            .map((dynamic e) => e.toString())
            .toSet();
        _iphoneLabel = (snap['iphoneDeviceLabel'] as String?) ?? 'iPhone';
        _androidLabel = (snap['androidDeviceLabel'] as String?) ?? 'Android';
      });
    } catch (_) {
      // Keep the last good snapshot until the main window is reachable again.
    } finally {
      _refreshingSnapshot = false;
    }
  }

  @override
  void dispose() {
    if (_poll != null) unawaited(_poll!.disposeCurrentWindowHandler());
    BuildShortcutsStore.instance.removeListener(_onStore);
    super.dispose();
  }

  Future<void> _closeSurface() async {
    if (widget.ipcChild) {
      _poll?.pause();
      try {
        final WindowController c = await WindowController.fromCurrentEngine();
        await c.hide();
      } catch (_) {}
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<BuildShortcutPlatform?> _pickPlatform(BuildContext ctx) async {
    return showDialog<BuildShortcutPlatform>(
      context: ctx,
      builder: (BuildContext dCtx) => AlertDialog(
        title: const Text('어느 기기에 설치할까요?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (final BuildShortcutPlatform p in BuildShortcutPlatform.values)
              ListTile(
                leading: Icon(_platformIcon(p)),
                title: Text(p.label),
                onTap: () => Navigator.pop(dCtx, p),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _onDrop(List<XFile> files) async {
    if (files.isEmpty) return;
    final BuildShortcutPlatform? picked = await _pickPlatform(context);
    if (!mounted) return;
    final BuildShortcutPlatform platform = picked ?? widget.defaultPlatform;
    final String path = files.first.path;
    if (widget.ipcChild) {
      await LauncherIpcClient.instance.addBuildShortcutFromPath(
        droppedPath: path,
        platform: platform.name,
      );
      await _refreshFromMain();
      return;
    }
    final BuildShortcut? added =
        await BuildShortcutsStore.instance.addFromDroppedPath(
      droppedPath: path,
      platform: platform,
    );
    if (!mounted) return;
    if (added == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Flutter/Xcode 프로젝트 폴더를 찾지 못했어요.'),
        ),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('▌ 바로가기 추가: ${added.label} → ${platform.label}'),
      ),
    );
  }

  Future<void> _runShortcut(BuildShortcut shortcut) async {
    if (_busyRoots.contains(shortcut.projectRoot)) return;
    BuildShortcutRunResult result;
    if (widget.ipcChild) {
      result = await LauncherIpcClient.instance.runBuildShortcut(shortcut.id);
    } else if (widget.onRunShortcut != null) {
      result = await widget.onRunShortcut!(shortcut);
    } else {
      result = await BuildShortcutsRunner.run(shortcut, snackContext: context);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 8),
        content: Text(result.message),
      ),
    );
    if (widget.ipcChild) await _refreshFromMain();
  }

  Future<void> _removeShortcut(BuildShortcut shortcut) async {
    if (widget.ipcChild) {
      await LauncherIpcClient.instance.removeBuildShortcut(shortcut.id);
      await _refreshFromMain();
      return;
    }
    await BuildShortcutsStore.instance.remove(shortcut.id);
  }

  Future<void> _showActions(BuildShortcut shortcut) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (BuildContext ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              leading: const Icon(Icons.play_arrow_rounded),
              title: const Text('빌드 · 설치'),
              subtitle: Text('${shortcut.label} → ${shortcut.platform.label}'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(_runShortcut(shortcut));
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('바로가기 삭제'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(_removeShortcut(shortcut));
              },
            ),
          ],
        ),
      ),
    );
  }

  IconData _platformIcon(BuildShortcutPlatform p) {
    switch (p) {
      case BuildShortcutPlatform.iphone:
        return Icons.phone_iphone_rounded;
      case BuildShortcutPlatform.android:
        return Icons.android_rounded;
      case BuildShortcutPlatform.mac:
        return Icons.desktop_mac_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final String deviceHint = '$_iphoneLabel · $_androidLabel';
    return Scaffold(
      backgroundColor: const Color(0xFFF3F0FF),
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              widget.ipcChild ? '빌드 바로가기 · 별도 창' : '빌드 바로가기',
            ),
            Text(
              '아이콘 탭 = Terminal 빌드·설치 · $deviceHint',
              style: TextStyle(
                fontSize: 11,
                color: Colors.white.withValues(alpha: 0.9),
              ),
            ),
          ],
        ),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(26),
          child: AppBuildIdentityFooter(dense: true),
        ),
        actions: <Widget>[
          IconButton(
            tooltip: '새로고침',
            onPressed: () {
              if (widget.ipcChild) {
                unawaited(_refreshFromMain());
              } else {
                _syncFromStore();
              }
            },
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: '닫기',
            onPressed: () => unawaited(_closeSurface()),
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
      body: DropTarget(
        onDragEntered: (_) => setState(() => _dragging = true),
        onDragExited: (_) => setState(() => _dragging = false),
        onDragDone: (DropDoneDetails d) {
          setState(() => _dragging = false);
          unawaited(_onDrop(d.files));
        },
        child: Stack(
          children: <Widget>[
            _shortcuts.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                        '자주 빌드하는 앱 폴더를\n여기로 끌어다 놓으세요.\n\n'
                        '또는 iPhone/Mac 탭 프로젝트 카드의\n'
                        '⚡ 버튼으로 추가할 수 있어요.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.grey.shade700,
                          height: 1.45,
                        ),
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder: (BuildContext context, BoxConstraints c) {
                      final int cols = (c.maxWidth / 108).floor().clamp(3, 12);
                      return GridView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          mainAxisSpacing: 18,
                          crossAxisSpacing: 14,
                          childAspectRatio: 0.78,
                        ),
                        itemCount: _shortcuts.length,
                        itemBuilder: (BuildContext context, int i) {
                          final BuildShortcut s = _shortcuts[i];
                          final bool busy = _busyRoots.contains(s.projectRoot);
                          return _ShortcutTile(
                            shortcut: s,
                            busy: busy,
                            onTap: () => unawaited(_runShortcut(s)),
                            onLongPress: () => unawaited(_showActions(s)),
                          );
                        },
                      );
                    },
                  ),
            if (_dragging)
              Positioned.fill(
                child: ColoredBox(
                  color: Colors.deepPurple.withValues(alpha: 0.12),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 16,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.deepPurple.shade300, width: 2),
                      ),
                      child: const Text(
                        '여기에 놓으면 바로가기 추가',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ShortcutTile extends StatefulWidget {
  const _ShortcutTile({
    required this.shortcut,
    required this.busy,
    required this.onTap,
    required this.onLongPress,
  });

  final BuildShortcut shortcut;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  State<_ShortcutTile> createState() => _ShortcutTileState();
}

class _ShortcutTileState extends State<_ShortcutTile> {
  ImageProvider? _icon;

  @override
  void initState() {
    super.initState();
    unawaited(_loadIcon());
  }

  Future<void> _loadIcon() async {
    final Uint8List? bytes =
        await AppIconResolver.projectIconBytes(widget.shortcut.projectRoot);
    if (!mounted) return;
    setState(() {
      _icon = bytes != null ? MemoryImage(bytes) : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final BuildShortcut s = widget.shortcut;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: widget.busy ? null : widget.onTap,
        onLongPress: widget.onLongPress,
        borderRadius: BorderRadius.circular(18),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Stack(
              clipBehavior: Clip.none,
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
                        blurRadius: 8,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: widget.busy
                      ? const Center(
                          child: SizedBox(
                            width: 26,
                            height: 26,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : _icon != null
                          ? Image(image: _icon!, fit: BoxFit.cover)
                          : Center(
                              child: Text(
                                s.label.isNotEmpty
                                    ? s.label.characters.first.toUpperCase()
                                    : '?',
                                style: TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.deepPurple.shade400,
                                ),
                              ),
                            ),
                ),
                Positioned(
                  right: -4,
                  bottom: -4,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.15),
                          blurRadius: 4,
                        ),
                      ],
                    ),
                    child: Icon(
                      switch (s.platform) {
                        BuildShortcutPlatform.iphone =>
                          Icons.phone_iphone_rounded,
                        BuildShortcutPlatform.android => Icons.android_rounded,
                        BuildShortcutPlatform.mac => Icons.desktop_mac_rounded,
                      },
                      size: 14,
                      color: Colors.deepPurple.shade700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              s.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                height: 1.15,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
