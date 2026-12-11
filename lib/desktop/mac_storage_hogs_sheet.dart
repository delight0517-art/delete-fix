import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'mac_disk_space_recovery.dart';
import 'mac_storage_hogs.dart';
import 'storage_hog_prefs.dart';

/// Lets job failure actions open [showMacStorageHogsSheet] without a [Job] context.
class MacStorageHogsSheetHost {
  MacStorageHogsSheetHost._();

  static void Function()? openFromAnywhere;

  static void register(void Function() open) {
    openFromAnywhere = open;
  }

  static void unregister() {
    openFromAnywhere = null;
  }

  static void tryOpen() {
    openFromAnywhere?.call();
  }
}

/// Lists large / stale developer caches and optional idle Mac apps.
Future<void> showMacStorageHogsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext ctx) => const MacStorageHogsSheet(),
  );
}

class MacStorageHogsSheet extends StatefulWidget {
  const MacStorageHogsSheet({super.key});

  @override
  State<MacStorageHogsSheet> createState() => _MacStorageHogsSheetState();
}

class _MacStorageHogsSheetState extends State<MacStorageHogsSheet> {
  List<StorageHogItem> _items = const <StorageHogItem>[];
  MacDiskSpaceSnapshot? _mac;
  bool _loading = true;
  bool _autoClean = false;
  int _afterDays = 10;
  final Set<String> _selected = <String>{};

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    _rescan();
  }

  Future<void> _loadPrefs() async {
    final bool auto = await StorageHogPrefs.getAutoCleanStaleDeveloperCaches();
    final int days = await StorageHogPrefs.getAutoCleanAfterDays();
    if (!mounted) return;
    setState(() {
      _autoClean = auto;
      _afterDays = days;
    });
  }

  Future<void> _rescan() async {
    setState(() => _loading = true);
    final MacDiskSpaceSnapshot? mac =
        await MacDiskSpaceRecovery.queryHomeVolume();
    final List<StorageHogItem> items = await MacStorageHogs.scan(
      staleAfterDays: _afterDays,
    );
    if (!mounted) return;
    setState(() {
      _mac = mac;
      _items = items;
      _loading = false;
      _selected
        ..clear()
        ..addAll(
          items
              .where(
                (StorageHogItem i) =>
                    i.canAutoDelete && i.isStale(_afterDays),
              )
              .map((StorageHogItem i) => i.path),
        );
    });
  }

  int get _selectedBytes {
    int sum = 0;
    for (final StorageHogItem i in _items) {
      if (_selected.contains(i.path)) sum += i.bytes;
    }
    return sum;
  }

  Future<void> _deleteSelected() async {
    final List<StorageHogItem> targets = _items
        .where((StorageHogItem i) => _selected.contains(i.path))
        .toList();
    if (targets.isEmpty) return;

    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('선택 항목 삭제'),
        content: Text(
          '${targets.length}개 항목을 삭제합니다 '
          '(약 ${MacDiskSpaceRecovery.formatBytesKo(_selectedBytes)}).\n\n'
          'Mac 앱(.app)은 목록에만 표시되며, 자동 삭제되지 않습니다.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    for (final StorageHogItem item in targets) {
      await MacStorageHogs.deleteOne(
        item,
        log: (_) {},
      );
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('삭제 완료 — 다시 검사합니다')),
    );
    await _rescan();
  }

  Future<void> _cleanStaleAuto() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('$_afterDays일 이상 안 쓴 개발 캐시 정리'),
        content: const Text(
          'DerivedData 폴더·프로젝트 build/·Delete Fix 미러·Flutter 임시만 '
          '지웁니다. /Applications 의 Mac 앱은 건드리지 않습니다.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('정리'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    final List<String> lines = <String>[];
    await MacStorageHogs.cleanStaleDeveloperItems(
      olderThanDays: _afterDays,
      log: lines.add,
    );
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('정리 결과'),
        content: SingleChildScrollView(
          child: Text(lines.join('\n')),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('닫기'),
          ),
        ],
      ),
    );
    await _rescan();
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      maxChildSize: 0.92,
      initialChildSize: 0.85,
      minChildSize: 0.45,
      builder: (BuildContext _, ScrollController scroll) {
        return Material(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          color: const Color(0xFFF8FAFC),
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: <Widget>[
                    const Expanded(
                      child: Text(
                        '용량 큰 항목',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '다시 검사',
                      onPressed: _loading ? null : _rescan,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              if (_mac != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    'Mac 여유 ${MacDiskSpaceRecovery.formatBytesKo(_mac!.availableBytes)}'
                    ' — 디스크가 부족하면 아래 항목을 비우세요.',
                    style: TextStyle(
                      fontSize: 13,
                      color: Colors.grey.shade800,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('자동 정리 (재설치·빌드 전)'),
                  subtitle: Text(
                    '$_afterDays일 이상 안 쓴 개발 캐시만 자동 삭제 · Mac 앱은 제외',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                  ),
                  value: _autoClean,
                  onChanged: (bool v) async {
                    await StorageHogPrefs.setAutoCleanStaleDeveloperCaches(v);
                    setState(() => _autoClean = v);
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: <Widget>[
                    const Text('기준 일수'),
                    const SizedBox(width: 12),
                    DropdownButton<int>(
                      value: _afterDays,
                      items: <int>[3, 7, 10, 14, 30]
                          .map(
                            (int d) => DropdownMenuItem<int>(
                              value: d,
                              child: Text('$d일'),
                            ),
                          )
                          .toList(),
                      onChanged: _loading
                          ? null
                          : (int? d) async {
                              if (d == null) return;
                              await StorageHogPrefs.setAutoCleanAfterDays(d);
                              setState(() => _afterDays = d);
                              await _rescan();
                            },
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _loading ? null : _cleanStaleAuto,
                      icon: const Icon(Icons.cleaning_services_outlined),
                      label: Text('$_afterDays일+ 정리'),
                    ),
                  ],
                ),
              ),
              if (_selected.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '선택 ${MacDiskSpaceRecovery.formatBytesKo(_selectedBytes)}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      FilledButton(
                        onPressed: _deleteSelected,
                        child: const Text('선택 삭제'),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _items.isEmpty
                        ? Center(
                            child: Text(
                              '큰 항목이 없거나 아직 Mac 앱 스캔이 안 됐어요.\n'
                              'Mac 탭에서 앱 스캔 후 다시 열어 보세요.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.grey.shade700),
                            ),
                          )
                        : ListView.builder(
                            controller: scroll,
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                            itemCount: _items.length,
                            itemBuilder: (BuildContext context, int index) {
                              final StorageHogItem item = _items[index];
                              final bool stale = item.isStale(_afterDays);
                              final bool selected =
                                  _selected.contains(item.path);
                              return Card(
                                margin: const EdgeInsets.only(bottom: 8),
                                child: ListTile(
                                  leading: Checkbox(
                                    value: selected,
                                    onChanged: item.isRunning
                                        ? null
                                        : (bool? v) {
                                            setState(() {
                                              if (v == true) {
                                                _selected.add(item.path);
                                              } else {
                                                _selected.remove(item.path);
                                              }
                                            });
                                          },
                                  ),
                                  title: Text(
                                    item.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    '${item.kind.label} · '
                                    '${MacDiskSpaceRecovery.formatBytesKo(item.bytes)}'
                                    '${stale ? ' · ${item.idleDays ?? "?"}일 전' : ''}'
                                    '${item.isRunning ? ' · 실행 중' : ''}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: PopupMenuButton<String>(
                                    onSelected: (String action) async {
                                      if (action == 'finder') {
                                        await Process.run(
                                          'open',
                                          <String>['-R', item.path],
                                        );
                                      } else if (action == 'copy') {
                                        await Clipboard.setData(
                                          ClipboardData(text: item.path),
                                        );
                                      } else if (action == 'delete') {
                                        await MacStorageHogs.deleteOne(
                                          item,
                                          log: (_) {},
                                        );
                                        await _rescan();
                                      }
                                    },
                                    itemBuilder: (BuildContext _) =>
                                        <PopupMenuEntry<String>>[
                                      const PopupMenuItem<String>(
                                        value: 'finder',
                                        child: Text('Finder에서 보기'),
                                      ),
                                      const PopupMenuItem<String>(
                                        value: 'copy',
                                        child: Text('경로 복사'),
                                      ),
                                      if (!item.isRunning)
                                        const PopupMenuItem<String>(
                                          value: 'delete',
                                          child: Text('삭제'),
                                        ),
                                    ],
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
}
