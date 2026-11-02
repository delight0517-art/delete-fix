import 'dart:async';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_icon_resolver.dart';
import 'jobs.dart';
import 'mac_build_terminal.dart';
import 'terminal_only_build_policy.dart';
import 'build_shortcuts_store.dart';
import 'project_build_health_sheet.dart';
import 'build_shortcut.dart';
import 'deploy_backlog_project_icon.dart';
import 'deploy_track_store.dart';
import 'duplicate_project_groups.dart';
import 'mac_app_store.dart';
import 'mac_apps.dart';
import 'mac_diagnostics_sheet.dart';
import 'models.dart';
import 'native_apple_build.dart';
import 'project_display_name.dart';
import 'project_search_aliases.dart';
import 'project_store.dart';
import 'running_mac_apps.dart';
import 'services.dart';
import 'shared_search_query.dart';
import 'silent_log.dart';
import 'sibling_install_prefs.dart';
import 'source_roots.dart';
import 'unified_scan_coordinator.dart';
import 'ui/safe_bottom_sheet.dart';

/// How [SourceRootsPanel] lists per-project actions (Mac vs iPhone vs Android).
enum SourceRootsProjectListMode {
  /// Mac tab: 맥 배포 · Terminal (macOS).
  macDeploy,

  /// iPhone tab: 폰에 빌드 · Terminal (iOS) — driven by callbacks.
  iphoneDeploy,

  /// Android tab: folder list only — APK cards below handle deploy.
  androidReferenceOnly,
}

/// Top-level body for the "Mac" tab — mirrors the iPhone tab in shape so the
/// user gets the same vocabulary regardless of which device they're looking
/// at.
class MacAppsTab extends StatefulWidget {
  const MacAppsTab({super.key});

  @override
  State<MacAppsTab> createState() => _MacAppsTabState();
}

class _MacAppsTabState extends State<MacAppsTab> {
  final TextEditingController _search = TextEditingController();
  VoidCallback? _unbindSearch;
  final Set<MacAppPlatform> _selectedPlatforms = <MacAppPlatform>{};
  String _query = '';
  bool _dragActive = false;

  /// "Show only apps that we matched to a project from my source folders."
  /// Defaults to true so the moment the user adds a folder, they see only
  /// their own apps instead of every Mac app.
  bool _onlyMine = true;

  /// Optional: when the user clicks a root chip, focus to apps that match
  /// projects under that exact root prefix.
  String? _focusedRootPath;

  @override
  void initState() {
    super.initState();
    _unbindSearch = SharedSearchQuery.instance.bind(
      _search,
      onLocalChange: () {
        if (mounted) {
          setState(() => _query = _search.text.trim().toLowerCase());
        }
      },
    );
    _query = _search.text.trim().toLowerCase();
    MacAppStore.instance.addListener(_onStore);
    SourceRoots.instance.addListener(_onStore);
    ProjectStore.instance.addListener(_onStore);
    RunningAppsService.instance.addListener(_onStore);
    RunningAppsService.instance.start();
    () async {
      await MacAppStore.instance.load();
      if (ProjectStore.instance.scannedAt == null) {
        unawaitedWithLog(
          UnifiedScanCoordinator.instance.refresh(
            scanProjects: true,
            scanMacApps: true,
          ),
          'mac_unified_initial',
        );
      }
    }();
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    MacAppStore.instance.removeListener(_onStore);
    SourceRoots.instance.removeListener(_onStore);
    ProjectStore.instance.removeListener(_onStore);
    RunningAppsService.instance.removeListener(_onStore);
    // RunningAppsService is now started/stopped at the home-screen level so
    // the toolbar 「Mac 진단」 sheet keeps fresh data even when this tab is
    // not the visible one. Do NOT stop the singleton here.
    _unbindSearch?.call();
    _search.dispose();
    super.dispose();
  }

  /// Accepts dropped folders. Files/non-folders show a snackbar so the user
  /// is never left wondering "did anything happen?".
  Future<void> _onDrop(List<XFile> files) async {
    int added = 0;
    int duplicates = 0;
    final List<String> ignored = <String>[];
    String? lastAddedPath;
    for (final XFile f in files) {
      final String path = SourceRoots.normalizeDroppedPath(f.path);
      final FileStat stat = await FileStat.stat(path);
      if (stat.type == FileSystemEntityType.directory) {
        final bool wasNew = await SourceRoots.instance.add(path);
        if (wasNew) {
          added++;
          lastAddedPath = path;
        } else {
          duplicates++;
        }
      } else {
        ignored.add(f.path.split('/').last);
      }
    }
    if (added > 0 || duplicates > 0) {
      unawaitedWithLog(
        UnifiedScanCoordinator.instance.refresh(
          scanProjects: true,
          scanMacApps: true,
          force: true,
        ),
        'mac_drop_rescan',
      );
    }
    if (!mounted) return;

    // Auto-focus the just-added folder so the user instantly sees only their
    // own apps, instead of being lost in the full /Applications list.
    if (added == 1 && lastAddedPath != null) {
      setState(() {
        _focusedRootPath = lastAddedPath;
        _onlyMine = true;
      });
    } else if (added > 0) {
      setState(() => _onlyMine = true);
    }

    final ScaffoldMessengerState scaffold = ScaffoldMessenger.of(context);
    final List<String> bits = <String>[];
    if (added > 0) bits.add('✓ $added개 폴더 추가');
    if (duplicates > 0) bits.add('이미 있던 폴더 $duplicates개');
    if (ignored.isNotEmpty) bits.add('파일은 무시됨 (${ignored.length})');
    final String message = bits.isEmpty
        ? '아무것도 처리하지 못했어요.'
        : '${bits.join(" · ")} — 지금 안에 있는 프로젝트를 읽는 중…';
    scaffold.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 4),
        action: added > 0
            ? SnackBarAction(
                label: '폴더 보기',
                onPressed: () {
                  if (lastAddedPath != null) {
                    Process.run('open', <String>['-R', lastAddedPath]);
                  }
                },
              )
            : null,
      ),
    );
  }

  /// Returns the apps the user should see, after applying:
  ///   1. platform filter, 2. text search, 3. "내 프로젝트만 보기" focus,
  ///   4. "이 폴더 안 프로젝트만" focus.
  List<MacApp> _visibleApps(
    Map<String, List<MacAppSourceMatch>> matchesByBundlePath,
  ) {
    final List<MacApp> apps = MacAppStore.instance.apps;
    return apps.where((MacApp a) {
      if (_selectedPlatforms.isNotEmpty &&
          !_selectedPlatforms.contains(a.platform)) {
        return false;
      }
      if (_query.isNotEmpty) {
        final hit =
            a.name.toLowerCase().contains(_query) ||
            (a.bundleId?.toLowerCase().contains(_query) ?? false) ||
            a.bundlePath.toLowerCase().contains(_query);
        if (!hit) return false;
      }
      if (_onlyMine || _focusedRootPath != null) {
        final List<MacAppSourceMatch> matches =
            matchesByBundlePath[a.bundlePath] ?? const <MacAppSourceMatch>[];
        if (matches.isEmpty) return false;
        if (_focusedRootPath != null) {
          final hit = matches.any(
            (MacAppSourceMatch m) =>
                m.project.rootPath.startsWith(_focusedRootPath!),
          );
          if (!hit) return false;
        }
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final store = MacAppStore.instance;
    final ProjectStore projStore = ProjectStore.instance;
    final projects = projStore.projects;

    // Apps in the unfiltered list that we matched to a project — used as the
    // count next to the "내 프로젝트만 보기" toggle. Reuse the same match
    // results for filters and cards below instead of repeating the project
    // matching pass for every app during each widget rebuild.
    final Map<String, List<MacAppSourceMatch>> matchesByBundlePath =
        <String, List<MacAppSourceMatch>>{};
    int matchedCount = 0;
    for (final MacApp a in store.apps) {
      final List<MacAppSourceMatch> matches =
          matchMacAppToProjects(a, projects);
      matchesByBundlePath[a.bundlePath] = matches;
      if (matches.isNotEmpty) matchedCount++;
    }
    final List<MacApp> apps = _visibleApps(matchesByBundlePath);

    return DropTarget(
      onDragEntered: (_) => setState(() => _dragActive = true),
      onDragExited: (_) => setState(() => _dragActive = false),
      onDragDone: (DropDoneDetails d) {
        setState(() => _dragActive = false);
        _onDrop(d.files);
      },
      child: Stack(
        children: <Widget>[
          ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            children: <Widget>[
              _MacCommandCenter(
                projects: projects,
                appCount: store.apps.length,
                matchedCount: matchedCount,
                scannedAt: store.scannedAt,
                scanning: store.scanning,
                done: store.progressDone,
                total: store.progressTotal,
                onlyMineActive: _onlyMine,
                onRescanApps: store.rescan,
                runningPanel: _RunningNowPanel(
                  running: RunningAppsService.instance.apps,
                  busy: RunningAppsService.instance.busy,
                  lastAt: RunningAppsService.instance.lastAt,
                  projects: projects,
                  onRefresh: () => unawaitedWithLog(
                    RunningAppsService.instance.refresh(),
                    'mac_running_refresh',
                  ),
                  onAdoptIntoScan: () => unawaitedWithLog(
                    MacAppStore.instance.rescan(),
                    'mac_running_adopt',
                  ),
                  onlyMineActive: _onlyMine,
                ),
                sourcePanel: SourceRootsPanel(
                  roots: SourceRoots.instance.roots,
                  scanning: projStore.scanning,
                  projects: projects,
                  projectsWithBuilds: projects
                      .where((FlutterProject p) => p.recentMacAppPath != null)
                      .length,
                  matchedAppCount: matchedCount,
                  scannedAt: projStore.scannedAt,
                  currentlyScanning: projStore.currentPath,
                  foundDuringScan: projStore.foundDuringScan,
                  focusedRootPath: _focusedRootPath,
                  onRemove: (String p) async {
                    await SourceRoots.instance.remove(p);
                    if (_focusedRootPath == p) {
                      setState(() => _focusedRootPath = null);
                    }
                    unawaitedWithLog(projStore.rescan(), 'mac_remove_root');
                  },
                  onRescan: () =>
                      unawaitedWithLog(projStore.rescan(), 'mac_manual_rescan'),
                  onFocus: (String? p) => setState(() => _focusedRootPath = p),
                  onRename: (FlutterProject p, String newName) async {
                    final String? err = await renameProjectFolder(p, newName);
                    if (err != null && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(err),
                          backgroundColor: Colors.red.shade700,
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    } else if (err == null && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('✓ 폴더 이름 변경: $newName'),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                      setState(() {});
                    }
                    return err;
                  },
                  onTerminalBuildMac: (BuildContext ctx, FlutterProject p) =>
                      MacBuildTerminal.launchWithSnack(
                        context: ctx,
                        project: p,
                      ),
                  onCopyMacTerminalRecipe:
                      (BuildContext ctx, FlutterProject p) => unawaited(
                        MacBuildTerminal.copyRecipe(project: p, context: ctx),
                      ),
                  onBuildHealthScan: () =>
                      ProjectBuildHealthSheet.show(context),
                ),
              ),
              const SizedBox(height: 12),
              const TerminalOnlyBuildBanner(),
              const SizedBox(height: 12),
              _OnlyMineToggle(
                onlyMine: _onlyMine,
                matched: matchedCount,
                total: store.apps.length,
                hasRoots: SourceRoots.instance.roots.isNotEmpty,
                onChanged: (bool v) => setState(() => _onlyMine = v),
              ),
              const SizedBox(height: 16),
              _Filters(
                controller: _search,
                selected: _selectedPlatforms,
                onToggle: (MacAppPlatform p) {
                  setState(() {
                    if (_selectedPlatforms.contains(p)) {
                      _selectedPlatforms.remove(p);
                    } else {
                      _selectedPlatforms.add(p);
                    }
                  });
                },
              ),
              const SizedBox(height: 12),
              if (store.apps.isEmpty && !store.scanning)
                const _EmptyMacState()
              else if (apps.isEmpty)
                _NoMatchState(
                  onlyMineActive: _onlyMine || _focusedRootPath != null,
                  projectsScanning: projStore.scanning,
                  matchedCount: matchedCount,
                  onTurnOffOnlyMine: () => setState(() => _onlyMine = false),
                  onClearFocus: _focusedRootPath == null
                      ? null
                      : () => setState(() => _focusedRootPath = null),
                )
              else
                for (final MacApp app in apps)
                  Padding(
                    key: ValueKey<String>(app.bundlePath),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _MacAppCard(
                      app: app,
                      matches: matchesByBundlePath[app.bundlePath] ??
                          const <MacAppSourceMatch>[],
                    ),
                  ),
            ],
          ),
          if (_dragActive) const _FolderDropOverlay(),
        ],
      ),
    );
  }
}

/// Translucent overlay shown while the user is dragging a folder over the
/// Mac tab — gives instant visual feedback that they can drop here.
class _FolderDropOverlay extends StatelessWidget {
  const _FolderDropOverlay();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Positioned.fill(
      child: IgnorePointer(
        child: Container(
          color: scheme.primary.withValues(alpha: 0.10),
          child: Center(
            child: Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: scheme.primary,
                  width: 3,
                  style: BorderStyle.solid,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.create_new_folder_rounded,
                    color: scheme.primary,
                    size: 60,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '여기에 떨어뜨리면 그 폴더 안의\n모든 Cursor 프로젝트를 읽어요',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SourceRootsPanel extends StatelessWidget {
  const SourceRootsPanel({
    super.key,
    required this.roots,
    required this.scanning,
    required this.projects,
    required this.projectsWithBuilds,
    required this.matchedAppCount,
    required this.scannedAt,
    required this.currentlyScanning,
    required this.foundDuringScan,
    required this.focusedRootPath,
    required this.onRemove,
    required this.onRescan,
    required this.onFocus,
    this.title = '내 프로젝트 폴더',
    this.matchLabel,
    this.onBuildFlutterOverride,
    this.onTerminalBuildToPhone,
    this.onWirelessDeployToPhone,
    this.onCopyPhoneTerminalRecipe,
    this.onCopySiblingPhoneTerminalRecipe,
    this.onTerminalBuildMac,
    this.onCopyMacTerminalRecipe,
    this.buildOverrideIcon,
    this.buildOverrideTooltip,
    this.buildOverrideEnabled = true,
    this.busyRoots = const <String>{},
    this.onRename,
    this.onBuildHealthScan,
    this.projectListMode = SourceRootsProjectListMode.macDeploy,
    this.statsBuildLabel,
    this.rootsEmptyHint,
    this.deviceName,
  });
  final List<String> roots;
  final bool scanning;
  final List<FlutterProject> projects;
  int get projectCount => projects.length;

  /// Header label — `'내 프로젝트 폴더'` on Mac, customizable on iPhone.
  final String title;

  /// Override for the stats line's third metric. Default reads
  /// `'$matchedAppCount개가 설치된 앱과 매칭'`; iPhone tab uses
  /// `'$matchedAppCount개가 폰에 설치돼 있음'` etc.
  final String? matchLabel;

  /// When set, the per-row Flutter build button calls this instead of the
  /// built-in Mac rebuild. iPhone tab passes its "build to phone" action.
  final Future<void> Function(
    BuildContext context,
    FlutterProject project, {
    bool nativeInstallAsSeparateApp,
    bool flutterInstallAsSeparateApp,
  })?
  onBuildFlutterOverride;

  /// Skip in-app pipeline — open Terminal script (Mac + iPhone tabs).
  final Future<void> Function(
    BuildContext context,
    FlutterProject project, {
    bool flutterInstallAsSeparateApp,
    bool nativeInstallAsSeparateApp,
  })?
  onTerminalBuildToPhone;

  /// iPhone tab: wireless preflight + same install pipeline as in-app build.
  final Future<void> Function(
    BuildContext context,
    FlutterProject project, {
    bool flutterInstallAsSeparateApp,
  })?
  onWirelessDeployToPhone;

  /// iPhone tab: copy shell recipe (no Terminal.app auto-open).
  final Future<void> Function(BuildContext context, FlutterProject project)?
  onCopyPhoneTerminalRecipe;

  /// iPhone tab: copy recipe for sibling (separate app) bundle id.
  final Future<void> Function(BuildContext context, FlutterProject project)?
  onCopySiblingPhoneTerminalRecipe;

  /// Mac tab: open Terminal for `flutter build macos` / xcodebuild.
  final Future<void> Function(BuildContext context, FlutterProject project)?
  onTerminalBuildMac;

  /// Mac tab: copy shell recipe to clipboard.
  final void Function(BuildContext context, FlutterProject project)?
  onCopyMacTerminalRecipe;

  /// Icon for the override button. Defaults to `Icons.phone_iphone_rounded`
  /// when [onBuildFlutterOverride] is set.
  final IconData? buildOverrideIcon;

  /// Tooltip for the override button.
  final String? buildOverrideTooltip;

  /// Whether the override button is enabled (e.g. iPhone tab disables when
  /// no device is connected).
  final bool buildOverrideEnabled;

  /// Project root paths whose build button should render a spinner.
  final Set<String> busyRoots;

  /// Called when the user renames a project folder. Return a non-null error
  /// string to show as an error, or null on success.
  final Future<String?> Function(FlutterProject project, String newName)?
  onRename;

  /// Scans all [ProjectStore] projects — JVM patch + VPN signing hints.
  final VoidCallback? onBuildHealthScan;

  /// Mac deploy buttons vs iPhone cards vs Android name-only list.
  final SourceRootsProjectListMode projectListMode;

  /// Replaces "Mac 빌드" in the stats line (e.g. `'Android'` on Android tab).
  final String? statsBuildLabel;

  /// Shown when [roots] is empty (platform-specific drop hint).
  final String? rootsEmptyHint;

  /// Connected device name shown inside Terminal build buttons (iPhone tab).
  final String? deviceName;

  /// How many of those projects had a `build/macos/.../*.app` on disk.
  final int projectsWithBuilds;

  /// How many installed Mac apps the matcher tied back to one of these
  /// projects. Surfacing this answers the very common confusion of
  /// "I have 28 projects but only see 2 — why?".
  final int matchedAppCount;

  final DateTime? scannedAt;
  final String? currentlyScanning;
  final int foundDuringScan;
  final String? focusedRootPath;
  final ValueChanged<String> onRemove;
  final VoidCallback onRescan;
  final ValueChanged<String?> onFocus;

  @override
  Widget build(BuildContext context) {
    final bool iphoneMode = onBuildFlutterOverride != null;
    final Color panelFill = iphoneMode ? Colors.white : Colors.amber.shade50;
    final Color panelBorder = iphoneMode
        ? Colors.grey.shade200
        : Colors.amber.shade200;
    final Color panelAccent = iphoneMode
        ? Colors.grey.shade800
        : Colors.amber.shade900;

    return Container(
      padding: EdgeInsets.all(iphoneMode ? 12 : 14),
      decoration: BoxDecoration(
        color: panelFill,
        borderRadius: BorderRadius.circular(iphoneMode ? 12 : 14),
        border: Border.all(color: panelBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.folder_open_rounded, color: panelAccent, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: iphoneMode ? 14 : 15,
                    color: panelAccent,
                  ),
                ),
              ),
              if (onBuildHealthScan != null)
                IconButton(
                  tooltip: '전체 프로젝트 점검·자동 수리 (JVM·VPN 안내)',
                  onPressed: scanning ? null : onBuildHealthScan,
                  icon: Icon(
                    Icons.healing_rounded,
                    size: 18,
                    color: Colors.teal.shade800,
                  ),
                ),
              IconButton(
                tooltip: '프로젝트 다시 스캔',
                onPressed: scanning ? null : onRescan,
                icon: scanning
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (roots.isEmpty)
            Text(
              rootsEmptyHint ??
                  '여기로 폴더를 끌어다 놓으면, 그 안의 Flutter / Cursor 프로젝트를 다 읽어서 Mac 앱과 짝지어줍니다.',
              style: TextStyle(
                fontSize: 12,
                color: panelAccent.withValues(alpha: 0.85),
              ),
            )
          else ...<Widget>[
            Text(
              '프로젝트 $projectCount개'
              '${projectsWithBuilds > 0 ? ' · 빌드 $projectsWithBuilds' : ''}'
              '${matchedAppCount > 0 ? ' · 폰 매칭 $matchedAppCount' : ''}'
              '${scannedAt != null ? ' · ${_fmt(scannedAt!)}' : ''}',
              style: TextStyle(
                fontSize: 11,
                color: panelAccent.withValues(alpha: 0.8),
                fontWeight: FontWeight.w500,
              ),
            ),
            if (!iphoneMode) ...<Widget>[
              const SizedBox(height: 6),
              KindBreakdown(projects: projects),
              if (projectCount > 0 &&
                  matchedAppCount < projectCount) ...<Widget>[
                const SizedBox(height: 4),
                Text(
                  '왜 다 안 보여요? 빌드된 적 없는 프로젝트는 .app이 존재하지 않아 매칭이 불가능합니다. '
                  'Flutter는 `flutter build macos`, 네이티브는 `xcodebuild -scheme … -configuration Release` '
                  '한 번 돌리면 해당 프로젝트도 카드로 떠요.',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.amber.shade900,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            ],
            if (projects.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              AllProjectsList(
                projects: projects,
                projectListMode: projectListMode,
                onBuildFlutterOverride: onBuildFlutterOverride,
                onTerminalBuildToPhone: onTerminalBuildToPhone,
                onWirelessDeployToPhone: onWirelessDeployToPhone,
                onCopyPhoneTerminalRecipe: onCopyPhoneTerminalRecipe,
                onCopySiblingPhoneTerminalRecipe:
                    onCopySiblingPhoneTerminalRecipe,
                onTerminalBuildMac: onTerminalBuildMac,
                onCopyMacTerminalRecipe: onCopyMacTerminalRecipe,
                buildOverrideIcon: buildOverrideIcon,
                buildOverrideTooltip: buildOverrideTooltip,
                buildOverrideEnabled: buildOverrideEnabled,
                busyRoots: busyRoots,
                onRename: onRename,
                deviceName: deviceName,
              ),
            ],
          ],
          if (scanning) ...<Widget>[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: const LinearProgressIndicator(minHeight: 4),
            ),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: Colors.amber.shade800,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    currentlyScanning != null
                        ? '읽는 중: ${_short(currentlyScanning!)} '
                              '(지금까지 $foundDuringScan개 찾음)'
                        : '준비 중…',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.amber.shade900,
                      fontFamily: 'Menlo',
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (roots.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final String r in roots)
                  InputChip(
                    label: Text(r.split('/').last),
                    avatar: Icon(
                      focusedRootPath == r
                          ? Icons.center_focus_strong_rounded
                          : Icons.folder,
                      size: 16,
                      color: focusedRootPath == r
                          ? Colors.white
                          : Colors.amber.shade800,
                    ),
                    selected: focusedRootPath == r,
                    selectedColor: Colors.amber.shade700,
                    labelStyle: TextStyle(
                      color: focusedRootPath == r
                          ? Colors.white
                          : Colors.amber.shade900,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (bool sel) => onFocus(sel ? r : null),
                    onDeleted: () => onRemove(r),
                    deleteIcon: const Icon(Icons.close, size: 16),
                    tooltip: focusedRootPath == r
                        ? '클릭해서 포커스 해제'
                        : '$r\n클릭하면 이 폴더 안 프로젝트로 만든 앱만 봅니다.',
                  ),
                if (focusedRootPath != null)
                  ActionChip(
                    avatar: const Icon(Icons.clear_all_rounded, size: 16),
                    label: const Text('포커스 해제'),
                    onPressed: () => onFocus(null),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 6),
          Text(
            'Tip: 폴더 칩을 클릭하면 그 폴더 안 프로젝트로 만든 앱만 봅니다.',
            style: TextStyle(fontSize: 11, color: Colors.amber.shade900),
          ),
        ],
      ),
    );
  }

  String _fmt(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  /// Truncates a long path to fit one line: keeps the last two segments so
  /// the user still sees something meaningful.
  String _short(String path) {
    final parts = path.split('/');
    if (parts.length <= 4) return path;
    return '…/${parts.skip(parts.length - 3).join('/')}';
  }
}

/// Tiny row of "kind × count" chips so the user can answer at a glance:
/// "이 폴더 안에는 Flutter 28 / SwiftPM 2 / Xcode 4 / 워크스페이스 1 — 총 35개"
/// — without needing to expand the project list below.
class KindBreakdown extends StatelessWidget {
  const KindBreakdown({super.key, required this.projects});
  final List<FlutterProject> projects;

  @override
  Widget build(BuildContext context) {
    final Map<ProjectKind, int> counts = <ProjectKind, int>{};
    for (final FlutterProject p in projects) {
      counts[p.kind] = (counts[p.kind] ?? 0) + 1;
    }
    if (counts.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: <Widget>[
        for (final ProjectKind k in ProjectKind.values)
          if ((counts[k] ?? 0) > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: kindBgColor(k),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: kindBorderColor(k)),
              ),
              child: Text(
                '${k.label} ${counts[k]}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: kindTextColor(k),
                ),
              ),
            ),
      ],
    );
  }
}

/// Collapsed list of every project the scanner found, grouped under the
/// source folder that contains it. Answers the "왜 N개밖에 안 보여요?" Q
/// without the user having to fire up Finder.
class AllProjectsList extends StatefulWidget {
  const AllProjectsList({
    super.key,
    required this.projects,
    this.projectListMode = SourceRootsProjectListMode.macDeploy,
    this.onBuildFlutterOverride,
    this.onTerminalBuildToPhone,
    this.onWirelessDeployToPhone,
    this.onCopyPhoneTerminalRecipe,
    this.onCopySiblingPhoneTerminalRecipe,
    this.onTerminalBuildMac,
    this.onCopyMacTerminalRecipe,
    this.buildOverrideIcon,
    this.buildOverrideTooltip,
    this.buildOverrideEnabled = true,
    this.busyRoots = const <String>{},
    this.onRename,
    this.deviceName,
  });
  final List<FlutterProject> projects;
  final SourceRootsProjectListMode projectListMode;
  final String? deviceName;
  final Future<void> Function(
    BuildContext context,
    FlutterProject project, {
    bool nativeInstallAsSeparateApp,
    bool flutterInstallAsSeparateApp,
  })?
  onBuildFlutterOverride;
  final Future<void> Function(
    BuildContext context,
    FlutterProject project, {
    bool flutterInstallAsSeparateApp,
    bool nativeInstallAsSeparateApp,
  })?
  onTerminalBuildToPhone;
  final Future<void> Function(
    BuildContext context,
    FlutterProject project, {
    bool flutterInstallAsSeparateApp,
  })?
  onWirelessDeployToPhone;
  final Future<void> Function(BuildContext context, FlutterProject project)?
  onCopyPhoneTerminalRecipe;
  final Future<void> Function(BuildContext context, FlutterProject project)?
  onCopySiblingPhoneTerminalRecipe;
  final Future<void> Function(BuildContext context, FlutterProject project)?
  onTerminalBuildMac;
  final void Function(BuildContext context, FlutterProject project)?
  onCopyMacTerminalRecipe;
  final IconData? buildOverrideIcon;
  final String? buildOverrideTooltip;
  final bool buildOverrideEnabled;
  final Set<String> busyRoots;
  final Future<String?> Function(FlutterProject project, String newName)?
  onRename;

  @override
  State<AllProjectsList> createState() => AllProjectsListState();
}

class AllProjectsListState extends State<AllProjectsList> {
  late bool _expanded;
  final TextEditingController _q = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  VoidCallback? _unbindSearch;

  /// When false (default), stale copies of the same app — same bundle id
  /// or a `Foo`/`Foo 2` sibling-folder rename — are collapsed to just the
  /// most recently modified one. See `duplicate_project_groups.dart`.
  bool _showDuplicates = false;

  @override
  void initState() {
    super.initState();
    _expanded = widget.onBuildFlutterOverride != null;
    _unbindSearch = SharedSearchQuery.instance.bind(
      _q,
      onLocalChange: () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  void dispose() {
    _unbindSearch?.call();
    _q.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Count of stale duplicate copies collapsed out of the last [_filtered]
  /// call — surfaced in the header so "왜 개수가 줄었지" has an answer.
  int _lastHiddenDuplicateCount = 0;

  List<FlutterProject> _filtered(List<FlutterProject> sorted) {
    List<FlutterProject> base = sorted;
    if (!_showDuplicates) {
      final Set<String> staleRoots = <String>{
        for (final DuplicateProjectGroup g in groupDuplicateProjects(sorted))
          for (final FlutterProject d in g.duplicates) d.rootPath,
      };
      _lastHiddenDuplicateCount = staleRoots.length;
      base = sorted
          .where((FlutterProject p) => !staleRoots.contains(p.rootPath))
          .toList();
    } else {
      _lastHiddenDuplicateCount = 0;
    }

    final String needle = _q.text.trim().toLowerCase();
    if (needle.isEmpty) return base;
    return base.where((FlutterProject p) {
      return matchesProjectSearch(needle, <String>[
        p.productName,
        p.packageName,
        p.rootPath,
        p.folderName,
        p.kind.label,
        ...p.iosBundleIds,
        ...p.macosBundleIds,
      ]);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final sorted = <FlutterProject>[...widget.projects]
      ..sort(
        (FlutterProject a, FlutterProject b) =>
            a.rootPath.toLowerCase().compareTo(b.rootPath.toLowerCase()),
      );
    final List<FlutterProject> rows = _filtered(sorted);
    // Computed once per build (not per row) — see `NameCollisionGroup` doc
    // comment in duplicate_project_groups.dart for why this exists.
    final Map<String, NameCollisionGroup> collisionByRoot =
        <String, NameCollisionGroup>{
          for (final NameCollisionGroup g in groupNameCollisions(sorted))
            for (final FlutterProject m in g.members) m.rootPath: g,
        };
    final bool forceExpanded = widget.onBuildFlutterOverride != null;
    final bool expanded = forceExpanded || _expanded;
    return DeleteFixCollapsibleCard(
      expanded: expanded,
      onToggle: forceExpanded
          ? () {}
          : () => setState(() => _expanded = !_expanded),
      leading: Icon(
        Icons.folder_open_rounded,
        size: 18,
        color: Colors.amber.shade900,
      ),
      title: Text(
        forceExpanded
            ? '발견된 프로젝트 ${sorted.length}개'
            : expanded
            ? '발견된 프로젝트 ${sorted.length}개 (접기)'
            : '발견된 프로젝트 ${sorted.length}개 모두 보기',
        style: TextStyle(
          fontSize: 12,
          color: Colors.amber.shade900,
          fontWeight: FontWeight.w800,
        ),
      ),
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 0, 0, 6),
          child: TextField(
            controller: _q,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              isDense: true,
              hintText: '이름·경로·번들 ID·종류로 검색…',
              hintStyle: const TextStyle(fontSize: 12),
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 32,
                minHeight: 32,
              ),
              suffixIcon: _q.text.isEmpty
                  ? null
                  : IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      icon: const Icon(Icons.clear_rounded, size: 16),
                      onPressed: () {
                        _q.clear();
                        setState(() {});
                      },
                    ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 8,
              ),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.amber.shade200),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: Colors.amber.shade200),
              ),
            ),
          ),
        ),
        if (_lastHiddenDuplicateCount > 0 || _showDuplicates)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => setState(() => _showDuplicates = !_showDuplicates),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.filter_alt_rounded,
                    size: 13,
                    color: Colors.amber.shade900,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _showDuplicates
                        ? '중복(오래된 복사본) 포함해서 표시 중 · 숨기기'
                        : '같은 앱의 오래된 복사본 $_lastHiddenDuplicateCount개 숨김 · 모두 보기',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Colors.amber.shade900,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              '"${_q.text}" — 일치하는 프로젝트가 없어요.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
            ),
          )
        else
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: widget.onBuildFlutterOverride != null ? 600 : 320,
            ),
            child: Scrollbar(
              controller: _scrollController,
              child: ListView.separated(
                controller: _scrollController,
                shrinkWrap: true,
                physics: const ClampingScrollPhysics(),
                itemCount: rows.length,
                separatorBuilder: (_, _) => const SizedBox(height: 4),
                itemBuilder: (BuildContext _, int i) {
                  final FlutterProject p = rows[i];
                  return ProjectRow(
                    key: ValueKey<String>(p.rootPath),
                    project: p,
                    nameCollision: collisionByRoot[p.rootPath],
                    projectListMode: widget.projectListMode,
                    onBuildFlutterOverride: widget.onBuildFlutterOverride,
                    onTerminalBuildToPhone: widget.onTerminalBuildToPhone,
                    onWirelessDeployToPhone: widget.onWirelessDeployToPhone,
                    onCopyPhoneTerminalRecipe: widget.onCopyPhoneTerminalRecipe,
                    onCopySiblingPhoneTerminalRecipe:
                        widget.onCopySiblingPhoneTerminalRecipe,
                    onTerminalBuildMac: widget.onTerminalBuildMac,
                    onCopyMacTerminalRecipe: widget.onCopyMacTerminalRecipe,
                    buildOverrideIcon: widget.buildOverrideIcon,
                    buildOverrideTooltip: widget.buildOverrideTooltip,
                    buildOverrideEnabled: widget.buildOverrideEnabled,
                    busy: widget.busyRoots.contains(p.rootPath),
                    onRename: widget.onRename,
                    deviceName: widget.deviceName,
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

class ProjectRow extends StatefulWidget {
  const ProjectRow({
    super.key,
    required this.project,
    this.projectListMode = SourceRootsProjectListMode.macDeploy,
    this.onBuildFlutterOverride,
    this.onTerminalBuildToPhone,
    this.onWirelessDeployToPhone,
    this.onCopyPhoneTerminalRecipe,
    this.onCopySiblingPhoneTerminalRecipe,
    this.onTerminalBuildMac,
    this.onCopyMacTerminalRecipe,
    this.buildOverrideIcon,
    this.buildOverrideTooltip,
    this.buildOverrideEnabled = true,
    this.busy = false,
    this.onRename,
    this.deviceName,
    this.nameCollision,
  });
  final FlutterProject project;
  final SourceRootsProjectListMode projectListMode;
  final String? deviceName;

  /// Non-null when another scanned project shares this project's display
  /// name but lives at an unrelated path (see `duplicate_project_groups.dart`
  /// → `NameCollisionGroup`, added 2026-09-13 after the "사계기록" mix-up:
  /// an abandoned Xcode shell and the real Flutter app both showed the same
  /// name with nothing distinguishing them). Always rendered when set — no
  /// tap/toggle needed.
  final NameCollisionGroup? nameCollision;
  final Future<void> Function(
    BuildContext context,
    FlutterProject project, {
    bool nativeInstallAsSeparateApp,
    bool flutterInstallAsSeparateApp,
  })?
  onBuildFlutterOverride;
  final Future<void> Function(
    BuildContext context,
    FlutterProject project, {
    bool flutterInstallAsSeparateApp,
    bool nativeInstallAsSeparateApp,
  })?
  onTerminalBuildToPhone;
  final Future<void> Function(
    BuildContext context,
    FlutterProject project, {
    bool flutterInstallAsSeparateApp,
  })?
  onWirelessDeployToPhone;
  final Future<void> Function(BuildContext context, FlutterProject project)?
  onCopyPhoneTerminalRecipe;
  final Future<void> Function(BuildContext context, FlutterProject project)?
  onCopySiblingPhoneTerminalRecipe;
  final Future<void> Function(BuildContext context, FlutterProject project)?
  onTerminalBuildMac;
  final void Function(BuildContext context, FlutterProject project)?
  onCopyMacTerminalRecipe;
  final IconData? buildOverrideIcon;
  final String? buildOverrideTooltip;
  final bool buildOverrideEnabled;
  final bool busy;
  final Future<String?> Function(FlutterProject project, String newName)?
  onRename;

  @override
  State<ProjectRow> createState() => _ProjectRowState();
}

class _ProjectRowState extends State<ProjectRow> {
  bool _editing = false;
  bool _renaming = false;

  /// Native (Xcode) iPhone build: install with sibling bundle id when true.
  bool _nativeInstallSeparate = false;

  /// Flutter iPhone-tab build: sibling bundle (second app on device).
  bool _flutterInstallSeparate = false;
  late TextEditingController _ctrl;
  final FocusNode _focusNode = FocusNode();

  Future<void> _loadFlutterSeparateDefault() async {
    if (widget.onBuildFlutterOverride == null) return;
    if (widget.project.kind != ProjectKind.flutter) return;
    final bool v = await SiblingInstallPrefs.getFlutterPhoneSeparateDefault(
      projectRoot: widget.project.rootPath,
    );
    if (!mounted) return;
    setState(() => _flutterInstallSeparate = v);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadFlutterSeparateDefault());
    _ctrl = TextEditingController(text: widget.project.folderName);
    _focusNode.addListener(() {
      // Cancel edit if focus is lost without submitting.
      if (!_focusNode.hasFocus && _editing) {
        setState(() {
          _editing = false;
          _ctrl.text = widget.project.folderName;
        });
      }
    });
  }

  @override
  void didUpdateWidget(covariant ProjectRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_editing) {
      _ctrl.text = widget.project.folderName;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _startEdit() {
    if (widget.onRename == null) return;
    _ctrl.text = widget.project.folderName;
    _ctrl.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _ctrl.text.length,
    );
    setState(() => _editing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNode.requestFocus();
    });
  }

  Future<void> _commitEdit() async {
    if (!_editing || _renaming) return;
    final String newName = _ctrl.text.trim();
    if (newName == widget.project.folderName || newName.isEmpty) {
      setState(() => _editing = false);
      return;
    }
    setState(() => _renaming = true);
    final String? err = await widget.onRename!(widget.project, newName);
    if (!mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(err),
          backgroundColor: Colors.red.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
      _ctrl.text = widget.project.folderName;
    }
    setState(() {
      _editing = false;
      _renaming = false;
    });
  }

  /// Always-on warning row for name collisions — see [ProjectRow.nameCollision].
  /// Rendered unconditionally right under the project name whenever another
  /// scanned project shares it, so the user can't miss it by not clicking
  /// anything (this was the whole point: the old "숨김 · 모두 보기" dedup
  /// only handled path/bundle-id duplicates, not "same name, different
  /// project" collisions).
  Widget _nameCollisionBadge() {
    final NameCollisionGroup? nc = widget.nameCollision;
    if (nc == null) return const SizedBox.shrink();
    final bool isStale = nc.likelyStale.any(
      (FlutterProject m) => m.rootPath == widget.project.rootPath,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: isStale ? Colors.red.shade50 : Colors.orange.shade50,
          border: Border.all(
            color: isStale ? Colors.red.shade200 : Colors.orange.shade200,
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          isStale
              ? '⚠️ 같은 이름의 다른 프로젝트 있음 · 이 폴더가 구버전일 수 있음 — 경로로 구분하세요'
              : '⚠️ 같은 이름의 다른 프로젝트 ${nc.members.length - 1}개 더 있음 · 이 폴더가 최신',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: isStale ? Colors.red.shade900 : Colors.orange.shade900,
          ),
        ),
      ),
    );
  }

  Widget _nameWidget({required bool large}) {
    if (_editing) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Flexible(
            child: TextField(
              controller: _ctrl,
              focusNode: _focusNode,
              autofocus: true,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: large ? 14 : 12,
              ),
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 4,
                ),
                filled: true,
                fillColor: Colors.amber.shade50,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(6),
                  borderSide: BorderSide(color: Colors.amber.shade400),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(6),
                  borderSide: BorderSide(
                    color: Colors.amber.shade700,
                    width: 2,
                  ),
                ),
                suffixIcon: _renaming
                    ? Padding(
                        padding: const EdgeInsets.all(8),
                        child: SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.amber.shade700,
                          ),
                        ),
                      )
                    : null,
              ),
              onSubmitted: (_) => unawaited(_commitEdit()),
              onEditingComplete: () => unawaited(_commitEdit()),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: '취소',
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            onPressed: () => setState(() {
              _editing = false;
              _ctrl.text = widget.project.folderName;
            }),
            icon: const Icon(Icons.close_rounded, color: Colors.grey),
          ),
        ],
      );
    }

    return GestureDetector(
      onDoubleTap: _startEdit,
      child: Tooltip(
        message: widget.onRename != null ? '더블 클릭해서 폴더 이름 변경' : '',
        child: MouseRegion(
          cursor: widget.onRename != null
              ? SystemMouseCursors.text
              : MouseCursor.defer,
          child: Text(
            widget.project.folderName,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: large ? 14 : 12,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }

  bool get _iphoneMoreActionsEnabled =>
      widget.onWirelessDeployToPhone != null ||
      widget.onCopyPhoneTerminalRecipe != null ||
      widget.onCopySiblingPhoneTerminalRecipe != null;

  List<PopupMenuEntry<String>> _iphoneMoreMenuItems(BuildContext context) {
    final List<PopupMenuEntry<String>> items = <PopupMenuEntry<String>>[];
    if (widget.onWirelessDeployToPhone != null) {
      items.add(
        const PopupMenuItem<String>(
          value: 'wireless',
          child: ListTile(
            leading: Icon(Icons.wifi_rounded),
            title: Text('무선 배포 (Wi‑Fi)'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      );
    }
    if (widget.onCopySiblingPhoneTerminalRecipe != null) {
      items.add(
        const PopupMenuItem<String>(
          value: 'sibling_terminal',
          child: ListTile(
            leading: Icon(Icons.terminal_rounded),
            title: Text('별도 앱 · Terminal 빌드'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      );
    }
    if (widget.onCopyPhoneTerminalRecipe != null) {
      items.add(
        PopupMenuItem<String>(
          value: 'copy_recipe',
          child: ListTile(
            leading: const Icon(Icons.content_copy_rounded),
            title: Text(
              widget.onTerminalBuildToPhone == null
                  ? 'Terminal 명령 복사'
                  : '빌드 명령 복사',
            ),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      );
    }
    return items;
  }

  Future<void> _onIphoneMoreAction(BuildContext context, String value) async {
    switch (value) {
      case 'wireless':
        if (widget.onWirelessDeployToPhone == null) return;
        await widget.onWirelessDeployToPhone!(
          context,
          widget.project,
          flutterInstallAsSeparateApp: _flutterInstallSeparate,
        );
      case 'sibling_terminal':
        if (widget.onCopySiblingPhoneTerminalRecipe == null) return;
        await widget.onCopySiblingPhoneTerminalRecipe!(context, widget.project);
      case 'copy_recipe':
        if (widget.onCopyPhoneTerminalRecipe == null) return;
        await widget.onCopyPhoneTerminalRecipe!(context, widget.project);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool androidReferenceOnly =
        widget.projectListMode ==
        SourceRootsProjectListMode.androidReferenceOnly;
    final bool iphoneMode = widget.onBuildFlutterOverride != null;
    final bool isFlutter = widget.project.kind == ProjectKind.flutter;
    final bool canIphoneAuto =
        isFlutter || isNativeAppleBuildableKind(widget.project.kind);
    final bool isNativePhone =
        !isFlutter && isNativeAppleBuildableKind(widget.project.kind);

    // iPhone-tab mode: bigger card with a prominent labeled button.
    if (iphoneMode) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: canIphoneAuto ? Colors.teal.shade100 : Colors.amber.shade100,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                DeployBacklogProjectIcon(
                  projectRoot: widget.project.rootPath,
                  platform: DeployPlatform.iphone,
                  size: 28,
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: kindBgColor(widget.project.kind),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                      color: kindBorderColor(widget.project.kind),
                    ),
                  ),
                  child: Text(
                    widget.project.kind.label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: kindTextColor(widget.project.kind),
                    ),
                  ),
                ),
                if (widget.project.recentMacAppPath != null) ...<Widget>[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.green.shade50,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: Colors.green.shade200),
                    ),
                    child: Text(
                      'Mac 빌드 있음',
                      style: TextStyle(
                        fontSize: 10,
                        color: Colors.green.shade800,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                IconButton(
                  tooltip: '빌드 바로가기에 추가',
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  onPressed: () async {
                    final BuildShortcutPlatform platform =
                        widget.projectListMode ==
                            SourceRootsProjectListMode.macDeploy
                        ? BuildShortcutPlatform.mac
                        : BuildShortcutPlatform.iphone;
                    final BuildShortcut? added = await BuildShortcutsStore
                        .instance
                        .addProject(
                          project: widget.project,
                          platform: platform,
                        );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        behavior: SnackBarBehavior.floating,
                        content: Text(
                          added == null
                              ? '바로가기 추가 실패'
                              : '▌ 바로가기: ${added.label} → ${platform.label}',
                        ),
                      ),
                    );
                  },
                  icon: Icon(
                    Icons.bolt_rounded,
                    color: Colors.deepPurple.shade500,
                  ),
                ),
                IconButton(
                  tooltip: 'Finder에서 보기',
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  onPressed: () => Process.run('open', <String>[
                    '-R',
                    widget.project.rootPath,
                  ]),
                  icon: const Icon(Icons.folder_open_rounded),
                ),
                IconButton(
                  tooltip: '에디터에서 열기',
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  onPressed: () =>
                      openInPreferredEditor(widget.project.rootPath),
                  icon: const Icon(Icons.code_rounded, color: Colors.indigo),
                ),
              ],
            ),
            const SizedBox(height: 6),
            FutureBuilder<String>(
              future: ProjectDisplayName.resolveForProject(
                projectRoot: widget.project.rootPath,
                recentMacAppPath: widget.project.recentMacAppPath,
              ),
              builder: (BuildContext context, AsyncSnapshot<String> snap) {
                final String? real = snap.data;
                if (real == null ||
                    real.isEmpty ||
                    real == widget.project.folderName) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    real,
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 15,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              },
            ),
            _nameCollisionBadge(),
            _nameWidget(large: true),
            const SizedBox(height: 2),
            Text(
              widget.project.rootPath,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Menlo',
                fontSize: 10,
                color: Colors.grey.shade600,
              ),
            ),
            const SizedBox(height: 10),
            if (canIphoneAuto)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: widget.busy
                                ? Colors.grey.shade200
                                : (widget.buildOverrideEnabled
                                      ? Colors.teal.shade700
                                      : Colors.grey.shade300),
                            foregroundColor: widget.busy
                                ? Colors.grey.shade500
                                : Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: widget.busy || !widget.buildOverrideEnabled
                              ? null
                              : () {
                                  final Future<void> Function(
                                    BuildContext,
                                    FlutterProject, {
                                    bool nativeInstallAsSeparateApp,
                                    bool flutterInstallAsSeparateApp,
                                  })?
                                  action =
                                      widget.onTerminalBuildToPhone ??
                                      widget.onBuildFlutterOverride;
                                  if (action == null) return;
                                  unawaited(
                                    action(
                                      context,
                                      widget.project,
                                      nativeInstallAsSeparateApp:
                                          isNativePhone &&
                                          _nativeInstallSeparate,
                                      flutterInstallAsSeparateApp:
                                          isFlutter && _flutterInstallSeparate,
                                    ),
                                  );
                                },
                          icon: widget.busy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  widget.buildOverrideEnabled
                                      ? Icons.terminal_rounded
                                      : Icons.phone_disabled_rounded,
                                  size: 18,
                                ),
                          label: Text(
                            widget.busy
                                ? '빌드 중…'
                                : (widget.buildOverrideEnabled
                                      ? 'Terminal 빌드·설치'
                                      : '폰 연결 필요'),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                      if (_iphoneMoreActionsEnabled) ...<Widget>[
                        const SizedBox(width: 4),
                        PopupMenuButton<String>(
                          tooltip: '더 많은 빌드 옵션',
                          enabled: !widget.busy && widget.buildOverrideEnabled,
                          itemBuilder: (BuildContext context) =>
                              _iphoneMoreMenuItems(context),
                          onSelected: (String value) =>
                              unawaited(_onIphoneMoreAction(context, value)),
                          icon: Icon(
                            Icons.more_vert_rounded,
                            color: Colors.grey.shade700,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (isNativePhone)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _nativeInstallSeparate,
                      onChanged: widget.busy || !widget.buildOverrideEnabled
                          ? null
                          : (bool? v) => setState(
                              () => _nativeInstallSeparate = v ?? false,
                            ),
                      title: Text(
                        '별도 앱으로 설치',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.indigo.shade900,
                        ),
                      ),
                    ),
                  if (iphoneMode && isFlutter)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _flutterInstallSeparate,
                      onChanged: widget.busy || !widget.buildOverrideEnabled
                          ? null
                          : (bool? v) {
                              final bool next = v ?? false;
                              setState(() => _flutterInstallSeparate = next);
                              unawaited(
                                SiblingInstallPrefs.setFlutterPhoneSeparateDefault(
                                  next,
                                  projectRoot: widget.project.rootPath,
                                ),
                              );
                            },
                      title: Text(
                        '별도 앱으로 설치',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.teal.shade900,
                        ),
                      ),
                    ),
                ],
              )
            else
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.info_outline_rounded,
                      size: 14,
                      color: Colors.grey.shade500,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '이 프로젝트 종류는 폰 자동 빌드를 아직 지원하지 않아요.\n'
                        'Mac에서 빌드한 .ipa/.app 을 드롭해 설치할 수 있어요.',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade600,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    }

    // Mac-tab mode: compact row (unchanged layout).
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.amber.shade100),
      ),
      child: Row(
        children: <Widget>[
          DeployBacklogProjectIcon(
            projectRoot: widget.project.rootPath,
            platform: DeployPlatform.mac,
            macBuiltAppPath: widget.project.recentMacAppPath,
            size: 24,
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: kindBgColor(widget.project.kind),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: kindBorderColor(widget.project.kind)),
            ),
            child: Text(
              widget.project.kind.label,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: kindTextColor(widget.project.kind),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                FutureBuilder<String>(
                  future: ProjectDisplayName.resolveForProject(
                    projectRoot: widget.project.rootPath,
                    recentMacAppPath: widget.project.recentMacAppPath,
                  ),
                  builder: (BuildContext context, AsyncSnapshot<String> snap) {
                    final String? real = snap.data;
                    if (real == null ||
                        real.isEmpty ||
                        real == widget.project.folderName) {
                      return const SizedBox.shrink();
                    }
                    return Text(
                      real,
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 13,
                      ),
                      overflow: TextOverflow.ellipsis,
                    );
                  },
                ),
                _nameCollisionBadge(),
                _nameWidget(large: false),
                SelectableText(
                  widget.project.rootPath,
                  style: TextStyle(
                    fontFamily: 'Menlo',
                    fontSize: 10,
                    color: Colors.grey.shade700,
                  ),
                ),
              ],
            ),
          ),
          if (androidReferenceOnly)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Tooltip(
                message: '아래 APK 카드에서 USB 폰 설치·카톡용 APK',
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.arrow_downward_rounded,
                      size: 14,
                      color: Colors.green.shade800,
                    ),
                    const SizedBox(width: 2),
                    Text(
                      'APK 카드',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: Colors.green.shade900,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (isFlutter || isNativeAppleBuildableKind(widget.project.kind))
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  foregroundColor: isFlutter
                      ? Colors.teal.shade900
                      : Colors.indigo.shade900,
                  side: BorderSide(
                    color: isFlutter
                        ? Colors.teal.shade300
                        : Colors.indigo.shade300,
                  ),
                ),
                onPressed: widget.busy
                    ? null
                    : () => _showMacProjectDeploySheet(context, widget.project),
                icon: Icon(
                  Icons.rocket_launch_outlined,
                  size: 16,
                  color: isFlutter
                      ? Colors.teal.shade800
                      : Colors.indigo.shade800,
                ),
                label: Text(
                  '맥 배포',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: isFlutter
                        ? Colors.teal.shade900
                        : Colors.indigo.shade900,
                  ),
                ),
              ),
            ),
          if (!androidReferenceOnly &&
              (isFlutter || isNativeAppleBuildableKind(widget.project.kind)) &&
              widget.onTerminalBuildMac != null)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  foregroundColor: Colors.blueGrey.shade900,
                  side: BorderSide(color: Colors.blueGrey.shade300),
                ),
                onPressed: widget.busy
                    ? null
                    : () => unawaited(
                        widget.onTerminalBuildMac!(context, widget.project),
                      ),
                icon: Icon(
                  Icons.terminal_rounded,
                  size: 14,
                  color: Colors.blueGrey.shade800,
                ),
                label: Text(
                  'Terminal',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Colors.blueGrey.shade900,
                  ),
                ),
              ),
            ),
          if (!androidReferenceOnly &&
              (isFlutter || isNativeAppleBuildableKind(widget.project.kind)) &&
              widget.onCopyMacTerminalRecipe != null)
            Padding(
              padding: const EdgeInsets.only(right: 2),
              child: IconButton(
                tooltip: '터미널용 Mac 빌드 명령 복사',
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                onPressed: widget.busy
                    ? null
                    : () => widget.onCopyMacTerminalRecipe!(
                        context,
                        widget.project,
                      ),
                icon: Icon(
                  Icons.content_copy_rounded,
                  color: Colors.blueGrey.shade700,
                ),
              ),
            ),
          if (!androidReferenceOnly && widget.project.recentMacAppPath != null)
            Container(
              margin: const EdgeInsets.only(right: 4),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.green.shade200),
              ),
              child: Text(
                '빌드 있음',
                style: TextStyle(
                  fontSize: 10,
                  color: Colors.green.shade800,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          IconButton(
            tooltip: 'Finder에서 보기',
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            onPressed: () =>
                Process.run('open', <String>['-R', widget.project.rootPath]),
            icon: const Icon(Icons.folder_open_rounded),
          ),
          IconButton(
            tooltip: '에디터에서 열기',
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            onPressed: () => openInPreferredEditor(widget.project.rootPath),
            icon: const Icon(Icons.code_rounded, color: Colors.indigo),
          ),
        ],
      ),
    );
  }
}

Color kindBgColor(ProjectKind k) {
  switch (k) {
    case ProjectKind.flutter:
      return Colors.teal.shade50;
    case ProjectKind.swiftPm:
      return Colors.orange.shade50;
    case ProjectKind.xcode:
      return Colors.lightBlue.shade50;
    case ProjectKind.xcworkspace:
      return Colors.indigo.shade50;
    case ProjectKind.unknown:
      return Colors.grey.shade100;
  }
}

Color kindBorderColor(ProjectKind k) {
  switch (k) {
    case ProjectKind.flutter:
      return Colors.teal.shade200;
    case ProjectKind.swiftPm:
      return Colors.orange.shade200;
    case ProjectKind.xcode:
      return Colors.lightBlue.shade200;
    case ProjectKind.xcworkspace:
      return Colors.indigo.shade200;
    case ProjectKind.unknown:
      return Colors.grey.shade300;
  }
}

Color kindTextColor(ProjectKind k) {
  switch (k) {
    case ProjectKind.flutter:
      return Colors.teal.shade800;
    case ProjectKind.swiftPm:
      return Colors.orange.shade800;
    case ProjectKind.xcode:
      return Colors.lightBlue.shade800;
    case ProjectKind.xcworkspace:
      return Colors.indigo.shade800;
    case ProjectKind.unknown:
      return Colors.grey.shade700;
  }
}

/// Live panel listing every Mac app currently running, with a hint about
/// which of the user's source projects produced it. This is what answers the
/// question: "There's an app called `focusgate_flutter` running — where did
/// it come from?"
class _RunningNowPanel extends StatelessWidget {
  const _RunningNowPanel({
    required this.running,
    required this.busy,
    required this.lastAt,
    required this.projects,
    required this.onRefresh,
    required this.onAdoptIntoScan,
    required this.onlyMineActive,
  });
  final List<RunningMacApp> running;
  final bool busy;
  final DateTime? lastAt;
  final List<FlutterProject> projects;
  final VoidCallback onRefresh;
  final VoidCallback onAdoptIntoScan;
  final bool onlyMineActive;

  @override
  Widget build(BuildContext context) {
    // For each running app try to find a matching project. We fake a tiny
    // MacApp wrapper so we can reuse the matchMacAppToProjects logic, since
    // the only fields it cares about are bundleId / name / bundlePath.
    final List<_RunningRow> rows = running.map((RunningMacApp r) {
      final MacApp shim = MacApp(
        name: r.displayName,
        bundlePath: r.bundlePath,
        bundleId: null,
        version: null,
        shortVersion: null,
        executableName: r.executableName,
        executablePath: '${r.bundlePath}/Contents/MacOS/${r.executableName}',
        platform: MacAppPlatform.unknown,
        source: MacAppSource.unknown,
        minimumOS: null,
        signingTeam: null,
        signingId: null,
        downloadUrl: null,
        installedAt: null,
        lastModifiedAt: null,
        sizeBytes: null,
        isFlutter: false,
        isElectron: false,
        frameworks: const <String>[],
        rawInfoPlist: const <String, dynamic>{},
      );
      final List<MacAppSourceMatch> matches = matchMacAppToProjects(
        shim,
        projects,
      );
      return _RunningRow(
        running: r,
        match: matches.isEmpty ? null : matches.first,
      );
    }).toList();

    final int matchedCount = rows
        .where((_RunningRow r) => r.match != null)
        .length;
    final List<_RunningRow> visibleRows = onlyMineActive
        ? rows.where((_RunningRow r) => r.match != null).toList()
        : rows;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.green.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: Colors.green.shade500,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '지금 Mac에서 실행 중 (${visibleRows.length}'
                  '${onlyMineActive ? ' / 전체 ${rows.length}' : ''})',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: Colors.green.shade900,
                  ),
                ),
              ),
              if (lastAt != null)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(
                    '${_fmtTime(lastAt!)} 확인',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.green.shade900,
                    ),
                  ),
                ),
              IconButton(
                tooltip: '실행 중 앱 다시 읽기',
                visualDensity: VisualDensity.compact,
                onPressed: busy ? null : onRefresh,
                icon: busy
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 18),
              ),
            ],
          ),
          if (rows.isNotEmpty && matchedCount < rows.length)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '내 프로젝트와 매칭된 실행 앱: $matchedCount / ${rows.length}',
                style: TextStyle(fontSize: 11, color: Colors.green.shade900),
              ),
            ),
          if (visibleRows.isEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              onlyMineActive && matchedCount == 0
                  ? '내 프로젝트로 만든 앱은 지금 실행되고 있지 않아요.'
                  : '실행 중인 .app 프로세스가 없어요.',
              style: TextStyle(fontSize: 12, color: Colors.green.shade900),
            ),
          ] else
            for (final _RunningRow row in visibleRows)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _RunningAppCard(
                  row: row,
                  onAdoptIntoScan: onAdoptIntoScan,
                ),
              ),
        ],
      ),
    );
  }
}

class _RunningRow {
  const _RunningRow({required this.running, required this.match});
  final RunningMacApp running;
  final MacAppSourceMatch? match;
}

class _RunningAppIcon extends StatefulWidget {
  const _RunningAppIcon({required this.app});

  final RunningMacApp app;

  @override
  State<_RunningAppIcon> createState() => _RunningAppIconState();
}

class _RunningAppIconState extends State<_RunningAppIcon> {
  late Future<ImageProvider?> _icon;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _RunningAppIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app.bundlePath != widget.app.bundlePath) _load();
  }

  void _load() {
    _icon = AppIconResolver.launcherImageForMacApp(
      bundlePath: widget.app.bundlePath,
      cacheKey: 'running_${widget.app.bundlePath}',
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ImageProvider?>(
    future: _icon,
    builder: (BuildContext context, AsyncSnapshot<ImageProvider?> snap) {
      final ImageProvider? image = snap.data;
      return ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: image == null
            ? Container(
                width: 40,
                height: 40,
                color: Colors.green.shade50,
                child: Icon(
                  Icons.play_circle_fill_rounded,
                  color: Colors.green.shade600,
                  size: 24,
                ),
              )
            : Image(
                image: image,
                width: 40,
                height: 40,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Icon(
                  Icons.play_circle_fill_rounded,
                  color: Colors.green.shade600,
                  size: 24,
                ),
              ),
      );
    },
  );
}

class _RunningAppCard extends StatelessWidget {
  const _RunningAppCard({required this.row, required this.onAdoptIntoScan});
  final _RunningRow row;
  final VoidCallback onAdoptIntoScan;

  @override
  Widget build(BuildContext context) {
    final RunningMacApp r = row.running;
    final MacAppSourceMatch? m = row.match;
    final bool inOddPlace =
        !r.bundlePath.startsWith('/Applications/') &&
        !r.bundlePath.startsWith('/System/');
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: m != null ? Colors.green.shade300 : Colors.grey.shade300,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              _RunningAppIcon(app: r),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      r.displayName,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      'pid ${r.pid} · 실행파일 ${r.executableName}',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ],
                ),
              ),
              if (m != null)
                IconButton(
                  tooltip: 'Cursor에서 원본 프로젝트 열기',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => openInPreferredEditor(m.project.rootPath),
                  icon: const Icon(
                    Icons.code_rounded,
                    color: Colors.indigo,
                    size: 20,
                  ),
                ),
              IconButton(
                tooltip: '이 앱의 최근 에러 로그 (10분)',
                visualDensity: VisualDensity.compact,
                onPressed: () => showMacProcessErrorLogSheet(
                  context,
                  processName: r.executableName,
                  displayName: r.displayName,
                  bundlePath: r.bundlePath,
                ),
                icon: const Icon(
                  Icons.bug_report_outlined,
                  color: Colors.red,
                  size: 18,
                ),
              ),
              IconButton(
                tooltip: '에러/Fault 실시간 보기',
                visualDensity: VisualDensity.compact,
                onPressed: () => streamMacProcessErrors(
                  processName: r.executableName,
                  bundlePath: r.bundlePath,
                ),
                icon: const Icon(
                  Icons.flash_on_rounded,
                  color: Colors.deepOrange,
                  size: 18,
                ),
              ),
              IconButton(
                tooltip: 'Finder에서 .app 보기',
                visualDensity: VisualDensity.compact,
                onPressed: () =>
                    Process.run('open', <String>['-R', r.bundlePath]),
                icon: const Icon(Icons.folder_open_rounded, size: 18),
              ),
              IconButton(
                tooltip: '앱 종료 (osascript quit)',
                visualDensity: VisualDensity.compact,
                onPressed: () => RunningAppsService.instance.quit(r),
                icon: const Icon(
                  Icons.stop_circle_outlined,
                  color: Colors.red,
                  size: 18,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SelectableText(
            r.bundlePath,
            style: const TextStyle(fontSize: 11, fontFamily: 'Menlo'),
          ),
          if (m != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              '원본 프로젝트: ${m.project.folderName}'
              ' · ${m.reason} (신뢰도 ${m.confidence})',
              style: TextStyle(
                fontSize: 11,
                color: Colors.green.shade900,
                fontWeight: FontWeight.w600,
              ),
            ),
            SelectableText(
              m.project.rootPath,
              style: const TextStyle(fontSize: 11, fontFamily: 'Menlo'),
            ),
          ] else
            Text(
              '원본 프로젝트는 아직 못 찾았어요. 위쪽 노란 영역에 그 프로젝트의 부모 폴더를 끌어다 놓아보세요.',
              style: TextStyle(
                fontSize: 11,
                color: Colors.grey.shade700,
                fontStyle: FontStyle.italic,
              ),
            ),
          if (inOddPlace) ...<Widget>[
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Tip: 이 앱은 /Applications 가 아니라 ${_topDir(r.bundlePath)} 안에 있어요.',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.amber.shade900,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: onAdoptIntoScan,
                  icon: const Icon(Icons.add_to_queue_rounded, size: 14),
                  label: const Text('Mac 앱 목록에 등록'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _topDir(String path) {
    final parts = path.split('/');
    if (parts.length < 4) return path;
    return '/${parts[1]}/${parts[2]}/${parts[3]}';
  }
}

String _fmtTime(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

/// Big, obvious toggle that scopes the entire app list to "내가 만든 앱만".
class _OnlyMineToggle extends StatelessWidget {
  const _OnlyMineToggle({
    required this.onlyMine,
    required this.matched,
    required this.total,
    required this.hasRoots,
    required this.onChanged,
  });
  final bool onlyMine;
  final int matched;
  final int total;
  final bool hasRoots;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: onlyMine
            ? scheme.primaryContainer.withValues(alpha: 0.55)
            : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: onlyMine ? scheme.primary : Colors.grey.shade300,
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            onlyMine ? Icons.filter_alt_rounded : Icons.filter_alt_off_rounded,
            color: onlyMine ? scheme.primary : Colors.grey.shade600,
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '내가 만든 앱만 보기',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: onlyMine
                        ? scheme.onPrimaryContainer
                        : Colors.grey.shade800,
                  ),
                ),
                Text(
                  hasRoots
                      ? '내 프로젝트 폴더와 짝지어진 앱: $matched / 전체 $total'
                      : '먼저 위쪽 노란 영역에 프로젝트 폴더를 끌어다 놓으세요.',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                ),
              ],
            ),
          ),
          Switch(value: onlyMine, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _MacCommandCenter extends StatelessWidget {
  const _MacCommandCenter({
    required this.projects,
    required this.appCount,
    required this.matchedCount,
    required this.scannedAt,
    required this.scanning,
    required this.done,
    required this.total,
    required this.onlyMineActive,
    required this.onRescanApps,
    required this.runningPanel,
    required this.sourcePanel,
  });

  final List<FlutterProject> projects;
  final int appCount;
  final int matchedCount;
  final DateTime? scannedAt;
  final bool scanning;
  final int done;
  final int total;
  final bool onlyMineActive;
  final Future<void> Function() onRescanApps;
  final Widget runningPanel;
  final Widget sourcePanel;

  @override
  Widget build(BuildContext context) {
    final Widget activity = _MacActivityPanel(
      projects: projects,
      appCount: appCount,
      matchedCount: matchedCount,
      scannedAt: scannedAt,
      scanning: scanning,
      done: done,
      total: total,
      onlyMineActive: onlyMineActive,
      onRescanApps: onRescanApps,
      runningPanel: runningPanel,
    );
    final Widget picker = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _MacActionHeader(
          appCount: appCount,
          scanning: scanning,
          onRescan: onRescanApps,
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

class _MacActionHeader extends StatelessWidget {
  const _MacActionHeader({
    required this.appCount,
    required this.scanning,
    required this.onRescan,
  });

  final int appCount;
  final bool scanning;
  final Future<void> Function() onRescan;

  @override
  Widget build(BuildContext context) {
    final bool targetReady = appCount > 0;
    final Color accent = targetReady
        ? Colors.indigo.shade700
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
            child: Icon(Icons.desktop_mac_rounded, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  targetReady ? 'Mac 앱 스캔됨' : 'Mac 앱 스캔 필요',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    color: Colors.grey.shade900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  targetReady
                      ? '$appCount개 앱 · 프로젝트와 자동 짝지음'
                      : 'Applications와 내 프로젝트 폴더를 새로고침',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Mac 앱·프로젝트 새로고침',
            onPressed: scanning ? null : () => unawaited(onRescan()),
            icon: scanning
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

class _MacActivityPanel extends StatelessWidget {
  const _MacActivityPanel({
    required this.projects,
    required this.appCount,
    required this.matchedCount,
    required this.scannedAt,
    required this.scanning,
    required this.done,
    required this.total,
    required this.onlyMineActive,
    required this.onRescanApps,
    required this.runningPanel,
  });

  final List<FlutterProject> projects;
  final int appCount;
  final int matchedCount;
  final DateTime? scannedAt;
  final bool scanning;
  final int done;
  final int total;
  final bool onlyMineActive;
  final Future<void> Function() onRescanApps;
  final Widget runningPanel;

  @override
  Widget build(BuildContext context) {
    final int projectsWithBuilds = projects
        .where((FlutterProject p) => p.recentMacAppPath != null)
        .length;
    final Color accent = scanning
        ? Colors.indigo.shade700
        : onlyMineActive
        ? Colors.green.shade700
        : Colors.grey.shade700;
    final String statusLabel = scanning
        ? '스캔 중'
        : onlyMineActive
        ? '내 앱만'
        : '전체 보기';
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
              Icon(Icons.desktop_mac_rounded, color: Colors.indigo.shade700),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '지금 Mac에서 보이는 것',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: Colors.grey.shade900,
                  ),
                ),
              ),
              _MacStatusPill(label: statusLabel, color: accent),
            ],
          ),
          const SizedBox(height: 12),
          _MacBanner(
            scannedAt: scannedAt,
            scanning: scanning,
            done: done,
            total: total,
            onRescan: onRescanApps,
            countTotal: appCount,
          ),
          const SizedBox(height: 12),
          _MacStatsStrip(
            projects: projects.length,
            apps: appCount,
            matched: matchedCount,
            builds: projectsWithBuilds,
          ),
          const SizedBox(height: 12),
          runningPanel,
        ],
      ),
    );
  }
}

class _MacStatsStrip extends StatelessWidget {
  const _MacStatsStrip({
    required this.projects,
    required this.apps,
    required this.matched,
    required this.builds,
  });

  final int projects;
  final int apps;
  final int matched;
  final int builds;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: _MacStatTile(
            label: '프로젝트',
            value: '$projects',
            color: Colors.grey.shade700,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _MacStatTile(
            label: 'Mac 앱',
            value: '$apps',
            color: Colors.indigo.shade700,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _MacStatTile(
            label: '짝지음',
            value: '$matched',
            color: Colors.green.shade700,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _MacStatTile(
            label: '빌드 있음',
            value: '$builds',
            color: Colors.orange.shade800,
          ),
        ),
      ],
    );
  }
}

class _MacStatTile extends StatelessWidget {
  const _MacStatTile({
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

class _MacStatusPill extends StatelessWidget {
  const _MacStatusPill({required this.label, required this.color});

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

class _MacBanner extends StatelessWidget {
  const _MacBanner({
    required this.scannedAt,
    required this.scanning,
    required this.done,
    required this.total,
    required this.onRescan,
    required this.countTotal,
  });
  final DateTime? scannedAt;
  final bool scanning;
  final int done;
  final int total;
  final Future<void> Function() onRescan;
  final int countTotal;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final String stamp = scannedAt == null
        ? '아직 스캔 안 함 — 우측 새로고침을 눌러주세요'
        : '마지막 스캔: ${_fmt(scannedAt!)} · $countTotal개 앱';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.desktop_mac_rounded, size: 30, color: scheme.primary),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '이 Mac에 깔린 앱',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  scanning && total > 0 ? '스캔 중… ($done / $total)' : stamp,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onPrimaryContainer.withValues(alpha: 0.85),
                  ),
                ),
                if (scanning && total > 0) ...<Widget>[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: total == 0 ? null : done / total,
                      minHeight: 4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: '다시 스캔 (Mac /Applications)',
            onPressed: scanning ? null : () => onRescan(),
            icon: scanning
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

  String _fmt(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.controller,
    required this.selected,
    required this.onToggle,
  });
  final TextEditingController controller;
  final Set<MacAppPlatform> selected;
  final ValueChanged<MacAppPlatform> onToggle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          controller: controller,
          decoration: InputDecoration(
            isDense: true,
            hintText: '이름, 앱 ID, 경로로 검색',
            prefixIcon: const Icon(Icons.search_rounded, size: 18),
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final MacAppPlatform p in MacAppPlatform.values)
              FilterChip(
                label: Text(p.label),
                selected: selected.contains(p),
                onSelected: (_) => onToggle(p),
              ),
          ],
        ),
      ],
    );
  }
}

class _MacAppCard extends StatelessWidget {
  const _MacAppCard({required this.app, required this.matches});
  final MacApp app;
  final List<MacAppSourceMatch> matches;

  @override
  Widget build(BuildContext context) {
    final MacAppSourceMatch? best = matches.isEmpty ? null : matches.first;
    final bool sourceUnknown = best == null;
    final bool bundleMissing = !Directory(app.bundlePath).existsSync();
    final String? recoverableProjectRoot = bundleMissing
        ? (best?.project.rootPath ??
              inferFlutterProjectRootFromBundle(app.bundlePath))
        : null;
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: bundleMissing
              ? Colors.orange.shade400
              : (best != null ? Colors.green.shade300 : Colors.grey.shade300),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                _PlatformIcon(platform: app.platform),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        app.name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${app.shortVersion ?? app.version ?? '버전 모름'}'
                        '${app.bundleId != null ? ' · ${app.bundleId}' : ''}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade700,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                _CardActions(
                  app: app,
                  match: best,
                  bundleMissing: bundleMissing,
                  recoverableProjectRoot: recoverableProjectRoot,
                ),
              ],
            ),
            if (bundleMissing) ...<Widget>[
              const SizedBox(height: 10),
              _StaleBundleRibbon(
                bundlePath: app.bundlePath,
                projectRoot: recoverableProjectRoot,
                onRebuild: recoverableProjectRoot == null
                    ? null
                    : () => _smartLaunchMacApp(
                        context,
                        app: app,
                        projectRoot: recoverableProjectRoot,
                      ),
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                _Chip(
                  label: app.platform.label,
                  tooltip: app.platform.hint,
                  color: _colorFor(app.platform),
                ),
                _Chip(
                  label: app.source.label,
                  tooltip: app.source.hint,
                  color: Colors.grey.shade100,
                ),
                if (app.minimumOS != null)
                  _Chip(
                    label: '최소 OS ${app.minimumOS}',
                    color: Colors.grey.shade100,
                  ),
                if (app.signingTeam != null)
                  _Chip(
                    label: 'Team ${app.signingTeam}',
                    tooltip: '서명한 개발자 팀 ID. 자기 자신이 서명한 앱이면 본인 팀 ID가 보입니다.',
                    color: Colors.grey.shade100,
                  ),
                if (app.sizeBytes != null && app.sizeBytes! > 0)
                  _Chip(
                    label: _bytes(app.sizeBytes!),
                    color: Colors.grey.shade100,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            _SourceMatchRow(app: app, matches: matches),
            if (best != null &&
                best.project.kind == ProjectKind.flutter) ...<Widget>[
              const SizedBox(height: 8),
              _FlutterMacRebuildActions(
                app: app,
                projectRoot: best.project.rootPath,
              ),
            ],
            const SizedBox(height: 8),
            _PathRow(label: '원본 파일', path: app.bundlePath),
            if (app.executablePath != null)
              _PathRow(label: '실행 파일', path: app.executablePath!),
            if (app.downloadUrl != null)
              _PathRow(label: '받은 곳', path: app.downloadUrl!, isUrl: true),
            if (sourceUnknown && app.source == MacAppSource.developerBuilt)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '원본 프로젝트를 못 찾았어요. 위쪽 노란 영역에 그 프로젝트가 들어있는 폴더를 끌어다 놓아보세요.',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey.shade700,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Color _colorFor(MacAppPlatform p) {
    switch (p) {
      case MacAppPlatform.macNative:
        return Colors.lightBlue.shade50;
      case MacAppPlatform.macCatalyst:
        return Colors.purple.shade50;
      case MacAppPlatform.iosOnMac:
        return Colors.amber.shade50;
      case MacAppPlatform.flutterMac:
        return Colors.teal.shade50;
      case MacAppPlatform.electron:
        return Colors.deepOrange.shade50;
      case MacAppPlatform.java:
        return Colors.brown.shade50;
      case MacAppPlatform.unknown:
        return Colors.grey.shade100;
    }
  }
}

class _CardActions extends StatelessWidget {
  const _CardActions({
    required this.app,
    required this.match,
    required this.bundleMissing,
    required this.recoverableProjectRoot,
  });
  final MacApp app;
  final MacAppSourceMatch? match;

  /// True when the cached `.app` bundle no longer exists on disk — typically
  /// because the user ran `flutter clean` or rebuilt and wiped
  /// `build/macos/Build/Products/Release/`.
  final bool bundleMissing;

  /// Project root we can rebuild from when [bundleMissing] is true. Falls
  /// back to inference from the bundle path when no source match exists.
  final String? recoverableProjectRoot;

  @override
  Widget build(BuildContext context) {
    final bool canRebuild = recoverableProjectRoot != null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (match != null)
          IconButton(
            tooltip: 'Cursor에서 원본 프로젝트 열기\n(${match!.project.rootPath})',
            onPressed: () => openInPreferredEditor(match!.project.rootPath),
            icon: const Icon(Icons.code_rounded, color: Colors.indigo),
          ),
        IconButton(
          tooltip: bundleMissing
              ? (canRebuild
                    ? '빌드 파일이 사라졌어요. 다시 빌드해서 실행할까요?'
                    : '빌드 파일이 사라졌어요. 원본 프로젝트를 못 찾아서 자동 재빌드는 못해요.')
              : '실행 (앱 종료까지 로그 잡아두기)',
          onPressed: bundleMissing && !canRebuild
              ? null
              : () => _smartLaunchMacApp(
                  context,
                  app: app,
                  projectRoot: recoverableProjectRoot,
                ),
          icon: Icon(
            bundleMissing
                ? Icons.build_circle_rounded
                : Icons.play_arrow_rounded,
            color: bundleMissing
                ? (canRebuild ? Colors.orange.shade700 : Colors.grey)
                : Colors.green,
          ),
        ),
        IconButton(
          tooltip: '이 앱의 최근 에러 로그 (10분)',
          onPressed: app.executableName == null
              ? null
              : () => showMacProcessErrorLogSheet(
                  context,
                  processName: app.executableName!,
                  displayName: app.name,
                  bundlePath: app.bundlePath,
                ),
          icon: const Icon(Icons.bug_report_outlined, color: Colors.red),
        ),
        IconButton(
          tooltip: '에러/Fault 실시간 보기',
          onPressed: app.executableName == null
              ? null
              : () => streamMacProcessErrors(
                  processName: app.executableName!,
                  bundlePath: app.bundlePath,
                ),
          icon: const Icon(Icons.flash_on_rounded, color: Colors.deepOrange),
        ),
        IconButton(
          tooltip: 'Mac 콘솔 로그 전체 스트림',
          onPressed: app.executableName == null
              ? null
              : () => streamMacProcessLog(
                  processName: app.executableName!,
                  bundlePath: app.bundlePath,
                ),
          icon: const Icon(Icons.terminal_rounded, color: Colors.deepPurple),
        ),
        IconButton(
          tooltip: 'Finder에서 보기 (앱)',
          onPressed: () => Process.run('open', <String>['-R', app.bundlePath]),
          icon: const Icon(Icons.folder_open_rounded),
        ),
        IconButton(
          tooltip: '정보 자세히 / 휴지통',
          onPressed: () => _openDetails(context, app, match: match),
          icon: const Icon(Icons.more_horiz_rounded),
        ),
      ],
    );
  }
}

/// When we know the Flutter project, offer an explicit **rebuild** path so
/// the user does not have to guess whether the card still points at an old
/// `build/macos/.../Release/*.app`.
class _FlutterMacRebuildActions extends StatelessWidget {
  const _FlutterMacRebuildActions({
    required this.app,
    required this.projectRoot,
  });
  final MacApp app;
  final String projectRoot;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.teal.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.teal.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                Icons.refresh_rounded,
                size: 16,
                color: Colors.teal.shade800,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '최신 빌드가 맞는지 확신이 없을 때: '
                  '`flutter build macos --release` 를 여기서 돌릴 수 있어요.',
                  style: TextStyle(fontSize: 12, color: Colors.teal.shade900),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              OutlinedButton.icon(
                icon: const Icon(Icons.build_rounded, size: 18),
                label: const Text('최신 .app만 빌드'),
                onPressed: () => unawaited(
                  _runMacFlutterRebuildReleaseOnly(
                    context,
                    app: app,
                    projectRoot: projectRoot,
                  ),
                ),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
                label: const Text('재빌드 후 실행'),
                onPressed: () => _queueMacFlutterRebuildAndLaunch(
                  context,
                  app: app,
                  projectRoot: projectRoot,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Green strip on each card when we know which project produced this app, or
/// a gray "원본 프로젝트 모름" row otherwise.
class _SourceMatchRow extends StatelessWidget {
  const _SourceMatchRow({required this.app, required this.matches});
  final MacApp app;
  final List<MacAppSourceMatch> matches;

  @override
  Widget build(BuildContext context) {
    if (matches.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.grey.shade100,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.grey.shade300),
        ),
        child: Row(
          children: <Widget>[
            Icon(Icons.help_outline, size: 16, color: Colors.grey.shade600),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '원본 프로젝트 모름 — 프로젝트 폴더를 위쪽에 끌어 놓으면 자동으로 짝지어줍니다.',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
              ),
            ),
          ],
        ),
      );
    }
    final MacAppSourceMatch best = matches.first;
    final List<MacAppSourceMatch> extras = matches.skip(1).toList();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.green.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.check_circle, size: 16, color: Colors.green.shade700),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '원본 프로젝트: ${best.project.folderName}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Colors.green.shade900,
                      ),
                    ),
                    Text(
                      '${best.reason} · package: ${best.project.packageName}',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.green.shade900,
                      ),
                    ),
                    SelectableText(
                      best.project.rootPath,
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.green.shade900,
                        fontFamily: 'Menlo',
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Finder에서 프로젝트 보기',
                onPressed: () =>
                    Process.run('open', <String>['-R', best.project.rootPath]),
                icon: const Icon(Icons.folder_open_rounded, size: 18),
              ),
              IconButton(
                tooltip: 'Cursor / 에디터에서 열기',
                onPressed: () => openInPreferredEditor(best.project.rootPath),
                icon: const Icon(
                  Icons.code_rounded,
                  size: 18,
                  color: Colors.indigo,
                ),
              ),
            ],
          ),
          if (extras.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              '비슷한 후보 ${extras.length}개 — 자세히 시트에서 확인',
              style: TextStyle(fontSize: 11, color: Colors.green.shade900),
            ),
          ],
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.color, this.tooltip});
  final String label;
  final Color color;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
      ),
    );
    if (tooltip == null) return chip;
    return Tooltip(message: tooltip!, child: chip);
  }
}

class _PathRow extends StatelessWidget {
  const _PathRow({required this.label, required this.path, this.isUrl = false});
  final String label;
  final String path;
  final bool isUrl;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 64,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: Colors.grey.shade600,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              path,
              style: TextStyle(
                fontSize: 11,
                color: Colors.grey.shade800,
                fontFamily: 'Menlo',
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: '복사',
            iconSize: 14,
            onPressed: () => Clipboard.setData(ClipboardData(text: path)),
            icon: const Icon(Icons.copy_rounded),
          ),
          if (!isUrl)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Finder에서 보기',
              iconSize: 14,
              onPressed: () => Process.run('open', <String>['-R', path]),
              icon: const Icon(Icons.folder_open_rounded),
            ),
        ],
      ),
    );
  }
}

class _PlatformIcon extends StatelessWidget {
  const _PlatformIcon({required this.platform});
  final MacAppPlatform platform;

  @override
  Widget build(BuildContext context) {
    IconData icon;
    Color color;
    switch (platform) {
      case MacAppPlatform.macNative:
        icon = Icons.desktop_mac_rounded;
        color = Colors.lightBlue.shade700;
        break;
      case MacAppPlatform.macCatalyst:
        icon = Icons.tablet_mac_rounded;
        color = Colors.purple.shade700;
        break;
      case MacAppPlatform.iosOnMac:
        icon = Icons.phone_iphone_rounded;
        color = Colors.amber.shade800;
        break;
      case MacAppPlatform.flutterMac:
        icon = Icons.flutter_dash_rounded;
        color = Colors.teal.shade700;
        break;
      case MacAppPlatform.electron:
        icon = Icons.web_rounded;
        color = Colors.deepOrange.shade600;
        break;
      case MacAppPlatform.java:
        icon = Icons.coffee_rounded;
        color = Colors.brown.shade600;
        break;
      case MacAppPlatform.unknown:
        icon = Icons.apps_rounded;
        color = Colors.grey.shade600;
        break;
    }
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, color: color, size: 24),
    );
  }
}

class _EmptyMacState extends StatelessWidget {
  const _EmptyMacState();
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 60),
      child: Column(
        children: <Widget>[
          Icon(
            Icons.desktop_mac_rounded,
            size: 60,
            color: Colors.grey.shade400,
          ),
          const SizedBox(height: 12),
          Text(
            '아직 Mac 앱을 안 읽었어요',
            style: TextStyle(
              fontSize: 16,
              color: Colors.grey.shade700,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '위쪽 새로고침을 눌러서 /Applications 를 한 번 읽어주세요.',
            style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
          ),
        ],
      ),
    );
  }
}

class _NoMatchState extends StatelessWidget {
  const _NoMatchState({
    required this.onlyMineActive,
    required this.projectsScanning,
    required this.matchedCount,
    required this.onTurnOffOnlyMine,
    required this.onClearFocus,
  });
  final bool onlyMineActive;
  final bool projectsScanning;
  final int matchedCount;
  final VoidCallback onTurnOffOnlyMine;
  final VoidCallback? onClearFocus;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40),
      child: Column(
        children: <Widget>[
          Icon(
            projectsScanning
                ? Icons.travel_explore_rounded
                : Icons.inbox_rounded,
            size: 50,
            color: Colors.grey.shade500,
          ),
          const SizedBox(height: 8),
          Text(
            projectsScanning
                ? '아직 폴더를 읽고 있어요…'
                : onlyMineActive && matchedCount == 0
                ? '내 프로젝트와 매칭된 앱이 아직 없어요.'
                : '필터/검색 조건에 맞는 앱이 없어요.',
            style: TextStyle(
              color: Colors.grey.shade700,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          if (projectsScanning)
            Text(
              '잠깐만요. 위 노란 영역에 진행 상황이 보입니다.',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            )
          else if (onlyMineActive)
            Wrap(
              spacing: 8,
              alignment: WrapAlignment.center,
              children: <Widget>[
                if (onClearFocus != null)
                  OutlinedButton.icon(
                    onPressed: onClearFocus,
                    icon: const Icon(Icons.clear_all_rounded, size: 16),
                    label: const Text('폴더 포커스 해제'),
                  ),
                OutlinedButton.icon(
                  onPressed: onTurnOffOnlyMine,
                  icon: const Icon(Icons.filter_alt_off_rounded, size: 16),
                  label: const Text('전체 Mac 앱 보기'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Opens Finder, selecting the first existing per-app Library path, or
/// Application Support as a fallback. Moving only the `.app` to Trash does
/// **not** remove these folders.
Future<void> _revealMacAppUserDataInFinder(MacApp app) async {
  final String home = Platform.environment['HOME'] ?? '';
  if (home.isEmpty) return;
  final String? bid = app.bundleId?.trim();
  final List<String> candidates = <String>[
    if (bid != null && bid.isNotEmpty) '$home/Library/Containers/$bid',
    if (bid != null && bid.isNotEmpty) '$home/Library/Application Support/$bid',
    if (bid != null && bid.isNotEmpty) '$home/Library/Caches/$bid',
    if (bid != null && bid.isNotEmpty) '$home/Library/Preferences/$bid.plist',
    '$home/Library/Application Support',
  ];
  for (final String p in candidates) {
    if (await Directory(p).exists() || await File(p).exists()) {
      await Process.run('open', <String>['-R', p]);
      return;
    }
  }
  await Process.run('open', <String>['$home/Library/Application Support']);
}

void _openDetails(
  BuildContext context,
  MacApp app, {
  MacAppSourceMatch? match,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (BuildContext _) {
      return DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        expand: false,
        builder: (BuildContext context, ScrollController controller) {
          final List<MacAppSourceMatch> allMatches = matchMacAppToProjects(
            app,
            ProjectStore.instance.projects,
          );
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: PageStorage(
              bucket: PageStorageBucket(),
              child: ListView(
                controller: controller,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      _PlatformIcon(platform: app.platform),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          app.name,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          Navigator.of(context).maybePop();
                          await moveMacAppToTrash(app.bundlePath);
                        },
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: const Text('휴지통'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.red.shade700,
                          side: BorderSide(color: Colors.red.shade300),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '휴지통은 Release .app 번들만 Finder 휴지통으로 옮깁니다. '
                    '디스크에서 없애려면 나중에 휴지통을 비우세요. '
                    '앱 데이터·설정은 ~/Library(Containers, Application Support, Caches 등)에 '
                    '남을 수 있어요 — 번들 삭제만으로는 지워지지 않습니다.',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: Colors.grey.shade700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => _revealMacAppUserDataInFinder(app),
                      icon: Icon(
                        Icons.folder_special_outlined,
                        size: 18,
                        color: Colors.blueGrey.shade700,
                      ),
                      label: const Text('Library에서 데이터 폴더 찾기'),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _DetailGroup(
                    title: '한눈에',
                    rows: <_Row>[
                      _Row(
                        '플랫폼',
                        '${app.platform.label} — ${app.platform.hint}',
                      ),
                      _Row('출처', '${app.source.label} — ${app.source.hint}'),
                      if (app.shortVersion != null)
                        _Row('버전', app.shortVersion!),
                      if (app.version != null) _Row('빌드', app.version!),
                      if (app.minimumOS != null) _Row('최소 OS', app.minimumOS!),
                      if (app.bundleId != null) _Row('앱 ID', app.bundleId!),
                      if (app.signingTeam != null)
                        _Row('Team', app.signingTeam!),
                      if (app.signingId != null)
                        _Row('Identifier', app.signingId!),
                      if (app.sizeBytes != null && app.sizeBytes! > 0)
                        _Row('크기', _bytes(app.sizeBytes!)),
                      if (app.installedAt != null)
                        _Row('설치 시각', app.installedAt!.toString()),
                      if (app.lastModifiedAt != null)
                        _Row('수정 시각', app.lastModifiedAt!.toString()),
                      if (app.downloadUrl != null)
                        _Row('받은 곳', app.downloadUrl!),
                    ],
                  ),
                  _DetailGroup(
                    title: '경로',
                    rows: <_Row>[
                      _Row('번들', app.bundlePath),
                      if (app.executablePath != null)
                        _Row('실행 파일', app.executablePath!),
                    ],
                  ),
                  _SourceCandidatesGroup(
                    matches: allMatches.isEmpty && match != null
                        ? <MacAppSourceMatch>[match]
                        : allMatches,
                    app: app,
                  ),
                  if (app.frameworks.isNotEmpty)
                    _DetailGroup(
                      title: 'Frameworks (${app.frameworks.length})',
                      rows: app.frameworks
                          .map((String f) => _Row('•', f))
                          .toList(),
                    ),
                  if (app.rawInfoPlist.isNotEmpty)
                    _InfoPlistCollapsible(rawInfoPlist: app.rawInfoPlist),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

class _InfoPlistCollapsible extends StatefulWidget {
  const _InfoPlistCollapsible({required this.rawInfoPlist});
  final Map<String, dynamic> rawInfoPlist;

  @override
  State<_InfoPlistCollapsible> createState() => _InfoPlistCollapsibleState();
}

class _InfoPlistCollapsibleState extends State<_InfoPlistCollapsible> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return DeleteFixCollapsibleCard(
      expanded: _expanded,
      onToggle: () => setState(() => _expanded = !_expanded),
      leading: const Icon(Icons.description_outlined, size: 18),
      title: const Text(
        'Info.plist 전체',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText(
              _prettyJson(widget.rawInfoPlist),
              style: const TextStyle(fontFamily: 'Menlo', fontSize: 11),
            ),
          ),
        ),
      ],
    );
  }
}

class _Row {
  const _Row(this.k, this.v);
  final String k;
  final String v;
}

class _DetailGroup extends StatelessWidget {
  const _DetailGroup({required this.title, required this.rows});
  final String title;
  final List<_Row> rows;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          for (final _Row r in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SizedBox(
                    width: 90,
                    child: Text(
                      r.k,
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade700,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Expanded(
                    child: SelectableText(
                      r.v,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Detail-sheet section that lists every plausible source project for an
/// installed Mac app. Each row exposes "에디터에서 열기" + "Finder에서 보기".
class _SourceCandidatesGroup extends StatelessWidget {
  const _SourceCandidatesGroup({required this.matches, required this.app});
  final List<MacAppSourceMatch> matches;
  final MacApp app;

  @override
  Widget build(BuildContext context) {
    if (matches.isEmpty) {
      return _DetailGroup(
        title: '원본 프로젝트',
        rows: const <_Row>[
          _Row('상태', '못 찾았어요'),
          _Row(
            '해결',
            '우측 위 「Mac」 탭 노란 영역에 그 프로젝트가 들어 있는 폴더를 끌어다 놓아보세요. '
                '여러 개를 한 폴더 안에 모아두면 한 번에 인식됩니다.',
          ),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '원본 프로젝트 후보 (${matches.length})',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          for (final MacAppSourceMatch m in matches)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.green.shade200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    m.project.folderName,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'package: ${m.project.packageName} · 신뢰도 ${m.confidence}',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                  ),
                  Text(
                    m.reason,
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    m.project.rootPath,
                    style: const TextStyle(fontFamily: 'Menlo', fontSize: 11),
                  ),
                  if (m.project.recentMacAppPath != null) ...<Widget>[
                    const SizedBox(height: 2),
                    SelectableText(
                      '최근 빌드: ${m.project.recentMacAppPath}',
                      style: TextStyle(
                        fontFamily: 'Menlo',
                        fontSize: 11,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: <Widget>[
                      OutlinedButton.icon(
                        onPressed: () =>
                            openInPreferredEditor(m.project.rootPath),
                        icon: const Icon(Icons.code_rounded, size: 16),
                        label: const Text('에디터에서 열기'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => Process.run('open', <String>[
                          '-R',
                          m.project.rootPath,
                        ]),
                        icon: const Icon(Icons.folder_open_rounded, size: 16),
                        label: const Text('Finder'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String _bytes(int n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(0)} KB';
  if (n < 1024 * 1024 * 1024) {
    return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(n / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

String _prettyJson(Map<String, dynamic> m) {
  // Sort keys for stable presentation.
  final keys = m.keys.toList()..sort();
  final sb = StringBuffer('{\n');
  for (int i = 0; i < keys.length; i++) {
    final k = keys[i];
    sb.write('  "$k": ${_encode(m[k])}');
    if (i != keys.length - 1) sb.write(',');
    sb.write('\n');
  }
  sb.write('}');
  return sb.toString();
}

String _encode(dynamic v) {
  if (v is String) return '"${v.replaceAll('"', '\\"')}"';
  if (v is List) return '[${v.map(_encode).join(', ')}]';
  if (v is Map) {
    final entries = v.entries.map(
      (MapEntry e) => '"${e.key}": ${_encode(e.value)}',
    );
    return '{${entries.join(', ')}}';
  }
  return '$v';
}

/// Fire-and-forget [Future] runner that logs unhandled errors to [SilentLog]
/// instead of letting them turn into red zone errors.
void unawaitedWithLog(Future<void> f, String tag) {
  f.then(
    (_) {},
    onError: (Object e, StackTrace st) {
      SilentLog.error(tag, e, stackTrace: st);
    },
  );
}

/// Bottom sheet: Mac deploy choices (rebuild only, rebuild+run, copy to Desktop).
void _showMacProjectDeploySheet(BuildContext context, FlutterProject project) {
  final bool flutter = project.kind == ProjectKind.flutter;
  final bool nativeMac = isNativeAppleBuildableKind(project.kind);
  if (!flutter && !nativeMac) return;

  showModalBottomSheet<void>(
    context: context,
    builder: (BuildContext sheetCtx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Text(
              flutter ? 'Mac · 최신 버전 배포' : 'Mac · Xcode 릴리즈',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
            ),
          ),
          if (flutter) ...<Widget>[
            ListTile(
              leading: Icon(
                Icons.build_circle_outlined,
                color: Colors.teal.shade800,
              ),
              title: const Text('최신 릴리즈로만 빌드'),
              subtitle: const Text(
                '`flutter build macos --release` 만 실행합니다. '
                '기존 build 폴더의 .app 이 최신 소스로 덮어써집니다.',
                maxLines: 4,
              ),
              onTap: () {
                Navigator.pop(sheetCtx);
                unawaited(
                  _runMacFlutterRebuildFromProjectList(
                    context,
                    project: project,
                  ),
                );
              },
            ),
            ListTile(
              leading: Icon(
                Icons.play_circle_outline_rounded,
                color: Colors.teal.shade800,
              ),
              title: const Text('최신으로 빌드한 뒤 바로 실행'),
              subtitle: const Text(
                '릴리즈 빌드 후 `open -W` 로 실행합니다. '
                '앱을 종료하면 작업 로그도 멈춥니다.',
                maxLines: 4,
              ),
              onTap: () {
                Navigator.pop(sheetCtx);
                unawaited(
                  _runMacFlutterRebuildAndLaunchFromProject(
                    context,
                    project: project,
                  ),
                );
              },
            ),
            ListTile(
              leading: Icon(
                Icons.desktop_mac_rounded,
                color: Colors.teal.shade800,
              ),
              title: const Text('최신으로 빌드 후 바탕화면에 .app 복사'),
              subtitle: const Text(
                'build 폴더 원본은 그대로 두고, '
                '전달·백업용으로 데스크톱에 같은 번들을 복사합니다. '
                '이름이 겹치면 "(1)" 처럼 붙입니다.',
                maxLines: 5,
              ),
              onTap: () {
                Navigator.pop(sheetCtx);
                unawaited(
                  _runMacRebuildThenCopyToDesktop(context, project: project),
                );
              },
            ),
          ] else ...<Widget>[
            ListTile(
              leading: Icon(
                Icons.developer_mode_rounded,
                color: Colors.indigo.shade800,
              ),
              title: const Text('Xcode macOS 릴리즈만 빌드'),
              subtitle: const Text(
                'xcodebuild Release 산출물만 갱신합니다.',
                maxLines: 3,
              ),
              onTap: () {
                Navigator.pop(sheetCtx);
                unawaited(
                  _runMacFlutterRebuildFromProjectList(
                    context,
                    project: project,
                  ),
                );
              },
            ),
            ListTile(
              leading: Icon(
                Icons.play_circle_outline_rounded,
                color: Colors.indigo.shade800,
              ),
              title: const Text('빌드한 뒤 바로 실행'),
              subtitle: const Text('빌드된 .app 을 로그와 함께 실행합니다.', maxLines: 3),
              onTap: () {
                Navigator.pop(sheetCtx);
                unawaited(
                  _runNativeMacRebuildLaunchFromProject(
                    context,
                    project: project,
                  ),
                );
              },
            ),
            ListTile(
              leading: Icon(
                Icons.desktop_mac_rounded,
                color: Colors.indigo.shade800,
              ),
              title: const Text('빌드 후 바탕화면에 .app 복사'),
              subtitle: const Text(
                'DerivedData 등에서 찾은 .app 을 데스크톱으로 복사합니다.',
                maxLines: 3,
              ),
              onTap: () {
                Navigator.pop(sheetCtx);
                unawaited(
                  _runMacRebuildThenCopyToDesktop(context, project: project),
                );
              },
            ),
          ],
          const Divider(height: 1),
          ListTile(
            leading: Icon(
              Icons.terminal_rounded,
              color: Colors.blueGrey.shade800,
            ),
            title: const Text('Terminal에서 Mac 빌드'),
            subtitle: const Text(
              'Delete Fix 밖에서 flutter build macos / xcodebuild 실행',
              maxLines: 2,
            ),
            onTap: () {
              Navigator.pop(sheetCtx);
              unawaited(
                MacBuildTerminal.launchWithSnack(
                  context: context,
                  project: project,
                ),
              );
            },
          ),
          ListTile(
            leading: Icon(
              Icons.terminal_rounded,
              color: Colors.blueGrey.shade700,
            ),
            title: const Text('Terminal에서 빌드·실행 (클립보드 백업)'),
            subtitle: const Text(
              'Terminal.app 을 열어 자동 실행 + 같은 명령을 클립보드에도 복사',
              maxLines: 2,
            ),
            onTap: () {
              Navigator.pop(sheetCtx);
              unawaited(
                // copyRecipe now launches Terminal + keeps clipboard as backup.
                MacBuildTerminal.copyRecipe(project: project, context: context),
              );
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

Future<void> _runMacFlutterRebuildAndLaunchFromProject(
  BuildContext context, {
  required FlutterProject project,
}) async {
  if (project.kind != ProjectKind.flutter) return;
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: Duration(seconds: 4),
      content: Text(
        '최신 macOS 릴리즈를 빌드한 뒤 실행합니다. '
        '진행은 작업 서랍에서 확인하세요.',
      ),
    ),
  );
  final String expected = project.recentMacAppPath ?? '';
  unawaited(
    rebuildMacAndLaunch(
      projectRoot: project.rootPath,
      expectedBundlePath: expected,
    ).then((String? fresh) async {
      if (fresh != null) {
        await ProjectStore.instance.rescan();
        await MacAppStore.instance.rescan();
      }
    }),
  );
}

Future<void> _runNativeMacRebuildLaunchFromProject(
  BuildContext context, {
  required FlutterProject project,
}) async {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: Duration(seconds: 4),
      content: Text(
        'Xcode macOS 릴리즈를 빌드한 뒤 실행합니다. '
        '작업 서랍을 확인하세요.',
      ),
    ),
  );
  final String? path = await rebuildNativeAppleMacReleaseOnly(project: project);
  await ProjectStore.instance.rescan();
  await MacAppStore.instance.rescan();
  if (!context.mounted) return;
  if (path == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: const Text('Xcode 빌드에 실패했어요. 작업 서랍 로그를 확인해 주세요.'),
        backgroundColor: Colors.red.shade700,
      ),
    );
    return;
  }
  await launchMacApp(path);
}

Future<String> _uniqueDesktopAppBundlePath(String srcAppPath) async {
  final String? home = Platform.environment['HOME'];
  if (home == null || home.isEmpty) {
    throw StateError('HOME');
  }
  final String base = srcAppPath.split('/').last;
  if (!base.toLowerCase().endsWith('.app')) {
    throw StateError('not a .app bundle');
  }
  String candidate = '$home/Desktop/$base';
  int n = 1;
  while (await Directory(candidate).exists()) {
    final String stem = base.substring(0, base.length - 4);
    candidate = '$home/Desktop/$stem ($n).app';
    n++;
  }
  return candidate;
}

Future<void> _runMacRebuildThenCopyToDesktop(
  BuildContext context, {
  required FlutterProject project,
}) async {
  String? path;
  if (project.kind == ProjectKind.flutter) {
    path = await rebuildMacReleaseOnly(
      projectRoot: project.rootPath,
      expectedBundlePath: project.recentMacAppPath,
    );
  } else if (isNativeAppleBuildableKind(project.kind)) {
    path = await rebuildNativeAppleMacReleaseOnly(project: project);
  } else {
    return;
  }
  await ProjectStore.instance.rescan();
  await MacAppStore.instance.rescan();
  if (!context.mounted) return;
  if (!TerminalOnlyBuildPolicy.macRebuildSucceeded(path)) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: const Text('빌드에 실패해서 복사하지 못했어요.'),
        backgroundColor: Colors.red.shade700,
      ),
    );
    return;
  }
  if (TerminalOnlyBuildPolicy.isTerminalLaunchSentinel(path)) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          '외부 Terminal에서 Mac 빌드를 시작했어요. '
          '빌드가 끝나면 .app 을 Finder에서 바탕화면으로 복사하세요.',
        ),
      ),
    );
    return;
  }
  final String builtApp = path!;

  late final String dest;
  try {
    dest = await _uniqueDesktopAppBundlePath(builtApp);
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('바탕화면 경로를 만들 수 없어요: $e'),
        backgroundColor: Colors.red.shade700,
      ),
    );
    return;
  }

  final ProcessResult ditto = await Process.run('ditto', <String>[
    builtApp,
    dest,
  ], runInShell: false);
  if (!context.mounted) return;
  if (ditto.exitCode != 0) {
    final String err = ditto.stderr.toString().trim();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          err.isEmpty ? '복사(ditto) 실패 (exit ${ditto.exitCode})' : '복사 실패: $err',
        ),
        backgroundColor: Colors.red.shade700,
      ),
    );
    return;
  }

  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text('바탕화면에 복사했어요:\n${dest.split('/').last}'),
      action: SnackBarAction(
        label: 'Finder',
        onPressed: () {
          unawaited(Process.run('open', <String>['-R', dest]));
        },
      ),
    ),
  );
  unawaited(Process.run('open', <String>['-R', dest]));
}

/// `flutter build macos --release` only — refreshes the store so paths line
/// up with the newest `.app` under `build/macos/.../Release/`.
Future<void> _runMacFlutterRebuildReleaseOnly(
  BuildContext context, {
  required MacApp app,
  required String projectRoot,
}) async {
  final String? path = await rebuildMacReleaseOnly(
    projectRoot: projectRoot,
    expectedBundlePath: app.bundlePath,
  );
  await MacAppStore.instance.rescan();
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text(
        path == null
            ? 'Mac 릴리즈 빌드에 실패했어요. 작업 서랍에서 로그를 확인해 주세요.'
            : '최신 릴리즈 .app 을 만들었어요. 위 녹색 「실행」으로 띄우거나 '
                  '작업 서랍의 바로가기를 쓰세요.',
      ),
    ),
  );
}

/// Mac rebuild from the **project list** (amber panel) — Flutter or native.
Future<void> _runMacFlutterRebuildFromProjectList(
  BuildContext context, {
  required FlutterProject project,
}) async {
  if (project.kind == ProjectKind.flutter) {
    final String? path = await rebuildMacReleaseOnly(
      projectRoot: project.rootPath,
      expectedBundlePath: project.recentMacAppPath,
    );
    await ProjectStore.instance.rescan();
    await MacAppStore.instance.rescan();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          path == null
              ? 'Mac 릴리즈 빌드에 실패했어요. 작업 서랍에서 로그를 확인해 주세요.'
              : '「${project.folderName}」에서 최신 macOS 릴리즈 .app 을 만들었어요. '
                    'Mac 카드가 갱신되었는지 확인해 주세요.',
        ),
      ),
    );
    return;
  }
  if (isNativeAppleBuildableKind(project.kind)) {
    final String? path = await rebuildNativeAppleMacReleaseOnly(
      project: project,
    );
    await ProjectStore.instance.rescan();
    await MacAppStore.instance.rescan();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          path == null
              ? 'Xcode macOS 빌드에 실패했어요. 작업 서랍에서 로그를 확인해 주세요.'
              : '「${project.folderName}」에서 Xcode macOS .app 을 만들었어요.',
        ),
      ),
    );
    return;
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text(
        '「${project.folderName}」(${project.kind.label})은 맥 자동 빌드를 '
        '지원하지 않아요.',
      ),
    ),
  );
}

void _queueMacFlutterRebuildAndLaunch(
  BuildContext context, {
  required MacApp app,
  required String projectRoot,
}) {
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: Duration(seconds: 4),
      content: Text(
        '재빌드한 뒤 앱을 실행합니다. 창을 종료하면 작업이 끝나요. '
        '진행 상황은 작업 서랍에서 보세요.',
      ),
    ),
  );
  unawaited(
    rebuildMacAndLaunch(
      projectRoot: projectRoot,
      expectedBundlePath: app.bundlePath,
    ).then((String? freshPath) {
      if (freshPath != null) {
        unawaitedWithLog(
          MacAppStore.instance.rescan(),
          'mac_rebuild_launch_rescan',
        );
      }
    }),
  );
}

/// Try to launch a Mac app. If the cached bundle path is gone (because the
/// project was cleaned or rebuilt), pop a dialog offering to rebuild via
/// `flutter build macos --release` and then launch the fresh `.app`.
///
/// This is the central recovery path for the very common "the file is
/// clearly detected, but it just won't launch" situation. The card already
/// switches to an orange "재빌드" button when it knows the bundle is
/// missing, so most users will never actually hit the dialog branch — but
/// the dialog is the safety net for the race between render and click.
Future<void> _smartLaunchMacApp(
  BuildContext context, {
  required MacApp app,
  required String? projectRoot,
}) async {
  final bool exists = Directory(app.bundlePath).existsSync();
  if (exists) {
    unawaited(launchMacApp(app.bundlePath));
    return;
  }

  // Bundle is gone. If we have no project to rebuild from, just say so.
  final String? root =
      projectRoot ?? inferFlutterProjectRootFromBundle(app.bundlePath);
  if (root == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text(
          '빌드 파일이 사라졌어요. 원본 Flutter 프로젝트 폴더를 찾지 못해서 자동 재빌드는 못해요. '
          '위쪽 노란 영역에 프로젝트 폴더를 끌어다 놓으면 다음부터는 자동으로 재빌드할 수 있어요.',
        ),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 5),
      ),
    );
    return;
  }

  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      title: const Text('이 빌드는 사라졌어요'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '${app.name} 의 .app 번들이 더 이상 디스크에 없어요.',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            '이전 위치:\n${app.bundlePath}',
            style: const TextStyle(fontFamily: 'Menlo', fontSize: 11),
          ),
          const SizedBox(height: 10),
          const Text(
            '대부분 `flutter clean` 또는 새 빌드로 인해 지워진 경우예요. '
            '아래 프로젝트에서 다시 빌드해서 띄울까요?',
          ),
          const SizedBox(height: 8),
          Text(
            root,
            style: const TextStyle(
              fontFamily: 'Menlo',
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('취소'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(ctx).pop(true),
          icon: const Icon(Icons.build_rounded, size: 18),
          label: const Text('재빌드 & 실행'),
        ),
      ],
    ),
  );

  if (confirmed != true) return;

  unawaited(
    rebuildMacAndLaunch(
      projectRoot: root,
      expectedBundlePath: app.bundlePath,
    ).then((String? freshPath) {
      if (freshPath != null) {
        // Rescan so the card no longer shows "빌드 없음" once the build is back.
        unawaitedWithLog(MacAppStore.instance.rescan(), 'mac_rebuild_rescan');
      }
    }),
  );
}

/// Yellow ribbon shown on cards whose cached bundle path no longer exists.
/// Tells the user *before* they click the play button why the launch would
/// fail, and offers a one-button recovery when a project root is available.
class _StaleBundleRibbon extends StatelessWidget {
  const _StaleBundleRibbon({
    required this.bundlePath,
    required this.projectRoot,
    required this.onRebuild,
  });
  final String bundlePath;
  final String? projectRoot;
  final VoidCallback? onRebuild;

  @override
  Widget build(BuildContext context) {
    final bool canRebuild = onRebuild != null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.orange.shade300),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            Icons.warning_amber_rounded,
            color: Colors.orange.shade800,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '빌드 파일이 사라졌어요 (flutter clean / 새 빌드로 지워졌을 가능성)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Colors.orange.shade900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  bundlePath,
                  style: const TextStyle(fontFamily: 'Menlo', fontSize: 11),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (canRebuild) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    '원본 프로젝트: $projectRoot',
                    style: TextStyle(
                      fontFamily: 'Menlo',
                      fontSize: 11,
                      color: Colors.orange.shade900,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ] else ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    '원본 프로젝트를 못 찾아서 자동 재빌드는 못해요. '
                    '위쪽 노란 영역에 프로젝트 폴더를 끌어다 놓아 주세요.',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.orange.shade900,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (canRebuild) ...<Widget>[
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: onRebuild,
              icon: const Icon(Icons.build_rounded, size: 16),
              label: const Text('재빌드 & 실행'),
              style: FilledButton.styleFrom(
                backgroundColor: Colors.orange.shade700,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
