import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:deletefix_ai_feature/deletefix_ai_feature.dart';

import 'app_user_data_filters.dart';
import 'backup_code_paste_dialog.dart';
import 'error_actions.dart';
import 'iphone_device_log_stream.dart';
import 'ios_terminal_recipe_service.dart';
import 'jobs.dart';
import 'models.dart';
import 'services.dart';

/// Bottom sheet that shows everything we know about one installed app:
/// matched source code, container files, and recent crashes.
class AppInspectorSheet extends StatefulWidget {
  const AppInspectorSheet({
    super.key,
    required this.deviceId,
    required this.appName,
    required this.bundleId,
    required this.canBrowseContainer,
    required this.matchedProject,
    required this.allCrashes,
    this.onJobFinished,
  });

  final String deviceId;
  final String appName;
  final String bundleId;
  final bool canBrowseContainer;
  final FlutterProject? matchedProject;
  final List<DeviceFile> allCrashes;
  final VoidCallback? onJobFinished;

  @override
  State<AppInspectorSheet> createState() => _AppInspectorSheetState();
}

class _AppInspectorSheetState extends State<AppInspectorSheet> {
  final DeviceCtl _ctl = const DeviceCtl();

  @override
  Widget build(BuildContext context) {
    final crashes =
        widget.allCrashes
            .where(_looksLikeCrashFor(widget.appName, widget.bundleId))
            .toList()
          ..sort((DeviceFile a, DeviceFile b) {
            final aT = a.lastModified ?? DateTime.fromMillisecondsSinceEpoch(0);
            final bT = b.lastModified ?? DateTime.fromMillisecondsSinceEpoch(0);
            return bT.compareTo(aT);
          });

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      minChildSize: 0.5,
      expand: false,
      builder: (BuildContext ctx, ScrollController scroll) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFFF4FAFF),
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: <Widget>[
              const SizedBox(height: 8),
              Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            widget.appName,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.bundleId,
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.grey.shade700,
                              fontFamily: 'Menlo',
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView(
                  controller: scroll,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  children: <Widget>[
                    _ActionsCard(
                      hasSource: widget.matchedProject != null,
                      onReinstall: widget.matchedProject != null
                          ? _reinstall
                          : null,
                      onLaunch: _launch,
                      onInstallFile: _pickAndInstall,
                      isFlutterSource:
                          widget.matchedProject?.kind == ProjectKind.flutter,
                      onCopyTerminalRecipe:
                          widget.matchedProject != null &&
                              widget.matchedProject!.kind == ProjectKind.flutter
                          ? _copyTerminalRecipe
                          : null,
                    ),
                    const SizedBox(height: 12),
                    _SourceCard(project: widget.matchedProject),
                    const SizedBox(height: 12),
                    _ContainerCard(
                      enabled: widget.canBrowseContainer,
                      onOpen: _openContainer,
                      onFullBackup: widget.canBrowseContainer
                          ? _runFullSandboxBackup
                          : null,
                    ),
                    const SizedBox(height: 12),
                    _CrashesCard(crashes: crashes, onView: _viewCrash),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _openContainer() async {
    showDialog<void>(
      context: context,
      builder: (BuildContext _) => AlertDialog(
        title: const Text('파일 가져오는 중…'),
        content: SizedBox(
          height: 60,
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: const <Widget>[
                SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                SizedBox(width: 14),
                Text('iPhone에서 데이터 디렉터리 읽는 중'),
              ],
            ),
          ),
        ),
      ),
    );
    try {
      final files = await _ctl.listFiles(
        deviceId: widget.deviceId,
        domainType: 'appDataContainer',
        domainIdentifier: widget.bundleId,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _ContainerBrowserSheet(
          deviceId: widget.deviceId,
          bundleId: widget.bundleId,
          appName: widget.appName,
          files: files,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context).pop();
      _showError('컨테이너 읽기 실패: $e');
    }
  }

  Future<void> _viewCrash(DeviceFile crash) async {
    final cacheDir = await _crashCacheDir();
    final localPath = '${cacheDir.path}/${crash.name}';
    final localFile = File(localPath);
    if (!await localFile.exists()) {
      try {
        await _ctl.copyFromDevice(
          deviceId: widget.deviceId,
          domainType: 'systemCrashLogs',
          source: crash.relativePath,
          destinationPath: localPath,
        );
      } catch (e) {
        if (!mounted) return;
        _showError('크래시 다운로드 실패: $e');
        return;
      }
    }
    final header = await readCrashHeader(localPath);
    final raw = await localFile.readAsString();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _CrashViewerDialog(
        crash: crash,
        header: header,
        rawText: raw,
        localPath: localPath,
      ),
    );
  }

  Future<Directory> _crashCacheDir() async {
    final home = Platform.environment['HOME'] ?? '/tmp';
    final dir = Directory('$home/Library/Caches/dev.rogan.deletefix/crashes');
    await dir.create(recursive: true);
    return dir;
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: Colors.red.shade700,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _runFullSandboxBackup() => runIosSandboxBackupFlow(
    context: context,
    deviceId: widget.deviceId,
    bundleId: widget.bundleId,
    appName: widget.appName,
  );

  Future<void> _reinstall() async {
    final project = widget.matchedProject;
    if (project == null) return;
    Navigator.of(context).pop();
    final pipeline = InstallerPipeline(deviceId: widget.deviceId);
    final ok = await pipeline.rebuildAndInstall(
      projectRoot: project.rootPath,
      bundleId: widget.bundleId,
      launchAfter: true,
    );
    if (ok) widget.onJobFinished?.call();
  }

  Future<void> _copyTerminalRecipe() async {
    final project = widget.matchedProject;
    if (project == null) return;
    try {
      final IosTerminalRecipeResult built =
          await IosTerminalRecipeService.build(
            projectRoot: project.rootPath,
            coreDeviceUuid: widget.deviceId,
            bundleIdentifier: widget.bundleId,
            deviceNameHint: widget.appName,
          );
      await Clipboard.setData(ClipboardData(text: built.recipe));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(built.clipboardStatusKo(copiedToClipboard: true)),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      _showError('복사 실패: $e');
    }
  }

  Future<void> _launch() async {
    Navigator.of(context).pop();
    final FlutterProject? project = widget.matchedProject;
    final InstallerPipeline pipeline = InstallerPipeline(
      deviceId: widget.deviceId,
    );
    unawaited(
      IphoneDeviceLogStream.startSession(
        coreDeviceUuid: widget.deviceId,
        bundleId: widget.bundleId,
        processName: widget.appName,
        projectRoot: project?.rootPath,
        deviceLabel: widget.appName,
        onLogSetupFinished: () =>
            pipeline.launch(widget.bundleId, streamConsole: true),
      ),
    );
  }

  Future<void> _pickAndInstall() async {
    final result = await Process.run('osascript', <String>[
      '-e',
      'POSIX path of (choose file with prompt "설치할 .ipa 또는 .app을 선택하세요" of type {"ipa","app"})',
    ]);
    if (result.exitCode != 0) return;
    final path = result.stdout.toString().trim();
    if (path.isEmpty) return;
    if (!mounted) return;
    Navigator.of(context).pop();
    final pipeline = InstallerPipeline(deviceId: widget.deviceId);
    final ok = await pipeline.installFromPath(path);
    if (ok) widget.onJobFinished?.call();
  }
}

class _ActionsCard extends StatelessWidget {
  const _ActionsCard({
    required this.hasSource,
    required this.isFlutterSource,
    required this.onReinstall,
    required this.onLaunch,
    required this.onInstallFile,
    this.onCopyTerminalRecipe,
  });
  final bool hasSource;
  final bool isFlutterSource;
  final VoidCallback? onReinstall;
  final VoidCallback onLaunch;
  final VoidCallback onInstallFile;
  final VoidCallback? onCopyTerminalRecipe;

  @override
  Widget build(BuildContext context) {
    return _Card(
      title: '한 번에 처리',
      icon: Icons.bolt_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (isFlutterSource)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '폰에서 실행할 때 Flutter Debug 엔진 거부가 확인되면, 연결된 같은 프로젝트와 번들 ID를 검증한 뒤 Release로 자동 재빌드·설치합니다. 자동 복구가 막히면 아래 버튼으로 직접 시작할 수 있어요.',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
              ),
            ),
          if (!hasSource)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '소스 코드가 매칭되지 않아 자동 빌드는 못 해요. .ipa/.app 파일을 직접 골라서 설치하거나, 폰에서 바로 실행할 수 있습니다.',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              FilledButton.icon(
                onPressed: onReinstall,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(isFlutterSource ? 'Release로 수동 복구' : '한 번에 재설치'),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.lightBlue.shade600,
                  foregroundColor: Colors.white,
                ),
              ),
              OutlinedButton.icon(
                onPressed: onInstallFile,
                icon: const Icon(Icons.upload_file_rounded),
                label: const Text('파일에서 설치…'),
              ),
              OutlinedButton.icon(
                onPressed: onLaunch,
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('폰에서 실행'),
              ),
              if (onCopyTerminalRecipe != null)
                OutlinedButton.icon(
                  onPressed: onCopyTerminalRecipe,
                  icon: const Icon(Icons.terminal_rounded),
                  label: const Text('터미널 명령 복사'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

bool Function(DeviceFile) _looksLikeCrashFor(String appName, String bundleId) {
  // Filename heuristics (we can't read bundleID without downloading every
  // file, so we fall back to executable name + app name + bundle suffix).
  final lowerApp = appName.toLowerCase();
  final lowerBundleSuffix = bundleId.split('.').last.toLowerCase();
  return (DeviceFile f) {
    if (f.isDirectory) return false;
    final name = f.name.toLowerCase();
    if (!name.endsWith('.ips')) return false;
    if (name.contains('analytics-')) return false;
    if (name.contains('jetsamevent')) return false;
    if (name.contains('odd')) return false;
    // Flutter apps default executable name is "Runner", which means we
    // can't distinguish them by filename alone. Accept Runner crashes
    // and let the user open them to verify the bundleID inside.
    if (name.contains('_runner-') || name.startsWith('runner-')) return true;
    if (lowerApp.isNotEmpty && name.contains('_$lowerApp-')) return true;
    if (lowerBundleSuffix.isNotEmpty && name.contains(lowerBundleSuffix)) {
      return true;
    }
    return false;
  };
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({required this.project});
  final FlutterProject? project;

  @override
  Widget build(BuildContext context) {
    final p = project;
    return _Card(
      title: '소스 코드',
      icon: Icons.code_rounded,
      child: p == null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Mac에서 일치하는 Flutter 프로젝트를 자동으로 못 찾았어요. 폴더를 직접 골라서 열어볼 수 있어요.',
                    style: TextStyle(fontSize: 14, color: Colors.grey.shade700),
                  ),
                ),
                ErrorActionRow(
                  actions: <ErrorAction>[
                    ErrorAction(
                      primary: true,
                      tag: 'pick_source_for_inspect',
                      label: '폴더 골라서 열기',
                      icon: Icons.folder_open_rounded,
                      run: () async {
                        final path = await FixShortcuts.pickFolder(
                          prompt: '이 앱의 프로젝트 폴더를 선택하세요',
                        );
                        if (path != null) {
                          await FixShortcuts.openInPreferredEditor(path);
                        }
                      },
                    ),
                  ],
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  p.packageName,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  p.rootPath,
                  style: TextStyle(
                    fontSize: 13,
                    fontFamily: 'Menlo',
                    color: Colors.grey.shade800,
                  ),
                ),
                const SizedBox(height: 12),
                ErrorActionRow(
                  actions: <ErrorAction>[
                    ErrorAction(
                      primary: true,
                      tag: 'open_editor',
                      label: '에디터에서 열기',
                      icon: Icons.open_in_new_rounded,
                      run: () => FixShortcuts.openInPreferredEditor(p.rootPath),
                    ),
                    ErrorAction(
                      tag: 'open_xcode_signing',
                      label: 'Xcode (Signing) 열기',
                      icon: Icons.verified_user_outlined,
                      run: () => FixShortcuts.openRunnerInXcode(p.rootPath),
                      hint: 'iOS 서명/팀 설정을 확인합니다.',
                    ),
                    ErrorAction(
                      tag: 'reveal_finder',
                      label: 'Finder',
                      icon: Icons.folder_open_rounded,
                      run: () => FixShortcuts.revealInFinder(p.rootPath),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

class _ContainerCard extends StatelessWidget {
  const _ContainerCard({
    required this.enabled,
    required this.onOpen,
    this.onFullBackup,
  });
  final bool enabled;
  final Future<void> Function() onOpen;
  final Future<void> Function()? onFullBackup;

  @override
  Widget build(BuildContext context) {
    return _Card(
      title: '앱 안의 데이터',
      icon: Icons.folder_zip_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            enabled
                ? '폰의 Documents · Library · Preferences · tmp 안 파일을 직접 열어볼 수 있어요. SharedPreferences plist나 Hive/SQLite 데이터까지 그대로 가져옵니다. 전체 백업으로 한 번에 Mac 폴더로 복사할 수도 있어요.'
                : 'App Store에서 설치한 앱은 컨테이너 접근이 차단돼 있어요. Flutter/Xcode로 직접 빌드한 개발 앱만 가능합니다.',
            style: TextStyle(fontSize: 14, color: Colors.grey.shade800),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              FilledButton.icon(
                onPressed: enabled ? () => onOpen() : null,
                icon: const Icon(Icons.travel_explore_rounded),
                label: const Text('컨테이너 열기'),
              ),
              if (enabled && onFullBackup != null)
                OutlinedButton.icon(
                  onPressed: () => onFullBackup!(),
                  icon: const Icon(Icons.cloud_download_rounded),
                  label: const Text('전체 백업…'),
                ),
              if (enabled)
                OutlinedButton.icon(
                  onPressed: () => showBackupCodePasteDialog(context),
                  icon: const Icon(Icons.content_paste_go_rounded),
                  label: const Text('백업 코드 붙여넣기…'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CrashesCard extends StatelessWidget {
  const _CrashesCard({required this.crashes, required this.onView});
  final List<DeviceFile> crashes;
  final Future<void> Function(DeviceFile) onView;

  @override
  Widget build(BuildContext context) {
    return _Card(
      title: '크래시 로그 (${crashes.length})',
      icon: Icons.bug_report_rounded,
      child: crashes.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '이 앱과 일치하는 크래시 기록이 폰에 없어요.',
                style: TextStyle(fontSize: 14, color: Colors.grey.shade700),
              ),
            )
          : Column(
              children: crashes.take(8).map((DeviceFile c) {
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: const Icon(
                    Icons.warning_amber_rounded,
                    color: Colors.deepOrange,
                  ),
                  title: Text(
                    c.name,
                    style: const TextStyle(fontSize: 13, fontFamily: 'Menlo'),
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${_humanTime(c.lastModified)} · ${_humanSize(c.sizeBytes)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => onView(c),
                );
              }).toList(),
            ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.icon, required this.child});
  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.lightBlue.shade100),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, color: Colors.lightBlue.shade700, size: 22),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _ContainerBrowserSheet extends StatefulWidget {
  const _ContainerBrowserSheet({
    required this.deviceId,
    required this.bundleId,
    required this.appName,
    required this.files,
  });
  final String deviceId;
  final String bundleId;
  final String appName;
  final List<DeviceFile> files;

  @override
  State<_ContainerBrowserSheet> createState() => _ContainerBrowserSheetState();
}

class _ContainerBrowserSheetState extends State<_ContainerBrowserSheet> {
  final DeviceCtl _ctl = const DeviceCtl();
  final TextEditingController _search = TextEditingController();
  String _query = '';
  String? _busyPath;
  bool _userDataOnly = false;

  @override
  void initState() {
    super.initState();
    _search.addListener(
      () => setState(() => _query = _search.text.trim().toLowerCase()),
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<DeviceFile> _matchingFiles() {
    return widget.files.where((DeviceFile f) {
      if (f.isDirectory) return false;
      if (_userDataOnly && !isLikelyUserDataOrBackupFile(widget.bundleId, f)) {
        return false;
      }
      if (_query.isEmpty) return true;
      return f.relativePath.toLowerCase().contains(_query);
    }).toList()..sort((DeviceFile a, DeviceFile b) {
      final aT = a.lastModified ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bT = b.lastModified ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bT.compareTo(aT);
    });
  }

  @override
  Widget build(BuildContext context) {
    final visible = _matchingFiles();
    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      minChildSize: 0.5,
      expand: false,
      builder: (BuildContext ctx, ScrollController scroll) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFFF4FAFF),
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: <Widget>[
              const SizedBox(height: 8),
              Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '${widget.appName} · 컨테이너',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => showBackupCodePasteDialog(context),
                      icon: const Icon(
                        Icons.content_paste_go_rounded,
                        size: 20,
                      ),
                      label: const Text('백업 코드'),
                    ),
                    TextButton.icon(
                      onPressed: () => runIosSandboxBackupFlow(
                        context: context,
                        deviceId: widget.deviceId,
                        bundleId: widget.bundleId,
                        appName: widget.appName,
                      ),
                      icon: const Icon(Icons.cloud_download_rounded, size: 20),
                      label: const Text('전체 백업'),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: TextField(
                  controller: _search,
                  decoration: InputDecoration(
                    hintText: '경로 / 파일명 검색',
                    prefixIcon: const Icon(Icons.search_rounded),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    FilterChip(
                      selected: !_userDataOnly,
                      label: const Text('전체 파일'),
                      onSelected: (bool v) {
                        if (v) setState(() => _userDataOnly = false);
                      },
                    ),
                    FilterChip(
                      selected: _userDataOnly,
                      label: const Text('데이터·백업 추정'),
                      onSelected: (bool v) {
                        if (v) setState(() => _userDataOnly = true);
                      },
                    ),
                    Text(
                      '${visible.length}개',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade700,
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: visible.isEmpty
                          ? null
                          : _downloadVisibleSubset,
                      icon: const Icon(Icons.folder_zip_outlined, size: 18),
                      label: const Text('표시된 파일만 받기…'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.separated(
                  controller: scroll,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (BuildContext _, int i) {
                    final f = visible[i];
                    final isBusy = _busyPath == f.relativePath;
                    return Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.lightBlue.shade50),
                      ),
                      child: ListTile(
                        leading: Icon(
                          _iconForFile(f.name),
                          color: Colors.lightBlue.shade700,
                        ),
                        title: Text(
                          f.relativePath,
                          style: const TextStyle(
                            fontSize: 13,
                            fontFamily: 'Menlo',
                          ),
                        ),
                        subtitle: Text(
                          '${_humanSize(f.sizeBytes)} · ${_humanTime(f.lastModified)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: isBusy
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                ),
                              )
                            : IconButton(
                                tooltip: 'Mac으로 다운로드',
                                onPressed: () => _download(f),
                                icon: const Icon(Icons.download_rounded),
                              ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _download(DeviceFile f) async {
    setState(() => _busyPath = f.relativePath);
    try {
      final home = Platform.environment['HOME'] ?? '/tmp';
      final dir = Directory(
        '$home/Library/Caches/dev.rogan.deletefix/containers/${widget.bundleId}',
      );
      await dir.create(recursive: true);
      final dest = _ctl.destinationPathForAppDataFile(dir.path, f);
      await Directory(File(dest).parent.path).create(recursive: true);
      await _ctl.copyFromDevice(
        deviceId: widget.deviceId,
        domainType: 'appDataContainer',
        domainIdentifier: widget.bundleId,
        source: f.relativePath.isNotEmpty ? f.relativePath : f.name,
        destinationPath: dest,
      );
      await revealInFinder(dest);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${f.name} 다운로드 완료'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('다운로드 실패: $e'),
          backgroundColor: Colors.red.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyPath = null);
    }
  }

  Future<void> _downloadVisibleSubset() async {
    final subset = _matchingFiles();
    if (subset.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('받을 파일이 없어요. 필터나 검색을 바꿔 보세요.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final String? parent = await FixShortcuts.pickFolder(
      prompt: '받을 상위 폴더를 선택하세요',
    );
    if (parent == null || !mounted) return;
    final String p = parent.replaceAll(RegExp(r'/+$'), '');
    final String stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
    final String short = widget.bundleId.contains('.')
        ? widget.bundleId.split('.').last
        : widget.bundleId;
    final String destRoot = '$p/DeleteFix_partial_${short}_$stamp';

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        title: Text('iPhone에서 복사 중…'),
        content: SizedBox(
          height: 72,
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                SizedBox(width: 16),
                Expanded(
                  child: Text(
                    '표시된 파일만 devicectl로 가져오는 중이에요. '
                    '파일이 많으면 시간이 걸릴 수 있어요.',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    try {
      final int n = await _ctl.copyAppDataFileSubset(
        deviceId: widget.deviceId,
        bundleId: widget.bundleId,
        files: subset,
        destinationRoot: destRoot,
      );
      if (mounted) Navigator.of(context).pop();
      await revealInFinder(destRoot);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$n개 파일을 저장했어요: $destRoot'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (mounted) Navigator.of(context).pop();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('일부 복사 실패: $e'),
          backgroundColor: Colors.red.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}

class _CrashViewerDialog extends StatelessWidget {
  const _CrashViewerDialog({
    required this.crash,
    required this.header,
    required this.rawText,
    required this.localPath,
  });
  final DeviceFile crash;
  final CrashHeader? header;
  final String rawText;
  final String localPath;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
              child: Row(
                children: <Widget>[
                  const Icon(
                    Icons.bug_report_rounded,
                    color: Colors.deepOrange,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      crash.name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'Menlo',
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            if (header != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    if (header!.appName.isNotEmpty)
                      _Tag(label: 'app', value: header!.appName),
                    if (header!.bundleId != null)
                      _Tag(label: '앱 ID', value: header!.bundleId!),
                    if (header!.appVersion != null)
                      _Tag(label: 'version', value: header!.appVersion!),
                    if (header!.osVersion != null)
                      _Tag(label: 'os', value: header!.osVersion!),
                    if (header!.bugType != null)
                      _Tag(label: 'bug_type', value: header!.bugType!),
                  ],
                ),
              ),
            const Divider(height: 1),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SelectableText(
                  rawText,
                  style: const TextStyle(
                    fontSize: 12,
                    fontFamily: 'Menlo',
                    height: 1.4,
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton.icon(
                    onPressed: () => revealInFinder(localPath),
                    icon: const Icon(Icons.folder_open_rounded),
                    label: const Text('Finder에서 열기'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.lightBlue.shade50,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text.rich(
        TextSpan(
          children: <InlineSpan>[
            TextSpan(
              text: '$label  ',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Colors.lightBlue.shade800,
              ),
            ),
            TextSpan(
              text: value,
              style: const TextStyle(fontSize: 12, fontFamily: 'Menlo'),
            ),
          ],
        ),
      ),
    );
  }
}

IconData _iconForFile(String name) {
  final n = name.toLowerCase();
  if (n.endsWith('.plist')) return Icons.settings_rounded;
  if (n.endsWith('.json')) return Icons.data_object_rounded;
  if (n.endsWith('.sqlite') || n.endsWith('.db'))
    return Icons.table_rows_rounded;
  if (n.endsWith('.txt') || n.endsWith('.log')) return Icons.article_rounded;
  if (n.endsWith('.png') || n.endsWith('.jpg') || n.endsWith('.jpeg')) {
    return Icons.image_rounded;
  }
  return Icons.insert_drive_file_rounded;
}

String _humanSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

String _humanTime(DateTime? t) {
  if (t == null) return '시간 정보 없음';
  final local = t.toLocal();
  final now = DateTime.now();
  final diff = now.difference(local);
  if (diff.inMinutes < 1) return '방금 전';
  if (diff.inHours < 1) return '${diff.inMinutes}분 전';
  if (diff.inDays < 1) return '${diff.inHours}시간 전';
  if (diff.inDays < 7) return '${diff.inDays}일 전';
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
}

/// Sheet that lists every `.ips` crash log on the phone with download/view.
class AllCrashesSheet extends StatefulWidget {
  const AllCrashesSheet({
    super.key,
    required this.deviceId,
    required this.crashes,
    required this.onRefresh,
    required this.loading,
  });
  final String deviceId;
  final List<DeviceFile> crashes;
  final Future<void> Function() onRefresh;
  final bool loading;

  @override
  State<AllCrashesSheet> createState() => _AllCrashesSheetState();
}

class _AllCrashesSheetState extends State<AllCrashesSheet> {
  final TextEditingController _search = TextEditingController();
  final DeviceCtl _ctl = const DeviceCtl();
  String _query = '';
  String? _busy;

  @override
  void initState() {
    super.initState();
    _search.addListener(
      () => setState(() => _query = _search.text.trim().toLowerCase()),
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible =
        widget.crashes.where((DeviceFile f) {
          if (f.isDirectory) return false;
          if (!f.name.toLowerCase().endsWith('.ips')) return false;
          if (f.name.toLowerCase().contains('analytics-')) return false;
          if (_query.isEmpty) return true;
          return f.relativePath.toLowerCase().contains(_query);
        }).toList()..sort((DeviceFile a, DeviceFile b) {
          final aT = a.lastModified ?? DateTime.fromMillisecondsSinceEpoch(0);
          final bT = b.lastModified ?? DateTime.fromMillisecondsSinceEpoch(0);
          return bT.compareTo(aT);
        });
    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      minChildSize: 0.5,
      expand: false,
      builder: (BuildContext ctx, ScrollController scroll) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFFF4FAFF),
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: <Widget>[
              const SizedBox(height: 8),
              Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '폰 크래시 로그 (${visible.length})',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '다시 가져오기',
                      onPressed: widget.loading ? null : widget.onRefresh,
                      icon: widget.loading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: TextField(
                  controller: _search,
                  decoration: InputDecoration(
                    hintText: '앱 이름 / Runner / 번들ID 검색',
                    prefixIcon: const Icon(Icons.search_rounded),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: ListView.separated(
                  controller: scroll,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (BuildContext _, int i) {
                    final f = visible[i];
                    final busy = _busy == f.relativePath;
                    return Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.lightBlue.shade50),
                      ),
                      child: ListTile(
                        leading: const Icon(
                          Icons.warning_amber_rounded,
                          color: Colors.deepOrange,
                        ),
                        title: Text(
                          f.name,
                          style: const TextStyle(
                            fontSize: 13,
                            fontFamily: 'Menlo',
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${_humanTime(f.lastModified)} · ${_humanSize(f.sizeBytes)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: busy
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                ),
                              )
                            : const Icon(Icons.chevron_right_rounded),
                        onTap: () => _viewCrash(f),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _viewCrash(DeviceFile f) async {
    setState(() => _busy = f.relativePath);
    try {
      final home = Platform.environment['HOME'] ?? '/tmp';
      final dir = Directory('$home/Library/Caches/dev.rogan.deletefix/crashes');
      await dir.create(recursive: true);
      final dest = '${dir.path}/${f.name}';
      if (!await File(dest).exists()) {
        await _ctl.copyFromDevice(
          deviceId: widget.deviceId,
          domainType: 'systemCrashLogs',
          source: f.relativePath,
          destinationPath: dest,
        );
      }
      final header = await readCrashHeader(dest);
      final raw = await File(dest).readAsString();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720, maxHeight: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
                  child: Row(
                    children: <Widget>[
                      const Icon(
                        Icons.bug_report_rounded,
                        color: Colors.deepOrange,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          f.name,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            fontFamily: 'Menlo',
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                if (header != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        if (header.appName.isNotEmpty)
                          _Tag(label: 'app', value: header.appName),
                        if (header.bundleId != null)
                          _Tag(label: '앱 ID', value: header.bundleId!),
                        if (header.appVersion != null)
                          _Tag(label: 'version', value: header.appVersion!),
                        if (header.osVersion != null)
                          _Tag(label: 'os', value: header.osVersion!),
                      ],
                    ),
                  ),
                const Divider(height: 1),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: SelectableText(
                      raw,
                      style: const TextStyle(
                        fontSize: 12,
                        fontFamily: 'Menlo',
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('크래시 로드 실패: $e'),
          backgroundColor: Colors.red.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }
}

String _defaultIosBackupDirectory(
  String parent,
  String appName,
  String bundleId,
) {
  final DateTime t = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final String ts =
      '${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}';
  final String raw = appName.replaceAll(RegExp(r'[/\\:?*"<>|]'), '_').trim();
  final String label = raw.isEmpty ? bundleId.split('.').last : raw;
  final String folder = 'DeleteFix_iOS_backup_${label}_$ts';
  final String p = parent.replaceAll(RegExp(r'/+$'), '');
  return '$p/$folder';
}

Future<void> runIosSandboxBackupFlow({
  required BuildContext context,
  required String deviceId,
  required String bundleId,
  required String appName,
}) async {
  final String? parent = await FixShortcuts.pickFolder(
    prompt: '백업 폴더를 넣을 상위 위치를 선택하세요',
  );
  if (!context.mounted || parent == null) return;
  final String dest = _defaultIosBackupDirectory(parent, appName, bundleId);
  final AppSandboxBackupResult? result =
      await showDialog<AppSandboxBackupResult?>(
        context: context,
        barrierDismissible: false,
        builder: (BuildContext dialogCtx) => _AppSandboxBackupProgressDialog(
          deviceId: deviceId,
          bundleId: bundleId,
          destinationRoot: dest,
          snackContext: context,
        ),
      );
  if (!context.mounted) return;
  if (result != null) {
    await revealInFinder(result.destinationPath);
    if (!context.mounted) return;
    final String msg = result.mode == AppSandboxBackupMode.singleDirectoryCopy
        ? '앱 데이터 전체를 이 Mac으로 받았습니다.'
        : '${result.fileCount ?? 0}개 파일을 받았습니다.';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
    );
    final uploaded = await showDialog<bool>(
      context: context,
      builder: (_) => _GoogleDriveBackupDialog(
        directoryPath: result.destinationPath,
        appName: appName,
      ),
    );
    if (!context.mounted || uploaded != true) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Google Drive 백업을 완료했습니다.')));
  }
}

class _GoogleDriveBackupDialog extends StatefulWidget {
  const _GoogleDriveBackupDialog({
    required this.directoryPath,
    required this.appName,
  });

  final String directoryPath;
  final String appName;

  @override
  State<_GoogleDriveBackupDialog> createState() =>
      _GoogleDriveBackupDialogState();
}

class _GoogleDriveBackupDialogState extends State<_GoogleDriveBackupDialog> {
  final _service = GoogleDriveBackupService.instance;
  final _clientId = TextEditingController();
  String? _email;
  String? _error;
  String _progress = '';
  bool _busy = false;
  bool _configured = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final values = await Future.wait([
      _service.email,
      _service.clientId,
      _service.isConfigured,
    ]);
    if (!mounted) return;
    setState(() {
      _email = values[0] as String?;
      _clientId.text = values[1] as String? ?? '';
      _configured = values[2] as bool;
    });
  }

  Future<void> _upload() async {
    setState(() {
      _busy = true;
      _error = null;
      _progress = 'Google Drive에 연결하는 중…';
    });
    try {
      if (_email == null) {
        await _service.connect(clientId: _clientId.text);
        _email = await _service.email;
        if (mounted) setState(() => _progress = '백업 파일을 업로드하는 중…');
      }
      final safeAppName = widget.appName.replaceAll(
        RegExp(r'[/\\:?*"<>|]'),
        '_',
      );
      final folderId = await _service.uploadBackupDirectory(
        directoryPath: widget.directoryPath,
        backupName:
            'Delete Fix · $safeAppName · ${DateTime.now().toIso8601String().replaceAll(':', '-')}',
        onProgress: (done, total, path) {
          if (mounted) setState(() => _progress = '$done / $total 파일 · $path');
        },
      );
      if (mounted) Navigator.of(context).pop(true);
      // The folder ID is kept in Drive's response only; avoid logging its private URL or ID.
      assert(folderId.isNotEmpty);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _busy = false;
          _progress = '';
        });
      }
    }
  }

  Future<void> _switchAccount() async {
    setState(() {
      _busy = true;
      _error = null;
      _progress = 'Google 계정 선택 화면을 여는 중…';
    });
    try {
      await _service.connect();
      final email = await _service.email;
      if (mounted) {
        setState(() {
          _email = email;
          _busy = false;
          _progress = '';
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _busy = false;
          _progress = '';
        });
      }
    }
  }

  @override
  void dispose() {
    _clientId.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Google Drive에 백업'),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '“${widget.appName}”의 iPhone 앱 데이터 전체를 Google Drive로 전송합니다. 백업에는 앱의 문서·설정·데이터베이스가 포함될 수 있습니다.',
          ),
          const SizedBox(height: 12),
          if (_email != null)
            Text('연결 계정: $_email')
          else ...[
            Text(
              _configured
                  ? '저장된 OAuth Desktop Client ID를 사용합니다. 필요하면 수정할 수 있습니다.'
                  : '처음 한 번 Google Cloud에서 Google Drive API와 OAuth Desktop 앱을 설정한 뒤 Client ID를 입력하세요. Desktop 앱 Client ID는 공개 식별자입니다.',
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _clientId,
              decoration: const InputDecoration(labelText: 'OAuth Client ID'),
            ),
          ],
          if (_progress.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(_progress),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            SelectableText(
              '실패: $_error',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    ),
    actions: [
      if (_email != null)
        TextButton(
          onPressed: _busy ? null : _switchAccount,
          child: const Text('계정 변경'),
        ),
      TextButton(
        onPressed: _busy ? null : () => Navigator.of(context).pop(false),
        child: const Text('로컬 백업만 유지'),
      ),
      FilledButton(
        onPressed: _busy ? null : _upload,
        child: Text(_email == null ? '연결하고 업로드' : '이 계정으로 업로드'),
      ),
    ],
  );
}

class _AppSandboxBackupProgressDialog extends StatefulWidget {
  const _AppSandboxBackupProgressDialog({
    required this.deviceId,
    required this.bundleId,
    required this.destinationRoot,
    required this.snackContext,
  });

  final String deviceId;
  final String bundleId;
  final String destinationRoot;
  final BuildContext snackContext;

  @override
  State<_AppSandboxBackupProgressDialog> createState() =>
      _AppSandboxBackupProgressDialogState();
}

class _AppSandboxBackupProgressDialogState
    extends State<_AppSandboxBackupProgressDialog> {
  final DeviceCtl _ctl = const DeviceCtl();
  String _status = 'iPhone에서 앱 샌드박스를 받는 중…';
  double? _fraction;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    try {
      final AppSandboxBackupResult result = await _ctl
          .backupAppSandboxToDirectory(
            deviceId: widget.deviceId,
            bundleId: widget.bundleId,
            destinationRoot: widget.destinationRoot,
            onProgress: (int c, int t, String p) {
              if (!mounted) return;
              setState(() {
                _fraction = t > 0 ? c / t : null;
                _status = '$c / $t 파일\n$p';
              });
            },
          );
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context).pop();
      if (widget.snackContext.mounted) {
        ScaffoldMessenger.maybeOf(widget.snackContext)?.showSnackBar(
          SnackBar(
            content: Text('백업 실패: $e'),
            backgroundColor: Colors.red.shade700,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('iPhone 앱 데이터 백업'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (_fraction != null)
              LinearProgressIndicator(value: _fraction!.clamp(0.0, 1.0))
            else
              const LinearProgressIndicator(),
            const SizedBox(height: 16),
            SelectionArea(
              child: Text(
                _status,
                style: const TextStyle(
                  fontSize: 12,
                  fontFamily: 'Menlo',
                  height: 1.35,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              widget.destinationRoot,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
            ),
          ],
        ),
      ),
    );
  }
}
