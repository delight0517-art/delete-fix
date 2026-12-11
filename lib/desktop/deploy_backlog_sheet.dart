import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_icon_audit_service.dart';
import 'deploy_backlog_service.dart';
import 'deploy_backlog_window_launcher.dart';
import 'deploy_backlog_window_screen.dart';
import 'deploy_backlog_iphone_actions.dart';
import 'deploy_queue_runner.dart';
import 'deploy_track_store.dart';
import 'ios_runner_bundle_patch.dart';
import 'jobs.dart';
import 'sibling_install_prefs.dart';

/// Light surface for deploy backlog (sheet / separate window).
const Color kDeployBacklogSurface = Color(0xFFF4FAFF);

/// How the deploy backlog panel is hosted (sheet vs full window).
enum DeployBacklogPresentation { sheet, fullscreen, window }

/// Opens the backlog as a bottom sheet (default from home).
Future<void> showDeployBacklogSheet(
  BuildContext context, {
  required Future<void> Function() onRefreshSources,
  required String? iphoneDeviceId,
  String? iphoneDeviceName,
  DeployPlatform? initialPlatform,
}) async {
  await DeployTrackStore.instance.load();
  if (!context.mounted) return;
  final NavigatorState rootNav = Navigator.of(context, rootNavigator: true);
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (BuildContext ctx) {
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.94,
        minChildSize: 0.5,
        maxChildSize: 0.98,
        builder: (BuildContext ctx, ScrollController scroll) {
          return DeployBacklogPanel(
            scrollController: scroll,
            onRefreshSources: onRefreshSources,
            iphoneDeviceId: iphoneDeviceId,
            iphoneDeviceName: iphoneDeviceName,
            initialPlatform: initialPlatform,
            presentation: DeployBacklogPresentation.sheet,
            onOpenExpanded: () async {
              Navigator.of(ctx).pop();
              await showDeployBacklogExpandedPage(
                rootNav.context,
                onRefreshSources: onRefreshSources,
                iphoneDeviceId: iphoneDeviceId,
                iphoneDeviceName: iphoneDeviceName,
                initialPlatform: initialPlatform,
              );
            },
            onOpenSeparateWindow: Platform.isMacOS
                ? () async {
                    Navigator.of(ctx).pop();
                    await DeployBacklogWindowLauncher.open(
                      iphoneDeviceId: iphoneDeviceId,
                      iphoneDeviceName: iphoneDeviceName,
                      initialPlatform: initialPlatform,
                    );
                  }
                : null,
          );
        },
      );
    },
  );
}

/// Shared UI for sheet, expanded route, and macOS secondary window.
class DeployBacklogPanel extends StatefulWidget {
  const DeployBacklogPanel({
    super.key,
    this.scrollController,
    required this.onRefreshSources,
    required this.iphoneDeviceId,
    this.iphoneDeviceName,
    this.initialPlatform,
    this.presentation = DeployBacklogPresentation.sheet,
    this.onOpenExpanded,
    this.onOpenSeparateWindow,
  });

  final ScrollController? scrollController;
  final Future<void> Function() onRefreshSources;
  final String? iphoneDeviceId;
  final String? iphoneDeviceName;
  final DeployPlatform? initialPlatform;
  final DeployBacklogPresentation presentation;
  final VoidCallback? onOpenExpanded;
  final VoidCallback? onOpenSeparateWindow;

  @override
  State<DeployBacklogPanel> createState() => _DeployBacklogPanelState();
}

enum _BacklogListMode { needsDeploy, installedUpdated, allTargets, hiddenOnly }

class _DeployBacklogPanelState extends State<DeployBacklogPanel> {
  final TextEditingController _search = TextEditingController();
  bool _deploying = false;
  _BacklogListMode _listMode = _BacklogListMode.needsDeploy;
  DeployPlatform? _platformFilter;
  late final ScrollController _listScroll =
      widget.scrollController ?? ScrollController();
  bool _filtersExpanded = false;

  bool get _compactHeader =>
      widget.presentation == DeployBacklogPresentation.sheet;

  bool get _showTitleBlock =>
      widget.presentation != DeployBacklogPresentation.window;

  @override
  void initState() {
    super.initState();
    _platformFilter = widget.initialPlatform;
    _filtersExpanded = !_compactHeader;
    DeployBacklogService.instance.addListener(_onBacklog);
    DeployTrackStore.instance.addListener(_onBacklog);
    AppIconAuditService.instance.addListener(_onBacklog);
    unawaited(AppIconAuditService.instance.load());
  }

  @override
  void dispose() {
    DeployBacklogService.instance.removeListener(_onBacklog);
    DeployTrackStore.instance.removeListener(_onBacklog);
    AppIconAuditService.instance.removeListener(_onBacklog);
    _search.dispose();
    if (widget.scrollController == null) {
      _listScroll.dispose();
    }
    super.dispose();
  }

  void _onBacklog() {
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    await widget.onRefreshSources();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('프로젝트·기기·Mac 앱 목록을 다시 읽었어요.'),
      ),
    );
  }

  /// "아이콘 전체 점검" — 지금 목록에 있는 프로젝트 루트들(중복 제거)에
  /// 대해 `check_app_icon.sh`를 순회 실행하고 요약 스낵바를 띄운다
  /// (2026-08-13).
  Future<void> _auditIcons() async {
    final DeployBacklogService svc = DeployBacklogService.instance;
    final Set<String> roots = svc.allEntries
        .map((DeployBacklogEntry e) => e.projectRoot)
        .toSet();
    if (roots.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('점검할 프로젝트가 없어요 — 먼저 새로고침해보세요.'),
        ),
      );
      return;
    }
    await AppIconAuditService.instance.auditAll(roots.toList());
    if (!mounted) return;
    final int missing = AppIconAuditService.instance.missingCount;
    final int ok = AppIconAuditService.instance.okCount;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('아이콘 점검 완료 — 정상 $ok개 / 누락 $missing개'),
      ),
    );
  }

  List<DeployBacklogEntry> _visibleEntries(DeployBacklogService svc) {
    final List<DeployBacklogEntry> entries = svc.filtered(
      platform: _platformFilter,
      needsOnly:
          _listMode == _BacklogListMode.needsDeploy ||
          _listMode == _BacklogListMode.installedUpdated,
      hiddenOnly: _listMode == _BacklogListMode.hiddenOnly,
    );
    final String query = _search.text.trim().toLowerCase();
    return entries
        .where((DeployBacklogEntry entry) {
          if (_listMode == _BacklogListMode.installedUpdated &&
              !_isInstalledUpdate(entry)) {
            return false;
          }
          return query.isEmpty ||
              entry.displayTitle.toLowerCase().contains(query) ||
              entry.folderName.toLowerCase().contains(query) ||
              entry.productName.toLowerCase().contains(query) ||
              (entry.bundleId?.toLowerCase().contains(query) ?? false) ||
              entry.projectRoot.toLowerCase().contains(query);
        })
        .toList(growable: false);
  }

  bool _isInstalledUpdate(DeployBacklogEntry e) =>
      e.platform == DeployPlatform.iphone &&
      e.deviceVersion != null &&
      e.hasConfirmedUpdate &&
      !e.excluded;

  List<DeployBacklogEntry> _installedIphoneUpdates(
    DeployBacklogService svc,
  ) => svc.needsDeployEntries
      .where(_isInstalledUpdate)
      .toList(growable: false);

  int _platformCount(DeployBacklogService svc, DeployPlatform platform) {
    if (_listMode == _BacklogListMode.installedUpdated) {
      return platform == DeployPlatform.iphone
          ? svc.needsDeployEntries.where(_isInstalledUpdate).length
          : 0;
    }
    return _listMode == _BacklogListMode.needsDeploy
        ? svc.countForPlatform(platform)
        : svc.allCountForPlatform(platform);
  }

  static const List<DeployPlatform> _backlogPlatformOrder = <DeployPlatform>[
    DeployPlatform.iphone,
    DeployPlatform.mac,
    DeployPlatform.android,
    DeployPlatform.website,
  ];

  /// Flat list with optional section headers when [platform] filter is off.
  List<Object> _backlogListItems(List<DeployBacklogEntry> visible) {
    if (_platformFilter != null) {
      return visible;
    }
    final List<Object> out = <Object>[];
    for (final DeployPlatform p in _backlogPlatformOrder) {
      final List<DeployBacklogEntry> group = visible
          .where((DeployBacklogEntry e) => e.platform == p)
          .toList();
      if (group.isEmpty) continue;
      out.add(_DeployBacklogSectionHeader(platform: p, count: group.length));
      out.addAll(group);
    }
    return out;
  }

  Future<void> _persistSelection(DeployBacklogEntry e, bool selected) async {
    e.selected = selected;
    await DeployTrackStore.instance.setBacklogSelected(
      projectRoot: e.projectRoot,
      platform: e.platform,
      selected: selected,
    );
  }

  Future<void> _restoreAllHidden() async {
    await DeployTrackStore.instance.restoreAllExcluded();
    DeployBacklogService.instance.applyAllUnexcluded();
    if (!mounted) return;
    setState(() => _listMode = _BacklogListMode.allTargets);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('숨긴 항목을 모두 목록에 다시 넣었어요.'),
      ),
    );
  }

  Future<void> _updateAllInstalledIphoneApps() async {
    if (_deploying || DeployQueueRunner.isRunning) return;
    final List<DeployBacklogEntry> updates = _installedIphoneUpdates(
      DeployBacklogService.instance,
    );
    if (updates.isEmpty) return;
    final bool confirmed =
        await showDialog<bool>(
          context: context,
          builder: (BuildContext dialogContext) => AlertDialog(
            title: const Text('설치된 iPhone 앱 업데이트'),
            content: Text(
              '이미 설치된 Delete Fix 소스 앱 중 업데이트가 확인된 '
              '${updates.length}개를 순서대로 빌드·설치할까요?\n\n'
              '${updates.map((DeployBacklogEntry e) => '${e.displayTitle} · ${e.deviceVersion} → ${e.localVersion}').join('\n')}',
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('업데이트 시작'),
              ),
            ],
          ),
        ) ??
        false;
    if (confirmed && mounted) await _runQueue(entries: updates);
  }

  Future<void> _runQueue({List<DeployBacklogEntry>? entries}) async {
    if (_deploying || DeployQueueRunner.isRunning) return;
    final DeployBacklogService svc = DeployBacklogService.instance;
    final List<DeployBacklogEntry> selected = entries == null
        ? _visibleEntries(svc)
              .where((DeployBacklogEntry e) => e.selected)
              .toList()
        : svc.needsDeployEntries
              .where(
                (DeployBacklogEntry current) =>
                    !current.excluded &&
                    _isInstalledUpdate(current) &&
                    entries.any(
                      (DeployBacklogEntry requested) =>
                          requested.projectRoot == current.projectRoot &&
                          requested.localVersion == current.localVersion &&
                          requested.deviceVersion == current.deviceVersion,
                    ),
              )
              .toList(growable: false);
    if (selected.isEmpty) return;

    final List<DeployBacklogEntry> iphoneSelected = selected
        .where((DeployBacklogEntry e) => e.platform == DeployPlatform.iphone)
        .toList();
    if (iphoneSelected.isNotEmpty &&
        (widget.iphoneDeviceId == null || widget.iphoneDeviceId!.isEmpty)) {
      var anyRemembered = false;
      for (final DeployBacklogEntry e in iphoneSelected) {
        final DeployBacklogIphoneTarget? t =
            await DeployBacklogIphoneActions.resolve(
              projectRoot: e.projectRoot,
              liveDeviceId: widget.iphoneDeviceId,
              liveDeviceName: widget.iphoneDeviceName,
            );
        if (t != null && t.usingRemembered) {
          anyRemembered = true;
          break;
        }
      }
      if (!mounted) return;
      if (!anyRemembered) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 10),
            content: Text(
              'iPhone USB가 목록에 없어도 **Terminal 재설치**·**터미널 명령 복사**는 '
              '아래 버튼으로 할 수 있어요. (한 번이라도 이 Mac에서 재설치한 적이 있어야 '
              '직전 iPhone UUID를 씁니다.)',
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 8),
            content: Text('▌ USB 미선택 — **직전 연결 iPhone** UUID로 배포 대기열을 진행합니다.'),
          ),
        );
      }
    }

    setState(() => _deploying = true);
    final DeployQueueRunReport report = await DeployQueueRunner.runSelected(
      entries: selected,
      iphoneDeviceId: widget.iphoneDeviceId,
      iphoneDeviceName: widget.iphoneDeviceName,
    );
    if (!mounted) return;
    setState(() => _deploying = false);
    await DeployBacklogService.instance.refresh();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 8),
        content: Text(report.message),
      ),
    );
  }

  List<DeployBacklogEntry> _selectedEntries() {
    return _visibleEntries(
      DeployBacklogService.instance,
    ).where((DeployBacklogEntry e) => e.selected).toList();
  }

  Future<DeployBacklogIphoneTarget?> _resolveIphoneTarget(
    DeployBacklogEntry entry,
  ) => DeployBacklogIphoneActions.resolve(
    projectRoot: entry.projectRoot,
    liveDeviceId: widget.iphoneDeviceId,
    liveDeviceName: widget.iphoneDeviceName,
  );

  Future<void> _entryCopyTerminal(DeployBacklogEntry entry) async {
    final DeployBacklogIphoneTarget? target = await _resolveIphoneTarget(entry);
    if (target == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            'iPhone UUID를 모릅니다. USB로 기기를 선택하거나, '
            '이 프로젝트를 한 번 재설치한 뒤 다시 시도하세요.',
          ),
        ),
      );
      return;
    }
    await DeployBacklogIphoneActions.copyRecipeToClipboard(
      entry: entry,
      target: target,
      context: context,
    );
  }

  Future<void> _entryTerminalReinstall(DeployBacklogEntry entry) async {
    final DeployBacklogIphoneTarget? target = await _resolveIphoneTarget(entry);
    if (target == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('iPhone UUID를 모릅니다. USB 선택 또는 「터미널 명령 복사」를 쓰세요.'),
        ),
      );
      return;
    }
    await DeployBacklogIphoneActions.launchTerminalReinstall(
      entry: entry,
      target: target,
      context: context,
    );
  }

  Future<void> _runTerminalForSelected() async {
    if (_deploying || DeployQueueRunner.isRunning) return;
    final List<DeployBacklogEntry> iphone = _selectedEntries()
        .where((DeployBacklogEntry e) => e.platform == DeployPlatform.iphone)
        .toList();
    if (iphone.isEmpty) return;

    setState(() => _deploying = true);
    var succeeded = 0;
    var failed = 0;
    var skipped = 0;
    for (final DeployBacklogEntry e in iphone) {
      final DeployBacklogIphoneTarget? target = await _resolveIphoneTarget(e);
      if (target == null) {
        skipped++;
        continue;
      }
      final Job job = JobController.instance.add(
        title: 'iPhone Terminal 설치',
        subtitle: e.folderName,
      );
      job.bindProjectRoot(e.projectRoot);
      final bool queued =
          await DeployBacklogIphoneActions.launchTerminalReinstall(
            entry: e,
            target: target,
            deployBatchQueue: true,
            attachJob: job,
            context: context,
          );
      if (!queued) {
        if (job.isRunning) job.finishFailed();
        failed++;
        continue;
      }
      await waitForJobFinished(job);
      if (job.status == JobStatus.success) {
        succeeded++;
        await DeployTrackStore.instance.recordDeploy(
          projectRoot: e.projectRoot,
          platform: DeployPlatform.iphone,
          localVersionLabel: e.localVersion,
          bundleId:
              e.bundleId ?? await DeployBacklogIphoneActions.readBundleId(e),
          success: true,
          routeLabel: 'terminal',
        );
      } else if (job.status == JobStatus.cancelled) {
        skipped++;
      } else {
        failed++;
      }
    }
    if (!mounted) return;
    setState(() => _deploying = false);
    await DeployBacklogService.instance.refresh();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 8),
        content: Text('설치 결과 · 성공 $succeeded · 실패 $failed · 건너뜀 $skipped'),
      ),
    );
  }

  Future<void> _copyTerminalForSelected() async {
    final List<DeployBacklogEntry> iphone = _selectedEntries()
        .where((DeployBacklogEntry e) => e.platform == DeployPlatform.iphone)
        .toList();
    if (iphone.isEmpty) return;

    final StringBuffer buf = StringBuffer();
    var copied = 0;
    for (final DeployBacklogEntry e in iphone) {
      final DeployBacklogIphoneTarget? target = await _resolveIphoneTarget(e);
      if (target == null) continue;
      final String? text = await DeployBacklogIphoneActions.buildRecipeText(
        entry: e,
        target: target,
      );
      if (text == null || text.isEmpty) continue;
      if (copied > 0) {
        buf.writeln();
        buf.writeln('# ─── ${e.displayTitle} ───');
        buf.writeln();
      }
      buf.write(text);
      copied++;
    }
    if (copied == 0) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('복사할 iPhone 명령이 없어요 (UUID·번들 ID 확인).'),
        ),
      );
      return;
    }
    await Clipboard.setData(ClipboardData(text: buf.toString()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 8),
        content: Text('▌ 선택 iPhone $copied개 터미널 명령을 클립보드에 복사했어요.'),
      ),
    );
  }

  Future<void> _selectAllVisible(bool value) async {
    for (final DeployBacklogEntry e in _visibleEntries(
      DeployBacklogService.instance,
    )) {
      if (e.excluded) continue;
      await _persistSelection(e, value);
    }
    if (mounted) setState(() {});
  }

  Widget _buildFiltersSection(
    BuildContext context,
    DeployBacklogService svc,
    List<DeployBacklogEntry> visible,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (_showTitleBlock) ...<Widget>[
          Text(
            'Update all apps',
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
          ),
          Text(
            '앱 일괄 업데이트 · 리빌드',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Colors.indigo.shade800,
            ),
          ),
          const SizedBox(height: 6),
        ],
        Text(
          '등록된 프로젝트 ${svc.projectCount}개 · 배포 항목 ${svc.totalEntryCount}개 '
          '(체크 ${DeployTrackStore.instance.persistedSelectedCount}개 저장됨)',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: Colors.indigo.shade900,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '「전체」일 때 iPhone / Mac / Android / Website **섹션**으로 나뉩니다. '
          'iPhone·Android = 연결된 **폰**, Mac = **이 Mac**. '
          '체크는 앱을 닫아도 저장됩니다 '
          '(백업: ~/Library/Logs/Delete Fix/deploy_track_backup.json).',
          style: TextStyle(
            fontSize: 12,
            height: 1.35,
            color: Colors.grey.shade800,
          ),
        ),
        if (widget.iphoneDeviceId == null) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            'iPhone: USB 목록에 없어도 **Terminal 재설치**·**터미널 명령 복사** 가능 '
            '(직전에 이 Mac에서 쓴 iPhone UUID). USB 선택 시 더 정확합니다.',
            style: TextStyle(
              fontSize: 12,
              color: Colors.orange.shade900,
              fontWeight: FontWeight.w600,
              height: 1.35,
            ),
          ),
        ],
        const SizedBox(height: 10),
        TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: '앱 이름·번들 ID·경로 검색…',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '검색 지우기',
                    onPressed: () {
                      _search.clear();
                      setState(() {});
                    },
                    icon: const Icon(Icons.close_rounded),
                  ),
            isDense: true,
            filled: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 10),
        _PlatformCountsRow(svc: svc),
        const SizedBox(height: 8),
        SegmentedButton<_BacklogListMode>(
          segments: <ButtonSegment<_BacklogListMode>>[
            const ButtonSegment<_BacklogListMode>(
              value: _BacklogListMode.needsDeploy,
              label: Text('배포 필요'),
              icon: Icon(Icons.priority_high_rounded, size: 18),
            ),
            const ButtonSegment<_BacklogListMode>(
              value: _BacklogListMode.installedUpdated,
              label: Text('설치 앱 업데이트'),
              icon: Icon(Icons.system_update_alt_rounded, size: 18),
            ),
            const ButtonSegment<_BacklogListMode>(
              value: _BacklogListMode.allTargets,
              label: Text('모든 대상'),
              icon: Icon(Icons.apps_rounded, size: 18),
            ),
            ButtonSegment<_BacklogListMode>(
              value: _BacklogListMode.hiddenOnly,
              label: Text('숨김 (${svc.excludedCount})'),
              icon: const Icon(Icons.visibility_off_rounded, size: 18),
            ),
          ],
          selected: <_BacklogListMode>{_listMode},
          onSelectionChanged: (Set<_BacklogListMode> s) {
            setState(() => _listMode = s.first);
          },
        ),
        if (svc.excludedCount > 0 &&
            _listMode != _BacklogListMode.hiddenOnly) ...<Widget>[
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _restoreAllHidden,
              icon: const Icon(Icons.restore_rounded, size: 18),
              label: Text('숨긴 ${svc.excludedCount}개 모두 복구'),
            ),
          ),
        ],
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: <Widget>[
              FilterChip(
                label: const Text('전체 · 섹션 구분'),
                selected: _platformFilter == null,
                onSelected: (_) => setState(() => _platformFilter = null),
              ),
              const SizedBox(width: 6),
              for (final DeployPlatform p in DeployPlatform.values)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    avatar: Icon(_platformIcon(p), size: 16),
                    label: Text(
                      '${p.labelKo} '
                      '(${_platformCount(svc, p)}) · '
                      '${p.installTargetKo}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    selected: _platformFilter == p,
                    onSelected: (_) => setState(() => _platformFilter = p),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            FilledButton.tonalIcon(
              onPressed: svc.scanning ? null : _refresh,
              icon: svc.scanning
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded),
              label: const Text('새로고침'),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: AppIconAuditService.instance.auditing
                  ? null
                  : () => unawaited(_auditIcons()),
              icon: AppIconAuditService.instance.auditing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.image_outlined, size: 18),
              label: const Text('아이콘 전체 점검'),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: visible.isEmpty
                  ? null
                  : () => unawaited(_selectAllVisible(true)),
              child: const Text('전체 선택'),
            ),
            TextButton(
              onPressed: visible.isEmpty
                  ? null
                  : () => unawaited(_selectAllVisible(false)),
              child: const Text('선택 해제'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildHeaderToolbar(
    BuildContext context,
    DeployBacklogService svc,
    List<DeployBacklogEntry> visible,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 4, 0),
      child: Row(
        children: <Widget>[
          if (_compactHeader)
            Expanded(
              child: Text(
                '목록 ${visible.length}개 · 프로젝트 ${svc.projectCount}개',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.indigo.shade900,
                ),
              ),
            )
          else
            const Spacer(),
          if (widget.onOpenExpanded != null)
            IconButton(
              tooltip: '전체 화면으로 보기',
              icon: const Icon(Icons.fullscreen_rounded),
              onPressed: widget.onOpenExpanded,
            ),
          if (widget.onOpenSeparateWindow != null)
            IconButton(
              tooltip: '별도 창으로 열기 (목록 크게)',
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: widget.onOpenSeparateWindow,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final DeployBacklogService svc = DeployBacklogService.instance;
    final List<DeployBacklogEntry> visible = _visibleEntries(svc);
    final List<Object> backlogListItems = _backlogListItems(visible);
    final int selectedCount = visible
        .where((DeployBacklogEntry e) => e.selected)
        .length;
    final int selectedIphoneCount = visible
        .where(
          (DeployBacklogEntry e) =>
              e.selected && e.platform == DeployPlatform.iphone,
        )
        .length;

    final Widget filters = Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: _buildFiltersSection(context, svc, visible),
    );

    final bool windowMode =
        widget.presentation == DeployBacklogPresentation.window;
    final Color surface = windowMode
        ? kDeployBacklogSurface
        : Theme.of(context).scaffoldBackgroundColor;

    final Widget panel = SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _buildHeaderToolbar(context, svc, visible),
          if (_compactHeader)
            Material(
              color: Colors.indigo.shade50.withValues(alpha: 0.35),
              child: ExpansionTile(
                initiallyExpanded: _filtersExpanded,
                onExpansionChanged: (bool open) {
                  setState(() => _filtersExpanded = open);
                },
                title: Text(
                  _filtersExpanded ? '필터 · 새로고침' : '필터 · 새로고침 (탭해서 펼치기)',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  '배포 필요 ${svc.needsDeployCount} · 전체 ${svc.totalEntryCount}',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                ),
                children: <Widget>[filters],
              ),
            )
          else
            filters,
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        svc.scanning
                            ? '스캔 중…'
                            : _listMode == _BacklogListMode.hiddenOnly
                            ? '숨긴 항목이 없어요.\n'
                                  '목록에서 눈 아이콘으로 제외한 앱이 여기 표시됩니다.'
                            : _listMode == _BacklogListMode.needsDeploy
                            ? '배포가 필요한 항목이 없어요.\n'
                                  '「모든 대상」에서 iPhone·Mac·Android를 '
                                  '직접 고르거나, F5로 프로젝트를 다시 스캔하세요.'
                            : '표시할 항목이 없어요.\n'
                                  '상단 **내 프로젝트 폴더** 등록 후 F5 새로고침 — '
                                  'ios/·macos/·android/ 폴더가 있으면 Mac·iPhone에도 나타납니다.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          height: 1.4,
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _listScroll,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    itemCount: backlogListItems.length,
                    itemBuilder: (BuildContext context, int i) {
                      final Object item = backlogListItems[i];
                      if (item is _DeployBacklogSectionHeader) {
                        return item;
                      }
                      final DeployBacklogEntry entry =
                          item as DeployBacklogEntry;
                      return _EntryTile(
                        entry: entry,
                        liveIphoneDeviceId: widget.iphoneDeviceId,
                        onPersistSelection: _persistSelection,
                        onChanged: () => setState(() {}),
                        onTerminalReinstall: () =>
                            unawaited(_entryTerminalReinstall(entry)),
                        onCopyTerminal: () =>
                            unawaited(_entryCopyTerminal(entry)),
                      );
                    },
                  ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              8,
              16,
              12 + MediaQuery.paddingOf(context).bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Text(
                  '자동으로 빌드·설치하지 않아요. 작업을 마칠 때 최신 앱을 선택해 한 번에 배포하세요.',
                  style: TextStyle(fontSize: 11, color: Colors.black54),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                if (selectedCount > 0)
                  Text(
                    '선택 $selectedCount개 · iPhone은 한 번에 하나씩 설치하고 결과를 확인합니다\n'
                    '「선택 항목 빌드·배포」= iPhone·Mac·Android 순서대로 작업 서랍',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                    textAlign: TextAlign.center,
                  ),
                if (selectedIphoneCount > 0) ...<Widget>[
                  OutlinedButton.icon(
                    onPressed: (_deploying || selectedIphoneCount == 0)
                        ? null
                        : _runTerminalForSelected,
                    icon: const Icon(Icons.terminal_rounded, size: 18),
                    label: Text('Terminal 재설치 ($selectedIphoneCount)'),
                  ),
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    onPressed: selectedIphoneCount == 0
                        ? null
                        : _copyTerminalForSelected,
                    icon: const Icon(Icons.content_copy_rounded, size: 18),
                    label: Text('터미널 명령 복사 ($selectedIphoneCount)'),
                  ),
                  const SizedBox(height: 8),
                ],
                if (_installedIphoneUpdates(svc).isNotEmpty) ...<Widget>[
                  OutlinedButton.icon(
                    onPressed: _deploying
                        ? null
                        : _updateAllInstalledIphoneApps,
                    icon: const Icon(Icons.system_update_alt_rounded),
                    label: Text(
                      '설치된 iPhone 앱 모두 업데이트 (${_installedIphoneUpdates(svc).length})',
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                FilledButton.icon(
                  onPressed: (_deploying || selectedCount == 0)
                      ? null
                      : _runQueue,
                  icon: _deploying
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.play_arrow_rounded),
                  label: Text(
                    _deploying ? '대기열 실행 중…' : '선택 항목 빌드·배포 ($selectedCount)',
                  ),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (windowMode) {
      return ColoredBox(color: surface, child: panel);
    }
    return panel;
  }
}

IconData _platformIcon(DeployPlatform p) {
  switch (p) {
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

Color _platformSectionColor(DeployPlatform p) {
  switch (p) {
    case DeployPlatform.iphone:
      return Colors.teal.shade50;
    case DeployPlatform.mac:
      return Colors.blueGrey.shade50;
    case DeployPlatform.android:
      return Colors.green.shade50;
    case DeployPlatform.website:
      return Colors.deepPurple.shade50;
  }
}

Color _platformSectionBorder(DeployPlatform p) {
  switch (p) {
    case DeployPlatform.iphone:
      return Colors.teal.shade200;
    case DeployPlatform.mac:
      return Colors.blueGrey.shade200;
    case DeployPlatform.android:
      return Colors.green.shade200;
    case DeployPlatform.website:
      return Colors.deepPurple.shade200;
  }
}

/// Section divider when backlog shows all platforms at once.
class _DeployBacklogSectionHeader extends StatelessWidget {
  const _DeployBacklogSectionHeader({
    required this.platform,
    required this.count,
  });

  final DeployPlatform platform;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 6),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: _platformSectionColor(platform),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _platformSectionBorder(platform)),
        ),
        child: Row(
          children: <Widget>[
            Icon(_platformIcon(platform), size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '${platform.labelKo} · $count개',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                    ),
                  ),
                  Text(
                    platform.installTargetKo,
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.grey.shade800,
                      height: 1.25,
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

class _PlatformCountsRow extends StatelessWidget {
  const _PlatformCountsRow({required this.svc});

  final DeployBacklogService svc;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: DeployPlatform.values.map((DeployPlatform p) {
        final int n = svc.countForPlatform(p);
        final int all = svc.allCountForPlatform(p);
        return Chip(
          avatar: Icon(_platformIcon(p), size: 16),
          label: Text(
            '${p.labelKo} · 필요 $n / 전체 $all',
            style: const TextStyle(fontSize: 11),
          ),
          backgroundColor: n > 0 ? Colors.orange.shade50 : Colors.grey.shade100,
        );
      }).toList(),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.entry,
    required this.liveIphoneDeviceId,
    required this.onPersistSelection,
    required this.onChanged,
    required this.onTerminalReinstall,
    required this.onCopyTerminal,
  });

  final DeployBacklogEntry entry;
  final String? liveIphoneDeviceId;
  final Future<void> Function(DeployBacklogEntry e, bool selected)
  onPersistSelection;
  final VoidCallback onChanged;
  final VoidCallback onTerminalReinstall;
  final VoidCallback onCopyTerminal;

  @override
  Widget build(BuildContext context) {
    final Color border = entry.upToDate
        ? Colors.grey.shade300
        : Colors.orange.shade200;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        side: BorderSide(color: border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Checkbox(
                  value: entry.selected,
                  onChanged: entry.excluded
                      ? null
                      : (bool? v) {
                          unawaited(onPersistSelection(entry, v ?? false));
                          onChanged();
                        },
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        entry.displayTitle,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                        ),
                      ),
                      Row(
                        children: <Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.indigo.shade50,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              entry.platform.labelKo,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Colors.indigo.shade900,
                              ),
                            ),
                          ),
                          if (entry.changeBadgeKo != null) ...<Widget>[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: entry.isNew
                                    ? Colors.purple.shade50
                                    : Colors.orange.shade50,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                entry.changeBadgeKo!,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: entry.isNew
                                      ? Colors.purple.shade900
                                      : Colors.orange.shade900,
                                ),
                              ),
                            ),
                          ],
                          if (entry.upToDate) ...<Widget>[
                            const SizedBox(width: 6),
                            Text(
                              '최신',
                              style: TextStyle(
                                fontSize: 10,
                                color: Colors.green.shade700,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: entry.excluded ? '자동 목록에 다시 포함' : '자동 목록에서 제외',
                  onPressed: () async {
                    final bool next = !entry.excluded;
                    if (next) {
                      await DeployTrackStore.instance.setBacklogSelected(
                        projectRoot: entry.projectRoot,
                        platform: entry.platform,
                        selected: false,
                      );
                    }
                    await DeployTrackStore.instance.setExcluded(
                      projectRoot: entry.projectRoot,
                      platform: entry.platform,
                      excluded: next,
                    );
                    DeployBacklogService.instance.applyEntryTrackPatch(
                      projectRoot: entry.projectRoot,
                      platform: entry.platform,
                      excluded: next,
                      selected: next ? false : null,
                    );
                    onChanged();
                  },
                  icon: Icon(
                    entry.excluded
                        ? Icons.visibility_rounded
                        : Icons.visibility_off_rounded,
                    size: 20,
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 48),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _PathRow(path: entry.projectRoot),
                  if (entry.bundleId != null && entry.bundleId!.isNotEmpty)
                    _VersionRow(label: '번들 ID', value: entry.bundleId!),
                  _VersionRow(
                    label: '소스(현재)',
                    value: entry.localVersion,
                    highlight: true,
                  ),
                  if (entry.lastDeployedVersion != null)
                    _VersionRow(
                      label: '마지막 배포',
                      value: entry.lastDeployedVersion!,
                    ),
                  if (entry.deviceVersion != null)
                    _VersionRow(
                      label: entry.platform == DeployPlatform.android
                          ? 'APK/기기'
                          : entry.platform == DeployPlatform.website
                          ? 'dev 명령'
                          : '기기에 설치됨',
                      value: entry.deviceVersion!,
                    ),
                  Text(
                    entry.reasonsKo,
                    style: TextStyle(
                      fontSize: 11,
                      color: entry.upToDate
                          ? Colors.grey.shade600
                          : Colors.orange.shade900,
                      height: 1.3,
                    ),
                  ),
                  _IconAuditRow(entry: entry),
                  if (entry.platform == DeployPlatform.iphone) ...<Widget>[
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        FilterChip(
                          label: const Text('덮어쓰기'),
                          selected: !entry.installAsSeparateApp,
                          onSelected: (bool _) async {
                            entry.installAsSeparateApp = false;
                            entry.siblingBundleSuffix = null;
                            await DeployTrackStore.instance.setInstallMode(
                              projectRoot: entry.projectRoot,
                              platform: entry.platform,
                              separateApp: false,
                            );
                            onChanged();
                          },
                        ),
                        const SizedBox(width: 6),
                        FilterChip(
                          label: const Text('별도 앱'),
                          selected: entry.installAsSeparateApp,
                          onSelected: (bool v) async {
                            if (!v) return;
                            final String? bundle =
                                await readFlutterIosRunnerBundleId(
                                  entry.projectRoot,
                                );
                            if (bundle == null) return;
                            final String suffix =
                                await SiblingInstallPrefs.suffixForProject(
                                  projectRoot: entry.projectRoot,
                                  baseBundleId: bundle,
                                );
                            entry.installAsSeparateApp = true;
                            entry.siblingBundleSuffix = suffix;
                            await DeployTrackStore.instance.setInstallMode(
                              projectRoot: entry.projectRoot,
                              platform: entry.platform,
                              separateApp: true,
                              siblingSuffix: suffix,
                            );
                            onChanged();
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        OutlinedButton.icon(
                          onPressed: onTerminalReinstall,
                          icon: const Icon(Icons.terminal_rounded, size: 16),
                          label: Text(
                            entry.installAsSeparateApp
                                ? 'Terminal (별도 앱)'
                                : 'Terminal 재설치',
                          ),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: onCopyTerminal,
                          icon: const Icon(
                            Icons.content_copy_rounded,
                            size: 16,
                          ),
                          label: const Text('명령 복사'),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                          ),
                        ),
                        if (liveIphoneDeviceId == null)
                          Text(
                            'USB 미선택 → 직전 iPhone UUID',
                            style: TextStyle(
                              fontSize: 10,
                              color: Colors.grey.shade700,
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Icon audit badge + "지금 만들기" action for one backlog row (2026-08-13).
/// 아직 「아이콘 전체 점검」이 안 돌았으면(캐시에 결과 없음) 아무것도 안
/// 보여준다 — 실시간 강제 실행 없음.
class _IconAuditRow extends StatefulWidget {
  const _IconAuditRow({required this.entry});
  final DeployBacklogEntry entry;

  @override
  State<_IconAuditRow> createState() => _IconAuditRowState();
}

class _IconAuditRowState extends State<_IconAuditRow> {
  bool _working = false;

  Future<void> _generate() async {
    setState(() => _working = true);
    final String? error = await AppIconAuditService.instance
        .generatePlaceholder(
          projectRoot: widget.entry.projectRoot,
          appName: widget.entry.productName.isNotEmpty
              ? widget.entry.productName
              : widget.entry.folderName,
        );
    if (!mounted) return;
    setState(() => _working = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(error ?? '자리표시자 아이콘 생성됨 — 실제 디자인 아이콘으로 교체 필요'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppIconAuditResult? r = AppIconAuditService.instance.resultFor(
      widget.entry.projectRoot,
    );
    if (r == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: r.ok ? Colors.green.shade50 : Colors.red.shade50,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              r.ok ? '🖼️ 아이콘 정상' : '⚠️ 아이콘 없음',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: r.ok ? Colors.green.shade900 : Colors.red.shade900,
              ),
            ),
          ),
          if (!r.ok && r.problems.isNotEmpty)
            Text(
              r.problems.join(' · '),
              style: TextStyle(fontSize: 10, color: Colors.red.shade700),
            ),
          if (!r.ok)
            _working
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      minimumSize: const Size(0, 24),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: _generate,
                    child: const Text(
                      '자리표시자 지금 만들기',
                      style: TextStyle(fontSize: 10),
                    ),
                  ),
          if (r.placeholderGenerated)
            Text(
              '자리표시자 생성됨 — 실제 디자인 아이콘 교체 필요',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: Colors.purple.shade800,
              ),
            ),
        ],
      ),
    );
  }
}

class _PathRow extends StatelessWidget {
  const _PathRow({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: SelectableText(
              path,
              style: TextStyle(
                fontSize: 10,
                height: 1.3,
                fontFamily: 'Menlo',
                color: Colors.grey.shade800,
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            tooltip: '경로 복사',
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: path));
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  behavior: SnackBarBehavior.floating,
                  duration: Duration(seconds: 2),
                  content: Text('프로젝트 경로를 복사했어요.'),
                ),
              );
            },
            icon: Icon(
              Icons.copy_rounded,
              size: 16,
              color: Colors.grey.shade700,
            ),
          ),
        ],
      ),
    );
  }
}

class _VersionRow extends StatelessWidget {
  const _VersionRow({
    required this.label,
    required this.value,
    this.highlight = false,
  });

  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 88,
            child: Text(
              label,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontFamily: 'Menlo',
                fontSize: 11,
                fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
