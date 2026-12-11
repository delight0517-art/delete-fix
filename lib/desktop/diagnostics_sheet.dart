import 'package:flutter/material.dart';

import 'jobs.dart';
import 'mac_disk_space_recovery.dart';
import 'phone_diagnostics.dart';

/// Big, child-friendly status panel: phone health + what Delete Fix itself
/// is doing right now. Auto-refreshes via [PhoneDiagnosticsService].
class DiagnosticsSheet extends StatefulWidget {
  const DiagnosticsSheet({super.key, required this.service});

  final PhoneDiagnosticsService service;

  @override
  State<DiagnosticsSheet> createState() => _DiagnosticsSheetState();
}

class _DiagnosticsSheetState extends State<DiagnosticsSheet> {
  @override
  void initState() {
    super.initState();
    widget.service.addListener(_onUpdate);
    JobController.instance.addListener(_onUpdate);
  }

  @override
  void dispose() {
    widget.service.removeListener(_onUpdate);
    JobController.instance.removeListener(_onUpdate);
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final snap = widget.service.last ?? DiagnosticsSnapshot.empty();
    return DraggableScrollableSheet(
      expand: false,
      maxChildSize: 0.95,
      initialChildSize: 0.85,
      minChildSize: 0.5,
      builder: (BuildContext _, ScrollController scroll) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFFF4FAFF),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: <Widget>[
              _Header(
                isPolling: widget.service.isPolling,
                takenAt: snap.takenAt,
                onRefresh: () => widget.service.refreshOnce(),
                onClose: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: ListView(
                  controller: scroll,
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  children: <Widget>[
                    _DeviceCard(snap: snap),
                    const SizedBox(height: 14),
                    _StorageOverviewCard(snap: snap),
                    const SizedBox(height: 14),
                    _GridStats(snap: snap),
                    const SizedBox(height: 14),
                    _NowDoingCard(),
                    const SizedBox(height: 14),
                    _ProcessesCard(snap: snap),
                    const SizedBox(height: 14),
                    _CommandsCard(snap: snap),
                    if (snap.errors.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 14),
                      _SoftErrorsCard(errors: snap.errors),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.isPolling,
    required this.takenAt,
    required this.onRefresh,
    required this.onClose,
  });
  final bool isPolling;
  final DateTime takenAt;
  final VoidCallback onRefresh;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final hh = takenAt.hour.toString().padLeft(2, '0');
    final mm = takenAt.minute.toString().padLeft(2, '0');
    final ss = takenAt.second.toString().padLeft(2, '0');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
      child: Row(
        children: <Widget>[
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: Colors.lightBlue.shade100,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(Icons.monitor_heart_rounded,
                size: 28, color: Colors.lightBlue.shade800),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  '폰 상태 한눈에 보기',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  '마지막 확인: $hh:$mm:$ss · ${isPolling ? "5초마다 자동 새로고침" : "수동"}',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey.shade700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '지금 새로고침',
            onPressed: onRefresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: '닫기',
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}

class _DeviceCard extends StatelessWidget {
  const _DeviceCard({required this.snap});
  final DiagnosticsSnapshot snap;

  @override
  Widget build(BuildContext context) {
    return _RoundedCard(
      child: Row(
        children: <Widget>[
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: Colors.lightBlue.shade100,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(Icons.phone_iphone_rounded,
                size: 38, color: Colors.lightBlue.shade800),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  snap.deviceName ?? '폰 이름 모름',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${snap.modelName ?? "모델 모름"}'
                  ' · iOS ${snap.osVersion ?? "?"}',
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.grey.shade700,
                    fontWeight: FontWeight.w600,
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

/// Mac free space + iPhone capacity / dev apps (live refresh on open).
class _StorageOverviewCard extends StatefulWidget {
  const _StorageOverviewCard({required this.snap});
  final DiagnosticsSnapshot snap;

  @override
  State<_StorageOverviewCard> createState() => _StorageOverviewCardState();
}

class _StorageOverviewCardState extends State<_StorageOverviewCard> {
  MacDiskSpaceSnapshot? _mac;
  List<MacStorageInventoryItem> _macCaches = const <MacStorageInventoryItem>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final MacDiskSpaceSnapshot? mac = await MacDiskSpaceRecovery.queryHomeVolume();
    final List<MacStorageInventoryItem> caches =
        await MacDiskSpaceRecovery.scanDeveloperCacheSizes();
    if (!mounted) return;
    setState(() {
      _mac = mac;
      _macCaches = caches;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final DiagnosticsSnapshot snap = widget.snap;
    return _RoundedCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.sd_storage_rounded,
                  color: Colors.orange.shade800, size: 24),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  '저장 공간',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
              if (_loading)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (_mac != null) ...<Widget>[
            Text(
              'Mac 여유: ${MacDiskSpaceRecovery.formatBytesKo(_mac!.availableBytes)}'
              ' / ${MacDiskSpaceRecovery.formatBytesKo(_mac!.totalBytes)}',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: _mac!.totalBytes > 0
                    ? (_mac!.usedBytes / _mac!.totalBytes).clamp(0.0, 1.0)
                    : null,
                minHeight: 8,
                backgroundColor: Colors.grey.shade200,
                color: _mac!.availableBytes <
                        MacDiskSpaceRecovery.minimumBytesForIosBuild
                    ? Colors.red.shade400
                    : Colors.lightBlue.shade400,
              ),
            ),
          ],
          if (_macCaches.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              'Mac 개발 캐시 (지워도 재빌드로 복구)',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Colors.grey.shade700,
              ),
            ),
            const SizedBox(height: 6),
            for (final MacStorageInventoryItem item in _macCaches.take(4))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '· ${item.label}: '
                  '${MacDiskSpaceRecovery.formatBytesKo(item.bytes)}',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
          ],
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 12),
          if (snap.totalStorageBytes != null)
            Text(
              'iPhone 내장: '
              '${MacDiskSpaceRecovery.formatBytesKo(snap.totalStorageBytes!)}',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            )
          else
            const Text(
              'iPhone 용량: 조회 중이거나 연결 필요',
              style: TextStyle(fontSize: 14),
            ),
          const SizedBox(height: 6),
          Text(
            '남은 용량·앱별 크기는 폰에서만 정확합니다 → '
            '설정 → 일반 → iPhone 저장 공간',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
          ),
          if (snap.developerApps.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              '개발 앱 ${snap.developerApps.length}개 (테스트 빌드):',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Colors.grey.shade800,
              ),
            ),
            for (final app in snap.developerApps.take(6))
              Text(
                '· ${app.name}',
                style: const TextStyle(fontSize: 11),
                overflow: TextOverflow.ellipsis,
              ),
            if (snap.developerApps.length > 6)
              Text(
                '· … 외 ${snap.developerApps.length - 6}개',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
          ],
        ],
      ),
    );
  }
}

class _GridStats extends StatelessWidget {
  const _GridStats({required this.snap});
  final DiagnosticsSnapshot snap;

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 2,
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
      childAspectRatio: 1.55,
      children: <Widget>[
        _StatTile(
          icon: Icons.battery_full_rounded,
          color: Colors.green.shade700,
          title: '배터리',
          value: snap.batteryPercent != null
              ? '${snap.batteryPercent}%'
              : '—',
          subtitle: snap.charging == true ? '충전 중' : null,
        ),
        _StatTile(
          icon: Icons.sd_storage_rounded,
          color: Colors.orange.shade800,
          title: 'iPhone 용량',
          value: snap.totalStorageBytes != null
              ? MacDiskSpaceRecovery.formatBytesKo(snap.totalStorageBytes!)
              : '—',
          subtitle: snap.developerApps.isEmpty
              ? null
              : '개발 앱 ${snap.developerApps.length}개',
        ),
        _StatTile(
          icon: Icons.memory_rounded,
          color: Colors.deepPurple.shade700,
          title: '켜진 프로그램',
          value: snap.runningProcesses.isEmpty
              ? '—'
              : '${snap.runningProcesses.length}개',
          subtitle: snap.foregroundProcessName,
        ),
        _StatTile(
          icon: Icons.warning_amber_rounded,
          color: snap.errors.isEmpty
              ? Colors.grey.shade400
              : Colors.orange.shade800,
          title: '못 읽은 정보',
          value: snap.errors.isEmpty ? '없음' : '${snap.errors.length}개',
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.value,
    this.subtitle,
  });
  final IconData icon;
  final Color color;
  final String title;
  final String value;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return _RoundedCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, color: color, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Colors.grey.shade800,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w900,
              color: color,
              height: 1.0,
            ),
          ),
          if (subtitle != null && subtitle!.isNotEmpty)
            Text(
              subtitle!,
              style: TextStyle(
                fontSize: 11,
                color: Colors.grey.shade700,
                fontWeight: FontWeight.w600,
              ),
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
    );
  }
}

class _NowDoingCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final List<Job> running = JobController.instance.jobs
        .where((Job j) => j.status == JobStatus.running)
        .toList();
    final last = JobController.instance.jobs.isNotEmpty
        ? JobController.instance.jobs.first
        : null;
    return _RoundedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.bolt_rounded, color: Colors.lightBlue.shade700),
              const SizedBox(width: 8),
              const Text(
                '지금 Delete Fix가 하는 일',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (running.isEmpty && last == null)
            Text(
              '대기 중 — 진행 중인 작업이 없어요.',
              style: TextStyle(color: Colors.grey.shade700),
            )
          else if (running.isEmpty)
            Row(
              children: <Widget>[
                Icon(
                  last!.status == JobStatus.success
                      ? Icons.check_circle_rounded
                      : Icons.error_outline_rounded,
                  color: last.status == JobStatus.success
                      ? Colors.green.shade700
                      : Colors.red.shade700,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '마지막 작업: ${last.title} · ${last.subtitle}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: running.map((Job j) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: <Widget>[
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              j.title,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800),
                            ),
                            Text(
                              j.subtitle,
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey.shade700,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}

class _ProcessesCard extends StatelessWidget {
  const _ProcessesCard({required this.snap});
  final DiagnosticsSnapshot snap;

  @override
  Widget build(BuildContext context) {
    final list = snap.runningProcesses;
    return _RoundedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.list_alt_rounded, color: Colors.deepPurple.shade700),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '폰에서 켜진 프로그램 (${list.length})',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (list.isEmpty)
            Text(
              '아직 못 읽었어요. 잠시 후 다시 보여줄게요.',
              style: TextStyle(color: Colors.grey.shade700),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: Scrollbar(
                child: ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (BuildContext _, int i) {
                    final p = list[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: <Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.deepPurple.shade50,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'pid ${p.pid}',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.deepPurple.shade800,
                                fontFamily: 'Menlo',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              p.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CommandsCard extends StatelessWidget {
  const _CommandsCard({required this.snap});
  final DiagnosticsSnapshot snap;

  @override
  Widget build(BuildContext context) {
    return _RoundedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.terminal_rounded, color: Colors.grey.shade800),
              const SizedBox(width: 8),
              const Text(
                '방금 폰에 보낸 명령어',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (snap.commandLog.isEmpty)
            Text('보낸 명령어 없음', style: TextStyle(color: Colors.grey.shade700))
          else
            ...snap.commandLog.map((String c) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: SelectableText(
                    c,
                    style: const TextStyle(
                      fontFamily: 'Menlo',
                      fontSize: 12,
                    ),
                  ),
                )),
        ],
      ),
    );
  }
}

class _SoftErrorsCard extends StatelessWidget {
  const _SoftErrorsCard({required this.errors});
  final List<String> errors;

  @override
  Widget build(BuildContext context) {
    return _RoundedCard(
      color: Colors.orange.shade50,
      borderColor: Colors.orange.shade200,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.warning_amber_rounded,
                  color: Colors.orange.shade800),
              const SizedBox(width: 8),
              Text(
                '못 읽은 항목 (참고)',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Colors.orange.shade900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ...errors.map((String e) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: SelectableText(
                  '• $e',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.orange.shade900,
                  ),
                ),
              )),
        ],
      ),
    );
  }
}

class _RoundedCard extends StatelessWidget {
  const _RoundedCard({
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color = Colors.white,
    this.borderColor,
  });
  final Widget child;
  final EdgeInsets padding;
  final Color color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: borderColor ?? Colors.lightBlue.shade100,
        ),
      ),
      child: child,
    );
  }
}
