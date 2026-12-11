import 'dart:async';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';

import 'package:flutter/services.dart';

import 'android_aab_export.dart';
import 'android_aab_path_gate.dart';
import 'android_apk_export.dart';
import 'android_apk_path_gate.dart';
import 'terminal_only_build_policy.dart';
import 'android_device_install.dart';
import 'project_build_health_sheet.dart';
import 'android_device_probe.dart';
import 'deploy_backlog_banner.dart';
import 'deploy_tab_guard.dart';
import 'deploy_track_store.dart';
import 'android_export_prefs.dart';
import 'android_folder_actions.dart';
import 'android_manual_terminal_recipe.dart';
import 'android_project.dart';
import 'android_recipient_install_sheet.dart';
import 'android_play_store_sheet.dart';
import 'android_sender_share_sheet.dart';
import 'android_usb_install_sheet.dart';
import 'build_artifact_paths.dart';
import 'build_output_info_sheet.dart';
import 'android_delivery_panel.dart';
import 'mac_apps_tab.dart';
import 'models.dart';
import 'project_display_name.dart';
import 'project_store.dart';
import 'shared_search_query.dart';
import 'source_roots.dart';
import 'unified_scan_coordinator.dart';
import 'job_retry.dart';
import 'jobs.dart';

/// Android APK export tab — same **source folders** as iPhone/Mac; builds a
/// shareable `.apk` for KakaoTalk (sideload on recipient's phone).
class AndroidExportTab extends StatefulWidget {
  const AndroidExportTab({super.key, this.onOpenDeployQueue});

  final VoidCallback? onOpenDeployQueue;

  @override
  State<AndroidExportTab> createState() => _AndroidExportTabState();
}

class _AndroidExportTabState extends State<AndroidExportTab> {
  final TextEditingController _search = TextEditingController();
  VoidCallback? _unbindSearch;
  String _query = '';
  bool _dragActive = false;
  String? _focusedRootPath;
  final Set<String> _busyRoots = <String>{};
  ConnectedAndroidDevice? _connectedAndroid;
  bool _loadingAndroidDevice = false;

  @override
  void initState() {
    super.initState();
    _unbindSearch = SharedSearchQuery.instance.bind(
      _search,
      onLocalChange: () {
        if (mounted) setState(() => _query = _search.text.trim().toLowerCase());
      },
    );
    _query = _search.text.trim().toLowerCase();
    SourceRoots.instance.addListener(_onStore);
    ProjectStore.instance.addListener(_onStore);
    AndroidExportPrefs.instance.addListener(_onStore);
    () async {
      if (ProjectStore.instance.projects.isEmpty &&
          ProjectStore.instance.scannedAt == null) {
        unawaited(
          UnifiedScanCoordinator.instance.refresh(
            scanProjects: true,
            scanMacApps: false,
          ),
        );
      }
      unawaited(_refreshAndroidDevice());
    }();
  }

  Future<void> _refreshAndroidDevice() async {
    setState(() => _loadingAndroidDevice = true);
    _connectedAndroid = await AndroidDeviceProbe.pickDefaultReadyDevice();
    if (mounted) setState(() => _loadingAndroidDevice = false);
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    SourceRoots.instance.removeListener(_onStore);
    ProjectStore.instance.removeListener(_onStore);
    AndroidExportPrefs.instance.removeListener(_onStore);
    _unbindSearch?.call();
    _search.dispose();
    super.dispose();
  }

  Future<void> _onDrop(List<XFile> files) async {
    int added = 0;
    for (final XFile f in files) {
      final String path = SourceRoots.normalizeDroppedPath(f.path);
      final FileStat stat = await FileStat.stat(path);
      if (stat.type == FileSystemEntityType.directory) {
        if (await SourceRoots.instance.add(path)) added++;
      }
    }
    if (added > 0) {
      unawaited(
        UnifiedScanCoordinator.instance.refresh(
          scanProjects: true,
          scanMacApps: false,
          force: true,
        ),
      );
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          added > 0 ? '✓ $added개 폴더 추가 — 프로젝트 스캔 중…' : '폴더만 놓을 수 있어요',
        ),
      ),
    );
  }

  bool _matchesQuery(FlutterProject p) {
    if (_query.isEmpty) return true;
    final String hay = '${p.folderName} ${p.packageName} ${p.rootPath}'
        .toLowerCase();
    return hay.contains(_query);
  }

  List<FlutterProject> _filter(List<FlutterProject> list) {
    return list.where((FlutterProject p) {
      if (!_matchesQuery(p)) return false;
      if (_focusedRootPath != null &&
          !p.rootPath.startsWith(_focusedRootPath!)) {
        return false;
      }
      return true;
    }).toList();
  }

  Future<void> _copyKakaoTerminalRecipe(FlutterProject project) async {
    final String export = await _plannedExportPath(project.rootPath);
    final String text = await AndroidManualTerminalRecipe.buildForClipboard(
      projectRoot: project.rootPath,
      exportApkPath: export,
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('▌ 카톡용 APK 터미널 명령을 클립보드에 복사했어요.'),
      ),
    );
  }

  Future<void> _copyDeviceInstallRecipe(FlutterProject project) async {
    final AndroidDeviceTarget? target =
        await AndroidDeviceInstall.resolveTarget(
          projectRoot: project.rootPath,
          liveDevice: _connectedAndroid,
        );
    if (target == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('adb에 연결된 폰이 없어요. USB 디버깅 후 새로 고침하세요.'),
        ),
      );
      return;
    }
    final String export = await _plannedExportPath(project.rootPath);
    final String? appId = await readAndroidApplicationId(project.rootPath);
    final String text =
        await AndroidManualTerminalRecipe.buildDeviceInstallRecipe(
          projectRoot: project.rootPath,
          adbSerial: target.adbSerial,
          exportApkPath: export,
          applicationId: appId,
        );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          target.usingRemembered
              ? '▌ 폰 설치 명령 복사 (직전 adb: ${target.adbSerial})'
              : '▌ 폰 설치 명령을 클립보드에 복사했어요.',
        ),
      ),
    );
  }

  Future<void> _installToConnectedDevice(FlutterProject project) async {
    if (_busyRoots.contains(project.rootPath)) return;
    final AndroidApkExportResult pre = await checkAndroidApkExportAllowed(
      project.rootPath,
    );
    if (!pre.success) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.orange.shade800,
          content: Text(pre.message),
        ),
      );
      return;
    }

    setState(() => _busyRoots.add(project.rootPath));
    final String appTitle = await ProjectDisplayName.resolveForAndroid(
      project.rootPath,
    );
    final Job job = JobController.instance.add(
      title: '$appTitle · Android 폰 설치',
      subtitle: 'USB · adb',
    );
    job.bindProjectRoot(project.rootPath);
    job.setRetrySpec(
      JobRetrySpec(
        kind: JobRetryKind.androidApkExport,
        projectRoot: project.rootPath,
        deviceId: _connectedAndroid?.serial,
        deviceDisplayName: _connectedAndroid?.displayLabel,
      ),
    );

    await AndroidDeviceInstall.buildAndInstallViaTerminal(
      projectRoot: project.rootPath,
      attachJob: job,
      liveDevice: _connectedAndroid,
      alsoExportKakao: true,
    );
    await waitForJobFinished(job);

    if (!mounted) return;
    setState(() => _busyRoots.remove(project.rootPath));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 10),
        content: Text(
          job.status == JobStatus.success
              ? '✓ Terminal 빌드·폰 설치 완료'
              : '✗ 실패 — 「명령 복사 (폰 설치)」로 수동 실행',
        ),
      ),
    );
  }

  Future<String> _plannedExportPath(String projectRoot) async {
    return BuildArtifactPaths.androidKakaoExportApkPath(projectRoot);
  }

  Future<void> _copyPlayStoreAabTerminalRecipe(FlutterProject project) async {
    final String export = await AndroidAabPathGate.defaultExportAabPath(
      project.rootPath,
    );
    final String text = await buildPlayStoreAabTerminalClipboard(
      projectRoot: project.rootPath,
      exportAabPath: export,
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('▌ Play Store AAB 터미널 한 줄을 복사했어요.'),
      ),
    );
  }

  Future<void> _exportAab(FlutterProject project) async {
    if (_busyRoots.contains(project.rootPath)) return;

    final DeployTabGuardVerdict guard = await DeployTabGuard.evaluate(
      tab: DeployActiveTab.android,
      project: project,
    );
    if (!mounted) return;
    if (!await DeployTabGuard.showIfBlocked(context, guard)) return;

    final AndroidAabExportResult pre = await checkAndroidAabExportAllowed(
      project.rootPath,
    );
    if (!pre.success) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 12),
          backgroundColor: Colors.orange.shade800,
          content: Text(pre.message),
        ),
      );
      return;
    }

    if (!mounted) return;
    final AndroidAabPathGateResult pathGate =
        await AndroidAabPathGate.confirmExportPath(
          context: context,
          projectRoot: project.rootPath,
        );
    if (!pathGate.confirmed || pathGate.exportAabPath == null) return;

    setState(() => _busyRoots.add(project.rootPath));
    final String appTitle = await ProjectDisplayName.resolveForAndroid(
      project.rootPath,
    );
    final Job job = JobController.instance.add(
      title: '$appTitle · Play Store AAB',
      subtitle: 'Android',
    );
    job.bindProjectRoot(project.rootPath);
    job.setRetrySpec(
      JobRetrySpec(
        kind: JobRetryKind.androidAabExport,
        projectRoot: project.rootPath,
      ),
    );
    job.appendLine('▌ AAB 저장 경로 확정: ${pathGate.exportAabPath}');
    if (pathGate.extraFlutterArgs.isNotEmpty) {
      job.appendLine(
        '▌ 로케일 dart-define: ${pathGate.extraFlutterArgs.join(' ')}',
      );
    }

    final AndroidAabExportResult result =
        await buildAndExportAndroidAabForPlayStore(
          projectRoot: project.rootPath,
          attachJob: job,
          exportAabPathOverride: pathGate.exportAabPath,
          extraFlutterArgs: pathGate.extraFlutterArgs,
        );
    if (!mounted) return;
    setState(() => _busyRoots.remove(project.rootPath));

    if (result.success && result.aabPath != null) {
      unawaited(AndroidFolderActions.revealAab(result.aabPath!));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 12),
          content: Text(
            result.usedTerminal
                ? '✓ Play Store AAB 준비 (Terminal) — Finder에서 Play Console에 업로드'
                : '✓ Play Store AAB 준비됨 — Finder에서 확인하세요',
          ),
          action: SnackBarAction(
            label: '업로드 안내',
            onPressed: () => unawaited(showAndroidPlayStoreSheet(context)),
          ),
        ),
      );
    } else if (!result.success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 10),
          backgroundColor: Colors.red.shade700,
          content: Text(result.message),
        ),
      );
    }
  }

  Future<void> _exportApk(FlutterProject project) async {
    if (_busyRoots.contains(project.rootPath)) return;

    final DeployTabGuardVerdict guard = await DeployTabGuard.evaluate(
      tab: DeployActiveTab.android,
      project: project,
    );
    if (!mounted) return;
    if (!await DeployTabGuard.showIfBlocked(context, guard)) return;

    final AndroidApkExportResult pre = await checkAndroidApkExportAllowed(
      project.rootPath,
    );
    if (!pre.success) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 12),
          backgroundColor: Colors.orange.shade800,
          content: Text(pre.message),
        ),
      );
      return;
    }

    if (!mounted) return;
    final AndroidApkPathGateResult pathGate =
        await AndroidApkPathGate.confirmExportPath(
          context: context,
          projectRoot: project.rootPath,
        );
    if (!pathGate.confirmed || pathGate.exportApkPath == null) return;

    setState(() => _busyRoots.add(project.rootPath));
    final String appTitle = await ProjectDisplayName.resolveForAndroid(
      project.rootPath,
    );
    final Job job = JobController.instance.add(
      title: '$appTitle · APK (카톡용)',
      subtitle: 'Android',
    );
    job.bindProjectRoot(project.rootPath);
    job.setRetrySpec(
      JobRetrySpec(
        kind: JobRetryKind.androidApkExport,
        projectRoot: project.rootPath,
      ),
    );
    job.appendLine('▌ APK 저장 경로 확정: ${pathGate.exportApkPath}');
    final AndroidApkExportResult result =
        await buildAndExportAndroidApkForKakao(
          projectRoot: project.rootPath,
          attachJob: job,
          exportApkPathOverride: pathGate.exportApkPath,
        );
    if (!mounted) return;
    setState(() => _busyRoots.remove(project.rootPath));

    if (result.success && result.apkPath != null) {
      unawaited(AndroidFolderActions.revealApk(result.apkPath!));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 12),
          content: Text(
            result.usedTerminal
                ? '✓ APK 준비 (Terminal) — Finder에서 파일을 카톡으로 보내세요'
                : '✓ APK 준비됨 — Finder에서 파일을 카톡으로 보내세요',
          ),
          action: SnackBarAction(
            label: '보내는 방법',
            onPressed: () => unawaited(showAndroidSenderShareSheet(context)),
          ),
        ),
      );
    } else if (!result.success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 10),
          backgroundColor: Colors.red.shade700,
          content: Text(result.message),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ProjectStore projStore = ProjectStore.instance;
    final List<FlutterProject> all = projStore.projects;
    final List<FlutterProject> androidOnes = flutterProjectsWithAndroid(all);
    final List<FlutterProject> noAndroid = flutterProjectsWithoutAndroid(all);
    final List<FlutterProject> visibleReady = _filter(androidOnes);
    final List<FlutterProject> visibleNoAndroid = _filter(noAndroid);

    return DropTarget(
      onDragEntered: (_) => setState(() => _dragActive = true),
      onDragExited: (_) => setState(() => _dragActive = false),
      onDragDone: (DropDoneDetails d) {
        setState(() => _dragActive = false);
        unawaited(_onDrop(d.files));
      },
      child: Stack(
        children: <Widget>[
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (widget.onOpenDeployQueue != null) ...<Widget>[
                  DeployBacklogTabBanner(
                    platform: DeployPlatform.android,
                    onOpenDeployQueue: widget.onOpenDeployQueue!,
                  ),
                  const SizedBox(height: 12),
                ],
                _AndroidCommandCenter(
                  projects: all,
                  androidProjects: androidOnes.length,
                  missingAndroidProjects: noAndroid.length,
                  busyRoots: _busyRoots.length,
                  loadingDevice: _loadingAndroidDevice,
                  device: _connectedAndroid,
                  onRefreshDevice: () => unawaited(_refreshAndroidDevice()),
                  onRescan: () => unawaited(ProjectStore.instance.rescan()),
                  onOpenPlayStoreGuide: () =>
                      unawaited(showAndroidPlayStoreSheet(context)),
                  onOpenRecipientGuide: () =>
                      unawaited(showAndroidRecipientInstallSheet(context)),
                  onOpenUsbGuide: () =>
                      unawaited(showAndroidUsbInstallSheet(context)),
                  onOpenSenderGuide: () =>
                      unawaited(showAndroidSenderShareSheet(context)),
                  onOpenKakaoFolder: () =>
                      unawaited(AndroidFolderActions.openKakaoExportFolder()),
                  onOpenAabFolder: () => unawaited(
                    AndroidFolderActions.openPlayStoreExportFolder(),
                  ),
                  onOpenOutputInfo: () =>
                      unawaited(showBuildOutputInfoSheet(context)),
                  sourcePanel: SourceRootsPanel(
                    roots: SourceRoots.instance.roots,
                    scanning: projStore.scanning,
                    projects: all,
                    projectsWithBuilds: androidOnes.length,
                    matchedAppCount: androidOnes.length,
                    scannedAt: projStore.scannedAt,
                    currentlyScanning: projStore.currentPath,
                    foundDuringScan: projStore.foundDuringScan,
                    focusedRootPath: _focusedRootPath,
                    projectListMode:
                        SourceRootsProjectListMode.androidReferenceOnly,
                    statsBuildLabel: 'Android',
                    matchLabel:
                        '${androidOnes.length}개 — APK(카톡) · Play Store AAB',
                    rootsEmptyHint:
                        '여기로 폴더를 끌어다 놓으면 android/ 가 있는 Flutter 프로젝트를 찾습니다.\n'
                        '배포는 **아래 APK 카드**에서 하세요 (Mac에 설치하는 버튼이 아닙니다).',
                    onRemove: (String p) async {
                      await SourceRoots.instance.remove(p);
                      if (_focusedRootPath == p) {
                        setState(() => _focusedRootPath = null);
                      }
                      unawaited(ProjectStore.instance.rescan());
                    },
                    onRescan: () => unawaited(ProjectStore.instance.rescan()),
                    onFocus: (String? p) =>
                        setState(() => _focusedRootPath = p),
                    onBuildHealthScan: () =>
                        ProjectBuildHealthSheet.show(context),
                  ),
                ),
                const SizedBox(height: 12),
                const TerminalOnlyBuildBanner(),
                const SizedBox(height: 12),
                TextField(
                  controller: _search,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '프로젝트 검색',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    filled: true,
                    fillColor: Colors.grey.shade50,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'APK 가능 ${androidOnes.length}개'
                  '${noAndroid.isNotEmpty ? ' · Android 없음 ${noAndroid.length}개' : ''}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Colors.grey.shade800,
                  ),
                ),
                const SizedBox(height: 8),
                if (androidOnes.isEmpty && noAndroid.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: Text(
                        projStore.scanning
                            ? '프로젝트 스캔 중…'
                            : 'Flutter 프로젝트가 없어요.\n'
                                  '위에 **내 프로젝트 폴더**를 놓아 주세요.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey.shade600),
                      ),
                    ),
                  )
                else ...<Widget>[
                  if (visibleReady.isEmpty && androidOnes.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        '검색/폴더 필터에 맞는 Android 프로젝트가 없어요.',
                        style: TextStyle(color: Colors.grey.shade600),
                      ),
                    ),
                  for (final FlutterProject p in visibleReady)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _AndroidProjectCard(
                        project: p,
                        busy: _busyRoots.contains(p.rootPath),
                        hasConnectedDevice: _connectedAndroid != null,
                        lastExport: AndroidExportPrefs.instance
                            .lastExportPathFor(p.rootPath),
                        lastAabExport: AndroidExportPrefs.instance
                            .lastAabExportPathFor(p.rootPath),
                        onSend: () => unawaited(_exportApk(p)),
                        onPlayStoreAab: () => unawaited(_exportAab(p)),
                        onMyDevice: () =>
                            unawaited(_installToConnectedDevice(p)),
                        onCopyDeviceTerminal: () =>
                            unawaited(_copyDeviceInstallRecipe(p)),
                        onCopyKakaoTerminal: () =>
                            unawaited(_copyKakaoTerminalRecipe(p)),
                        onCopyPlayStoreTerminal: () =>
                            unawaited(_copyPlayStoreAabTerminalRecipe(p)),
                        onUsbInstallGuide: () =>
                            unawaited(showAndroidUsbInstallSheet(context)),
                        onOpenBuildFolder: () => unawaited(
                          AndroidFolderActions.openProjectBuildOutputs(
                            p.rootPath,
                          ),
                        ),
                        onOpenSendFolder: () => unawaited(
                          AndroidFolderActions.openKakaoExportFolder(),
                        ),
                        onOpenPlayStoreFolder: () => unawaited(
                          AndroidFolderActions.openPlayStoreExportFolder(),
                        ),
                        onRevealLast: (String path) {
                          unawaited(AndroidFolderActions.revealApk(path));
                        },
                        onRevealLastAab: (String path) {
                          unawaited(AndroidFolderActions.revealAab(path));
                        },
                      ),
                    ),
                  if (visibleNoAndroid.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 16),
                    Text(
                      'Android 폴더 없음 — APK 불가',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: Colors.orange.shade900,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '이 앱들은 iPhone/Mac용 Flutter 프로젝트예요. '
                      'android/ 가 없어서 여기서는 APK를 만들 수 없습니다.',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade700,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final FlutterProject p in visibleNoAndroid)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _NoAndroidProjectCard(project: p),
                      ),
                  ],
                ],
              ],
            ),
          ),
          if (_dragActive)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.green.withValues(alpha: 0.08),
                child: Center(
                  child: Icon(
                    Icons.folder_open_rounded,
                    size: 64,
                    color: Colors.green.shade700,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _AndroidCommandCenter extends StatelessWidget {
  const _AndroidCommandCenter({
    required this.projects,
    required this.androidProjects,
    required this.missingAndroidProjects,
    required this.busyRoots,
    required this.loadingDevice,
    required this.device,
    required this.onRefreshDevice,
    required this.onRescan,
    required this.onOpenPlayStoreGuide,
    required this.onOpenRecipientGuide,
    required this.onOpenUsbGuide,
    required this.onOpenSenderGuide,
    required this.onOpenKakaoFolder,
    required this.onOpenAabFolder,
    required this.onOpenOutputInfo,
    required this.sourcePanel,
  });

  final List<FlutterProject> projects;
  final int androidProjects;
  final int missingAndroidProjects;
  final int busyRoots;
  final bool loadingDevice;
  final ConnectedAndroidDevice? device;
  final VoidCallback onRefreshDevice;
  final VoidCallback onRescan;
  final VoidCallback onOpenPlayStoreGuide;
  final VoidCallback onOpenRecipientGuide;
  final VoidCallback onOpenUsbGuide;
  final VoidCallback onOpenSenderGuide;
  final VoidCallback onOpenKakaoFolder;
  final VoidCallback onOpenAabFolder;
  final VoidCallback onOpenOutputInfo;
  final Widget sourcePanel;

  @override
  Widget build(BuildContext context) {
    final Widget activity = _AndroidActivityPanel(
      projects: projects,
      androidProjects: androidProjects,
      missingAndroidProjects: missingAndroidProjects,
      busyRoots: busyRoots,
      loadingDevice: loadingDevice,
      device: device,
      onRefreshDevice: onRefreshDevice,
      onOpenPlayStoreGuide: onOpenPlayStoreGuide,
      onOpenRecipientGuide: onOpenRecipientGuide,
      onOpenUsbGuide: onOpenUsbGuide,
      onOpenSenderGuide: onOpenSenderGuide,
      onOpenKakaoFolder: onOpenKakaoFolder,
      onOpenAabFolder: onOpenAabFolder,
      onOpenOutputInfo: onOpenOutputInfo,
    );
    final Widget picker = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _AndroidActionHeader(
          loadingDevice: loadingDevice,
          device: device,
          onRefresh: () {
            onRefreshDevice();
            onRescan();
          },
        ),
        const SizedBox(height: 10),
        sourcePanel,
      ],
    );

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final bool narrow = c.maxWidth < 720;
        if (narrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[activity, const SizedBox(height: 12), picker],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(flex: 6, child: activity),
            const SizedBox(width: 12),
            Expanded(flex: 4, child: picker),
          ],
        );
      },
    );
  }
}

class _AndroidActionHeader extends StatelessWidget {
  const _AndroidActionHeader({
    required this.loadingDevice,
    required this.device,
    required this.onRefresh,
  });

  final bool loadingDevice;
  final ConnectedAndroidDevice? device;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final bool targetReady = device != null;
    final Color accent = targetReady
        ? Colors.green.shade700
        : Colors.orange.shade800;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              targetReady ? Icons.android_rounded : Icons.adb_rounded,
              color: accent,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  targetReady ? 'Android 빌드 준비됨' : 'Android 선택 필요',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    color: Colors.grey.shade900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  targetReady
                      ? '${device!.displayLabel} · APK 설치 가능'
                      : 'USB 디버깅·adb 연결 후 새로고침',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '기기·프로젝트 새로고침',
            onPressed: loadingDevice ? null : onRefresh,
            icon: loadingDevice
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
    );
  }
}

class _AndroidActivityPanel extends StatelessWidget {
  const _AndroidActivityPanel({
    required this.projects,
    required this.androidProjects,
    required this.missingAndroidProjects,
    required this.busyRoots,
    required this.loadingDevice,
    required this.device,
    required this.onRefreshDevice,
    required this.onOpenPlayStoreGuide,
    required this.onOpenRecipientGuide,
    required this.onOpenUsbGuide,
    required this.onOpenSenderGuide,
    required this.onOpenKakaoFolder,
    required this.onOpenAabFolder,
    required this.onOpenOutputInfo,
  });

  final List<FlutterProject> projects;
  final int androidProjects;
  final int missingAndroidProjects;
  final int busyRoots;
  final bool loadingDevice;
  final ConnectedAndroidDevice? device;
  final VoidCallback onRefreshDevice;
  final VoidCallback onOpenPlayStoreGuide;
  final VoidCallback onOpenRecipientGuide;
  final VoidCallback onOpenUsbGuide;
  final VoidCallback onOpenSenderGuide;
  final VoidCallback onOpenKakaoFolder;
  final VoidCallback onOpenAabFolder;
  final VoidCallback onOpenOutputInfo;

  @override
  Widget build(BuildContext context) {
    final bool targetReady = device != null;
    final Color accent = targetReady
        ? Colors.green.shade700
        : Colors.orange.shade800;
    return Container(
      constraints: const BoxConstraints(minHeight: 420),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.android_rounded, color: Colors.green.shade700),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '지금 만들 수 있는 것',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: Colors.grey.shade900,
                  ),
                ),
              ),
              _AndroidStatusPill(
                label: targetReady ? 'ADB 연결됨' : '대기',
                color: accent,
              ),
            ],
          ),
          const SizedBox(height: 12),
          _AndroidDeviceBanner(
            loading: loadingDevice,
            device: device,
            onRefresh: onRefreshDevice,
          ),
          const SizedBox(height: 12),
          _AndroidStatsStrip(
            total: projects.length,
            androidReady: androidProjects,
            noAndroid: missingAndroidProjects,
            busy: busyRoots,
          ),
          const SizedBox(height: 12),
          Text(
            'Android · 배포 (카톡 APK / Play Store AAB)',
            style: TextStyle(
              fontWeight: FontWeight.w900,
              color: Colors.grey.shade900,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              TextButton.icon(
                onPressed: onOpenPlayStoreGuide,
                icon: const Icon(Icons.store_rounded),
                label: const Text('Play Store AAB 안내'),
              ),
              TextButton.icon(
                onPressed: onOpenRecipientGuide,
                icon: const Icon(Icons.help_outline_rounded),
                label: const Text('받는 사람 설치'),
              ),
              TextButton.icon(
                onPressed: onOpenUsbGuide,
                icon: const Icon(Icons.usb_rounded),
                label: const Text('USB-C 삼성폰 설치'),
              ),
              TextButton.icon(
                onPressed: onOpenSenderGuide,
                icon: const Icon(Icons.send_rounded),
                label: const Text('카톡으로 보내는 방법'),
              ),
              TextButton.icon(
                onPressed: onOpenKakaoFolder,
                icon: const Icon(Icons.folder_open_rounded),
                label: const Text('카톡 APK 폴더'),
              ),
              TextButton.icon(
                onPressed: onOpenAabFolder,
                icon: const Icon(Icons.folder_special_rounded),
                label: const Text('AAB 저장 폴더'),
              ),
              TextButton.icon(
                onPressed: onOpenOutputInfo,
                icon: const Icon(Icons.info_outline_rounded),
                label: const Text('출력 위치 설정'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AndroidStatsStrip extends StatelessWidget {
  const _AndroidStatsStrip({
    required this.total,
    required this.androidReady,
    required this.noAndroid,
    required this.busy,
  });

  final int total;
  final int androidReady;
  final int noAndroid;
  final int busy;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: _AndroidStatTile(
            label: '전체',
            value: '$total',
            color: Colors.grey.shade700,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _AndroidStatTile(
            label: 'Android',
            value: '$androidReady',
            color: Colors.green.shade700,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _AndroidStatTile(
            label: '대기',
            value: '$busy',
            color: Colors.indigo.shade700,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _AndroidStatTile(
            label: '없음',
            value: '$noAndroid',
            color: Colors.orange.shade800,
          ),
        ),
      ],
    );
  }
}

class _AndroidStatTile extends StatelessWidget {
  const _AndroidStatTile({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Colors.grey.shade700,
            ),
          ),
        ],
      ),
    );
  }
}

class _AndroidStatusPill extends StatelessWidget {
  const _AndroidStatusPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w900,
          color: color,
        ),
      ),
    );
  }
}

class _AndroidDeviceBanner extends StatelessWidget {
  const _AndroidDeviceBanner({
    required this.loading,
    required this.device,
    required this.onRefresh,
  });

  final bool loading;
  final ConnectedAndroidDevice? device;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.teal.shade50,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: <Widget>[
            Icon(Icons.adb_rounded, color: Colors.teal.shade800),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                loading
                    ? 'adb 기기 확인 중…'
                    : device != null
                    ? '연결됨: ${device!.displayLabel} · ${device!.serial}'
                    : '연결된 Android 없음 — USB 디버깅 · `adb devices`에 device 표시 필요',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  fontWeight: FontWeight.w600,
                  color: Colors.teal.shade900,
                ),
              ),
            ),
            IconButton(
              onPressed: loading ? null : onRefresh,
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'adb 새로 고침',
            ),
          ],
        ),
      ),
    );
  }
}

class _AndroidProjectCard extends StatelessWidget {
  const _AndroidProjectCard({
    required this.project,
    required this.busy,
    required this.hasConnectedDevice,
    required this.lastExport,
    required this.lastAabExport,
    required this.onSend,
    required this.onPlayStoreAab,
    required this.onMyDevice,
    required this.onCopyDeviceTerminal,
    required this.onCopyKakaoTerminal,
    required this.onCopyPlayStoreTerminal,
    required this.onUsbInstallGuide,
    required this.onOpenBuildFolder,
    required this.onOpenSendFolder,
    required this.onOpenPlayStoreFolder,
    required this.onRevealLast,
    required this.onRevealLastAab,
  });

  final FlutterProject project;
  final bool busy;
  final bool hasConnectedDevice;
  final String? lastExport;
  final String? lastAabExport;
  final VoidCallback onSend;
  final VoidCallback onPlayStoreAab;
  final VoidCallback onMyDevice;
  final VoidCallback onCopyDeviceTerminal;
  final VoidCallback onCopyKakaoTerminal;
  final VoidCallback onCopyPlayStoreTerminal;
  final VoidCallback onUsbInstallGuide;
  final VoidCallback onOpenBuildFolder;
  final VoidCallback onOpenSendFolder;
  final VoidCallback onOpenPlayStoreFolder;
  final void Function(String path) onRevealLast;
  final void Function(String path) onRevealLastAab;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.green.shade100),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.android_rounded, color: Colors.green.shade700),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    project.folderName,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.green.shade100,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'android/',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: Colors.green.shade900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              project.rootPath,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (lastExport != null) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                '마지막 APK: ${lastExport!.split('/').last}',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.green.shade800,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (lastAabExport != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                '마지막 AAB: ${lastAabExport!.split('/').last}',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.blue.shade800,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              onPressed: busy ? null : onPlayStoreAab,
              icon: const Icon(Icons.store_rounded, size: 20),
              label: const Text(
                '2단계 · Play Store AAB만 만들기 (.aab)',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
            const SizedBox(height: 10),
            AndroidDeliveryPanel(
              busy: busy,
              deviceConnected: hasConnectedDevice,
              onSend: onSend,
              onMyDevice: onMyDevice,
              advancedActions: <PlatformDeliveryAdvancedAction>[
                PlatformDeliveryAdvancedAction(
                  label: '명령 복사 (adb)',
                  icon: Icons.content_copy_rounded,
                  onPressed: onCopyDeviceTerminal,
                ),
                PlatformDeliveryAdvancedAction(
                  label: '명령 복사 (카톡 APK)',
                  icon: Icons.terminal_rounded,
                  onPressed: onCopyKakaoTerminal,
                ),
                PlatformDeliveryAdvancedAction(
                  label: '명령 복사 (Play AAB)',
                  icon: Icons.content_copy_rounded,
                  onPressed: onCopyPlayStoreTerminal,
                ),
                PlatformDeliveryAdvancedAction(
                  label: 'USB-C 설치 안내',
                  icon: Icons.usb_rounded,
                  onPressed: onUsbInstallGuide,
                ),
                PlatformDeliveryAdvancedAction(
                  label: 'Gradle 폴더',
                  icon: Icons.construction_rounded,
                  onPressed: onOpenBuildFolder,
                ),
                PlatformDeliveryAdvancedAction(
                  label: '보내기 폴더',
                  icon: Icons.folder_shared_rounded,
                  onPressed: onOpenSendFolder,
                ),
                PlatformDeliveryAdvancedAction(
                  label: 'AAB 저장 폴더',
                  icon: Icons.folder_special_rounded,
                  onPressed: onOpenPlayStoreFolder,
                ),
                if (lastExport != null)
                  PlatformDeliveryAdvancedAction(
                    label: '마지막 APK',
                    icon: Icons.file_open_rounded,
                    onPressed: () => onRevealLast(lastExport!),
                  ),
                if (lastAabExport != null)
                  PlatformDeliveryAdvancedAction(
                    label: '마지막 AAB',
                    icon: Icons.file_open_rounded,
                    onPressed: () => onRevealLastAab(lastAabExport!),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _NoAndroidProjectCard extends StatelessWidget {
  const _NoAndroidProjectCard({required this.project});

  final FlutterProject project;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.orange.shade50,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(Icons.block_rounded, color: Colors.orange.shade800, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    project.folderName,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: Colors.orange.shade900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '이 앱에는 **android/** 폴더가 없어요. '
                    'iPhone·Mac 전용 프로젝트입니다 — APK를 만들 수 없습니다.',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: Colors.orange.shade900,
                    ),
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
