import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'deploy_backlog_project_icon.dart';
import 'deploy_track_store.dart';
import 'duplicate_project_groups.dart';
import 'ios_sender_share_sheet.dart';
import 'models.dart';
import 'platform_delivery_panel.dart';
import 'project_display_name.dart';
import 'project_search_aliases.dart';
import 'shared_search_query.dart';
import 'project_platform_flags.dart';

/// Full project list for the **iPhone** tab — same [FlutterProject] rows the
/// Mac tab is built from, with per-row **build to connected phone** actions.
class IphoneScannedProjectsPanel extends StatefulWidget {
  const IphoneScannedProjectsPanel({
    super.key,
    required this.deviceConnected,
    required this.phoneAppCount,
    required this.projects,
    required this.scanning,
    required this.busyRoots,
    required this.onRescan,
    required this.onFlutterBuildToPhone,
    required this.onRevealFinder,
    required this.onOpenEditor,
  });

  final bool deviceConnected;
  final int phoneAppCount;
  final List<FlutterProject> projects;
  final bool scanning;
  final Set<String> busyRoots;
  final VoidCallback onRescan;
  final Future<void> Function(String projectRoot) onFlutterBuildToPhone;
  final void Function(String path) onRevealFinder;
  final void Function(String path) onOpenEditor;

  @override
  State<IphoneScannedProjectsPanel> createState() =>
      _IphoneScannedProjectsPanelState();
}

/// `Text` with `maxLines`/`ellipsis` truncates from the **end** of the
/// string. Two projects sharing a long common prefix (e.g. duplicate
/// `Foo` / `Foo 2` copies of the same app under the same parent folder)
/// then render as visually identical rows — the one differing path
/// segment falls past the truncation point. Keeping only the last few
/// segments puts the differentiator right after the leading `…/`, so it
/// survives truncation instead of being the first thing cut.
String _shortenPathForDisambiguation(String rootPath, {int keepSegments = 3}) {
  final List<String> parts =
      rootPath.split('/').where((String s) => s.isNotEmpty).toList();
  if (parts.length <= keepSegments) return rootPath;
  return '…/${parts.sublist(parts.length - keepSegments).join('/')}';
}

class _IphoneScannedProjectsPanelState extends State<IphoneScannedProjectsPanel> {
  final TextEditingController _q = TextEditingController();
  VoidCallback? _unbindSearch;

  /// Duplicate-group keys the user chose to expand (reveal the hidden
  /// stale copies inline) via the "중복 N개" badge on the primary card.
  final Set<String> _expandedDuplicateKeys = <String>{};

  @override
  void initState() {
    super.initState();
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
    super.dispose();
  }

  List<FlutterProject> _filtered() {
    final String needle = _q.text.trim().toLowerCase();
    final List<FlutterProject> list = List<FlutterProject>.from(widget.projects);
    list.sort(
      (FlutterProject a, FlutterProject b) =>
          a.productName.toLowerCase().compareTo(b.productName.toLowerCase()),
    );

    // Collapse stale-copy duplicates to just the (auto-judged) most recent
    // one, unless the user tapped that card's "중복 N개" badge to expand it.
    final List<DuplicateProjectGroup> groups =
        groupDuplicateProjects(widget.projects);
    final Map<String, DuplicateProjectGroup> groupByDuplicateRoot =
        <String, DuplicateProjectGroup>{};
    for (final DuplicateProjectGroup g in groups) {
      for (final FlutterProject d in g.duplicates) {
        groupByDuplicateRoot[d.rootPath] = g;
      }
    }
    final List<FlutterProject> collapsed = list.where((FlutterProject p) {
      final DuplicateProjectGroup? g = groupByDuplicateRoot[p.rootPath];
      if (g == null) return true;
      return _expandedDuplicateKeys.contains(duplicateGroupKey(g.primary));
    }).toList();

    if (needle.isEmpty) return collapsed;
    return collapsed.where((FlutterProject p) {
      return matchesProjectSearch(needle, <String>[
        p.productName,
        p.packageName,
        p.rootPath,
        p.folderName,
      ]);
    }).toList();
  }

  NameCollisionGroup? _nameCollisionFor(FlutterProject p) {
    for (final NameCollisionGroup g in groupNameCollisions(widget.projects)) {
      if (g.members.any((FlutterProject m) => m.rootPath == p.rootPath)) {
        return g;
      }
    }
    return null;
  }

  DuplicateProjectGroup? _duplicateGroupFor(FlutterProject p) {
    for (final DuplicateProjectGroup g in groupDuplicateProjects(widget.projects)) {
      if (g.primary.rootPath == p.rootPath) return g;
    }
    return null;
  }

  /// Non-null when [p] is a stale copy (not the auto-judged primary) —
  /// used to add a "삭제" advanced action only on those rows.
  bool _isStaleDuplicate(FlutterProject p) {
    for (final DuplicateProjectGroup g in groupDuplicateProjects(widget.projects)) {
      if (g.duplicates.any((FlutterProject d) => d.rootPath == p.rootPath)) {
        return true;
      }
    }
    return false;
  }

  Future<void> _confirmDeleteDuplicate(FlutterProject dup) async {
    bool acknowledged = false;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setDialogState) => AlertDialog(
          title: const Text('중복 폴더 삭제'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                '이건 캐시가 아니라 **소스 코드 폴더**예요. 삭제하면 복구할 '
                '방법이 없습니다.',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(dup.rootPath, style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Checkbox(
                    value: acknowledged,
                    onChanged: (bool? v) =>
                        setDialogState(() => acknowledged = v ?? false),
                  ),
                  const Expanded(
                    child: Text('이 폴더가 필요 없다는 걸 확인했어요.'),
                  ),
                ],
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed:
                  acknowledged ? () => Navigator.of(ctx).pop(true) : null,
              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
              child: const Text('삭제'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await Directory(dup.rootPath).delete(recursive: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('삭제 완료: ${dup.rootPath}')),
      );
      widget.onRescan();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('✗ 삭제 실패: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<FlutterProject> rows = _filtered();
    return Card(
      elevation: 0,
      color: Colors.teal.shade50,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.teal.shade100),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(Icons.folder_copy_rounded,
                    color: Colors.teal.shade800, size: 26),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        widget.scanning
                            ? '맥 프로젝트 스캔 중…'
                            : '맥에서 읽은 프로젝트 ${widget.projects.length}개',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: Colors.teal.shade900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Mac 탭과 같은 데이터예요. **보내기**(TestFlight 등)와 '
                        '**내 기기**(USB 빌드·설치)로 나눠 보여요. '
                        '위쪽 "폰에 깔린 앱" 줄은 USB로 읽은 설치 목록 '
                        '(${widget.phoneAppCount}개)이라 숫자가 달라도 정상입니다.',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.35,
                          color: Colors.grey.shade800,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '다시 스캔',
                  onPressed: widget.scanning ? null : widget.onRescan,
                  icon: widget.scanning
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.teal.shade700,
                          ),
                        )
                      : Icon(Icons.refresh_rounded, color: Colors.teal.shade800),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _q,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                isDense: true,
                hintText: '이름·경로로 검색…',
                prefixIcon: const Icon(Icons.search_rounded, size: 22),
                suffixIcon: _q.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear_rounded),
                        onPressed: () {
                          _q.clear();
                          setState(() {});
                        },
                      ),
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 10),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  widget.projects.isEmpty
                      ? '아직 프로젝트가 없어요. 위로 폴더를 드롭하거나 Mac 탭에서 소스 루트를 추가한 뒤 '
                          '「다시 스캔」을 눌러 주세요.'
                      : '검색과 일치하는 프로젝트가 없어요.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey.shade700, height: 1.35),
                ),
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: rows.length,
                separatorBuilder: (BuildContext _, int i) =>
                    const SizedBox(height: 6),
                itemBuilder: (BuildContext _, int i) {
                  final FlutterProject p = rows[i];
                  final bool flutter = p.kind == ProjectKind.flutter;
                  final bool busy = widget.busyRoots.contains(p.rootPath);
                  final bool canBuild = widget.deviceConnected &&
                      flutter &&
                      !busy &&
                      !widget.scanning;
                  return Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          DeployBacklogProjectIcon(
                            projectRoot: p.rootPath,
                            platform: DeployPlatform.iphone,
                            size: 32,
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: _kindChipBg(p.kind),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              p.kind.label,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: _kindChipFg(p.kind),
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
                                    projectRoot: p.rootPath,
                                    recentMacAppPath: p.recentMacAppPath,
                                  ),
                                  builder: (
                                    BuildContext context,
                                    AsyncSnapshot<String> snap,
                                  ) {
                                    return Text(
                                      snap.data ?? p.productName,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 14,
                                      ),
                                    );
                                  },
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _shortenPathForDisambiguation(p.rootPath),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.grey.shade700,
                                    height: 1.25,
                                  ),
                                ),
                                if (!flutter)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      'iPhone 자동 빌드는 Flutter 프로젝트만 지원해요.',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.orange.shade800,
                                      ),
                                    ),
                                  ),
                                Builder(
                                  builder: (BuildContext _) {
                                    final NameCollisionGroup? nc =
                                        _nameCollisionFor(p);
                                    if (nc == null) return const SizedBox.shrink();
                                    final bool isStale = nc.likelyStale.any(
                                      (FlutterProject m) =>
                                          m.rootPath == p.rootPath,
                                    );
                                    // Always-on warning; these same-name projects may not share source.
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isStale
                                              ? Colors.red.shade50
                                              : Colors.orange.shade50,
                                          border: Border.all(
                                            color: isStale
                                                ? Colors.red.shade200
                                                : Colors.orange.shade200,
                                          ),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          isStale
                                              ? '⚠️ 같은 이름의 다른 프로젝트 있음 · 이 폴더가 구버전일 수 있음'
                                              : '⚠️ 같은 이름의 다른 프로젝트 ${nc.members.length - 1}개 더 있음 · 이 폴더가 최신',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: isStale
                                                ? Colors.red.shade900
                                                : Colors.orange.shade900,
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                Builder(
                                  builder: (BuildContext _) {
                                    final DuplicateProjectGroup? g =
                                        _duplicateGroupFor(p);
                                    if (g == null) return const SizedBox.shrink();
                                    final String key =
                                        duplicateGroupKey(g.primary);
                                    final bool expanded =
                                        _expandedDuplicateKeys.contains(key);
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(6),
                                        onTap: () => setState(() {
                                          if (expanded) {
                                            _expandedDuplicateKeys.remove(key);
                                          } else {
                                            _expandedDuplicateKeys.add(key);
                                          }
                                        }),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.amber.shade100,
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            expanded
                                                ? '중복 ${g.duplicates.length}개 접기'
                                                : '중복 ${g.duplicates.length}개 발견 · 이 폴더가 최신본 · 정리하기',
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.amber.shade900,
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                          SizedBox(
                            width: 200,
                            child: flutter
                                ? FutureBuilder<ProjectPlatformFlags>(
                                    future: ProjectPlatformFlags.probe(
                                      p.rootPath,
                                    ),
                                    builder: (
                                      BuildContext context,
                                      AsyncSnapshot<ProjectPlatformFlags> snap,
                                    ) {
                                      final bool hasIos =
                                          snap.data?.hasIos ?? true;
                                      if (!hasIos) {
                                        return Text(
                                          'ios/ 없음',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: Colors.orange.shade800,
                                          ),
                                        );
                                      }
                                      return PlatformDeliveryPanel(
                                        busy: busy,
                                        hasIos: true,
                                        hasAndroid: false,
                                        iosMyDeviceEnabled: canBuild,
                                        iosDeviceHint: widget.deviceConnected
                                            ? 'USB · 빌드'
                                            : '폰 연결 필요',
                                        onIosSend: () => unawaited(
                                          showIosSenderShareSheet(
                                            context,
                                            projectPath: p.rootPath,
                                            bundleIds: p.iosBundleIds,
                                          ),
                                        ),
                                        onIosMyDevice: () => unawaited(
                                          widget.onFlutterBuildToPhone(
                                            p.rootPath,
                                          ),
                                        ),
                                        advancedActions:
                                            <PlatformDeliveryAdvancedAction>[
                                          PlatformDeliveryAdvancedAction(
                                            label: 'Finder',
                                            icon: Icons.folder_open_rounded,
                                            onPressed: () => widget
                                                .onRevealFinder(p.rootPath),
                                          ),
                                          PlatformDeliveryAdvancedAction(
                                            label: '에디터',
                                            icon: Icons.code_rounded,
                                            onPressed: () => widget
                                                .onOpenEditor(p.rootPath),
                                          ),
                                          if (_isStaleDuplicate(p))
                                            PlatformDeliveryAdvancedAction(
                                              label: '중복 삭제',
                                              icon: Icons.delete_forever_rounded,
                                              onPressed: () => unawaited(
                                                _confirmDeleteDuplicate(p),
                                              ),
                                            ),
                                        ],
                                      );
                                    },
                                  )
                                : Text(
                                    'Flutter만 자동 빌드',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.grey.shade600,
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  static Color _kindChipBg(ProjectKind k) {
    switch (k) {
      case ProjectKind.flutter:
        return Colors.teal.shade100;
      case ProjectKind.swiftPm:
        return Colors.orange.shade100;
      case ProjectKind.xcode:
      case ProjectKind.xcworkspace:
        return Colors.blue.shade100;
      case ProjectKind.unknown:
        return Colors.grey.shade200;
    }
  }

  static Color _kindChipFg(ProjectKind k) {
    switch (k) {
      case ProjectKind.flutter:
        return Colors.teal.shade900;
      case ProjectKind.swiftPm:
        return Colors.orange.shade900;
      case ProjectKind.xcode:
      case ProjectKind.xcworkspace:
        return Colors.blue.shade900;
      case ProjectKind.unknown:
        return Colors.grey.shade800;
    }
  }
}
