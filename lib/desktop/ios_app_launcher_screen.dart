import 'dart:async';
import 'dart:convert';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';

import 'app_build_identity.dart';
import 'app_icon_resolver.dart';
import 'launcher_ipc.dart';
import 'launcher_polling.dart';
import 'models.dart';

/// Full-screen springboard-style launcher for iPhone apps (names + icons).
class IosAppLauncherScreen extends StatefulWidget {
  /// Inside the main Delete Fix window (callbacks share the same engine).
  const IosAppLauncherScreen({
    super.key,
    required this.deviceLabel,
    required this.getApps,
    required this.isBusy,
    required this.resolveProject,
    required this.onReinstall,
    required this.onReinstallAsSeparateApp,
    required this.onLaunch,
    required this.onLaunchWithLog,
    required this.onMore,
    required this.onUninstall,
  }) : ipcChild = false;

  /// Separate macOS window — talks to the main window over [LauncherIpc].
  const IosAppLauncherScreen.ipcChild({super.key})
    : ipcChild = true,
      deviceLabel = '',
      getApps = null,
      isBusy = null,
      resolveProject = null,
      onReinstall = null,
      onReinstallAsSeparateApp = null,
      onLaunch = null,
      onLaunchWithLog = null,
      onMore = null,
      onUninstall = null;

  final bool ipcChild;

  final String deviceLabel;
  final List<InstalledIosApp> Function()? getApps;
  final bool Function(String bundleId)? isBusy;
  final FlutterProject? Function(InstalledIosApp app)? resolveProject;
  final Future<void> Function(InstalledIosApp app)? onReinstall;
  final Future<void> Function(InstalledIosApp app)? onReinstallAsSeparateApp;
  final Future<void> Function(InstalledIosApp app)? onLaunch;
  final Future<void> Function(InstalledIosApp app)? onLaunchWithLog;
  final void Function(InstalledIosApp app)? onMore;
  final Future<void> Function(InstalledIosApp app)? onUninstall;

  @override
  State<IosAppLauncherScreen> createState() => _IosAppLauncherScreenState();
}

class _IosLauncherRow {
  _IosLauncherRow({required this.app, this.rawSnapshot});

  final InstalledIosApp app;

  /// Present only for IPC snapshots — includes optional project paths for icons.
  final Map<String, dynamic>? rawSnapshot;
}

class _IosAppLauncherScreenState extends State<IosAppLauncherScreen> {
  final TextEditingController _query = TextEditingController();
  Timer? _poll;
  LauncherPolling? _ipcPoll;
  String? _lastSnapshotFingerprint;

  /// ipc-only
  String _ipcDeviceLabel = '';
  List<_IosLauncherRow> _ipcRows = <_IosLauncherRow>[];
  Set<String> _ipcBusy = <String>{};

  @override
  void initState() {
    super.initState();
    if (widget.ipcChild) {
      _ipcPoll = LauncherPolling(
        interval: const Duration(seconds: 2),
        refresh: _refreshFromMain,
      )..resume();
      unawaited(_ipcPoll!.bindCurrentWindow());
    } else {
      _poll = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  Future<void> _refreshFromMain() async {
    try {
      final Map<String, dynamic> snap = await LauncherIpcClient.instance
          .getIosSnapshot();
      if (!mounted || _ipcPoll?.isRunning != true) return;
      final String fingerprint = jsonEncode(snap);
      if (fingerprint == _lastSnapshotFingerprint) return;
      _lastSnapshotFingerprint = fingerprint;
      final String label = (snap['deviceLabel'] as String?) ?? 'iPhone';
      final List<dynamic> rawApps =
          (snap['apps'] as List<dynamic>?) ?? const <dynamic>[];
      final List<String> busy =
          ((snap['busyBundleIds'] as List<dynamic>?) ?? const <dynamic>[])
              .map((dynamic e) => e.toString())
              .toList();
      final List<_IosLauncherRow> rows = <_IosLauncherRow>[];
      for (final dynamic r in rawApps) {
        final Map<String, dynamic> m = Map<String, dynamic>.from(
          r as Map<dynamic, dynamic>,
        );
        final InstalledIosApp app = iosAppFromSnapshotMap(m);
        rows.add(_IosLauncherRow(app: app, rawSnapshot: m));
      }
      if (!mounted) return;
      setState(() {
        _ipcDeviceLabel = label;
        _ipcRows = rows;
        _ipcBusy = busy.toSet();
      });
    } on WindowChannelException catch (_) {
      // Keep the last good snapshot until the main window is reachable again.
    } catch (_) {
      // Keep the last good snapshot until the main window is reachable again.
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    if (_ipcPoll != null) unawaited(_ipcPoll!.disposeCurrentWindowHandler());
    _query.dispose();
    super.dispose();
  }

  FlutterProject? _projectForRow(_IosLauncherRow row) {
    if (widget.ipcChild && row.rawSnapshot != null) {
      return projectFromSnapshotMap(row.rawSnapshot!, row.app.bundleIdentifier);
    }
    return widget.resolveProject!(row.app);
  }

  Future<void> _closeSurface() async {
    if (widget.ipcChild) {
      _ipcPoll?.pause();
      try {
        final WindowController c = await WindowController.fromCurrentEngine();
        await c.hide();
      } catch (_) {
        /* ignore */
      }
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _showActions(
    InstalledIosApp app,
    FlutterProject? project,
  ) async {
    await showModalBottomSheet<void>(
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
                if (widget.ipcChild) {
                  unawaited(
                    LauncherIpcClient.instance.iosLaunch(app.bundleIdentifier),
                  );
                } else {
                  unawaited(widget.onLaunch!(app));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.terminal_rounded),
              title: const Text('로그와 실행'),
              onTap: () {
                Navigator.pop(ctx);
                if (widget.ipcChild) {
                  unawaited(
                    LauncherIpcClient.instance.iosLaunchWithLog(
                      app.bundleIdentifier,
                    ),
                  );
                } else {
                  unawaited(widget.onLaunchWithLog!(app));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.refresh_rounded),
              title: const Text('덮어쓰기 재설치'),
              subtitle: const Text(
                '같은 번들 ID로 다시 설치합니다. 기존 앱이 새 빌드로 바뀌고, '
                '로컬 데이터는 같은 앱 안에서 이어집니다.',
                maxLines: 4,
              ),
              onTap: () {
                Navigator.pop(ctx);
                if (widget.ipcChild) {
                  unawaited(
                    LauncherIpcClient.instance.iosReinstall(
                      app.bundleIdentifier,
                    ),
                  );
                } else {
                  unawaited(widget.onReinstall!(app));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.add_to_home_screen_rounded),
              title: const Text('별도 앱으로 설치 (기존 데이터 유지)'),
              subtitle: const Text(
                '빌드할 때 번들 ID 끝에 접미사를 붙여 두 번째 앱으로 깝니다. '
                '메모처럼 로컬 저장이 있는 앱은 옆에 테스트용 복제본을 두고 싶을 때 쓰세요. '
                '끝나면 소스의 project.pbxproj 는 자동으로 원래 ID로 돌아갑니다.',
                maxLines: 5,
              ),
              onTap: () {
                Navigator.pop(ctx);
                if (widget.ipcChild) {
                  unawaited(
                    LauncherIpcClient.instance.iosReinstallSibling(
                      app.bundleIdentifier,
                    ),
                  );
                } else {
                  unawaited(widget.onReinstallAsSeparateApp!(app));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: const Text('자세히 (Inspector)'),
              onTap: () {
                Navigator.pop(ctx);
                if (widget.ipcChild) {
                  unawaited(
                    LauncherIpcClient.instance.iosInspector(
                      app.bundleIdentifier,
                    ),
                  );
                } else {
                  widget.onMore!(app);
                }
              },
            ),
            ListTile(
              leading: Icon(
                Icons.delete_outline_rounded,
                color: Colors.red.shade700,
              ),
              title: Text('삭제', style: TextStyle(color: Colors.red.shade800)),
              onTap: () {
                Navigator.pop(ctx);
                if (widget.ipcChild) {
                  unawaited(
                    LauncherIpcClient.instance.iosUninstall(
                      app.bundleIdentifier,
                    ),
                  );
                } else {
                  unawaited(widget.onUninstall!(app));
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    late final String titleDeviceLabel;
    late final List<_IosLauncherRow> rows;

    if (widget.ipcChild) {
      titleDeviceLabel = _ipcDeviceLabel;
      rows = _ipcRows;
    } else {
      titleDeviceLabel = widget.deviceLabel;
      rows = widget.getApps!()
          .map(
            (InstalledIosApp a) => _IosLauncherRow(app: a, rawSnapshot: null),
          )
          .toList();
    }

    final String query = _query.text.trim().toLowerCase();
    final List<_IosLauncherRow> visibleRows = query.isEmpty
        ? rows
        : rows
              .where((_IosLauncherRow row) {
                return row.app.name.toLowerCase().contains(query) ||
                    row.app.bundleIdentifier.toLowerCase().contains(query);
              })
              .toList(growable: false);

    return Scaffold(
      backgroundColor: const Color(0xFFE8F4FC),
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              widget.ipcChild ? '앱 형식으로 보기 · 아이폰 (별도 창)' : '앱 형식으로 보기 · 아이폰',
            ),
            Text(
              titleDeviceLabel,
              style: TextStyle(
                fontSize: 12,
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
            tooltip: '화면 새로고침',
            onPressed: () {
              if (widget.ipcChild) {
                unawaited(_refreshFromMain());
              } else {
                setState(() {});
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
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              controller: _query,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: '앱 이름·번들 ID 검색…',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '검색 지우기',
                        onPressed: () {
                          _query.clear();
                          setState(() {});
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
                filled: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          Expanded(
            child: visibleRows.isEmpty
                ? Center(
                    child: Text(
                      rows.isNotEmpty
                          ? '검색과 일치하는 앱이 없어요.'
                          : widget.ipcChild
                          ? '메인 창에서 아이폰을 선택하고 앱 목록을 불러온 뒤\n다시 시도해 주세요.\n(IPC 연결 실패 시 이 메시지가 계속 보일 수 있어요.)'
                          : '표시할 앱이 없어요.\n필터(개발 앱만)나 검색을 조정해 보세요.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey.shade700),
                    ),
                  )
                : LayoutBuilder(
                    builder:
                        (BuildContext context, BoxConstraints constraints) {
                          final double w = constraints.maxWidth;
                          final int cols = (w / 100).floor().clamp(3, 10);
                          return GridView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 24, 16, 32),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: cols,
                                  mainAxisSpacing: 20,
                                  crossAxisSpacing: 16,
                                  childAspectRatio: 0.82,
                                ),
                            itemCount: visibleRows.length,
                            itemBuilder: (BuildContext context, int index) {
                              final _IosLauncherRow row = visibleRows[index];
                              final FlutterProject? project = widget.ipcChild
                                  ? _projectForRow(row)
                                  : widget.resolveProject!(row.app);
                              final bool busy = widget.ipcChild
                                  ? _ipcBusy.contains(row.app.bundleIdentifier)
                                  : widget.isBusy!(row.app.bundleIdentifier);
                              return _IosTile(
                                key: ValueKey<String>(row.app.bundleIdentifier),
                                app: row.app,
                                project: project,
                                busy: busy,
                                onTap: () =>
                                    unawaited(_showActions(row.app, project)),
                                onLongPress: () =>
                                    unawaited(_showActions(row.app, project)),
                              );
                            },
                          );
                        },
                  ),
          ),
        ],
      ),
    );
  }
}

class _IosTile extends StatefulWidget {
  const _IosTile({
    super.key,
    required this.app,
    required this.project,
    required this.busy,
    required this.onTap,
    required this.onLongPress,
  });

  final InstalledIosApp app;
  final FlutterProject? project;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  State<_IosTile> createState() => _IosTileState();
}

class _IosTileState extends State<_IosTile> {
  ImageProvider? _provider;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant _IosTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app.bundleIdentifier != widget.app.bundleIdentifier ||
        oldWidget.project?.rootPath != widget.project?.rootPath) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final ImageProvider? img = await AppIconResolver.launcherImageForIosApp(
      app: widget.app,
      matchedProject: widget.project,
    );
    if (!mounted) return;
    setState(() => _provider = img);
  }

  @override
  Widget build(BuildContext context) {
    final InstalledIosApp app = widget.app;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: widget.busy ? null : widget.onTap,
        onLongPress: widget.busy ? null : widget.onLongPress,
        borderRadius: BorderRadius.circular(18),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Stack(
              alignment: Alignment.center,
              children: <Widget>[
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.12),
                        blurRadius: 8,
                        offset: const Offset(0, 4),
                      ),
                    ],
                    color: Colors.white,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: widget.busy
                      ? const Center(
                          child: SizedBox(
                            width: 28,
                            height: 28,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : _provider != null
                      ? Image(image: _provider!, fit: BoxFit.cover)
                      : _LetterAvatar(
                          name: app.name,
                          dev: app.builtByDeveloper,
                        ),
                ),
                if (app.builtByDeveloper)
                  Positioned(
                    right: 0,
                    top: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.lightBlue.shade700,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'DEV',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              app.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                height: 1.15,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LetterAvatar extends StatelessWidget {
  const _LetterAvatar({required this.name, required this.dev});

  final String name;
  final bool dev;

  @override
  Widget build(BuildContext context) {
    final String letter = name.isNotEmpty
        ? String.fromCharCode(name.runes.first)
        : '?';
    return Container(
      color: dev ? Colors.lightBlue.shade50 : Colors.grey.shade200,
      alignment: Alignment.center,
      child: Text(
        letter,
        style: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w800,
          color: dev ? Colors.lightBlue.shade900 : Colors.grey.shade700,
        ),
      ),
    );
  }
}
