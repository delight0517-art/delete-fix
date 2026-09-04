import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_build_identity.dart';
import 'mac_iphone_link_context_probe.dart';

/// Full-screen style bottom sheet: bounded Mac-side facts for iPhone/USB/CoreDevice.
Future<void> showMacIphoneLinkContextSheet(
  BuildContext context, {
  String? coreDeviceIdHint,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) =>
        MacIphoneLinkContextSheet(coreDeviceIdHint: coreDeviceIdHint),
  );
}

class MacIphoneLinkContextSheet extends StatefulWidget {
  const MacIphoneLinkContextSheet({super.key, this.coreDeviceIdHint});

  final String? coreDeviceIdHint;

  @override
  State<MacIphoneLinkContextSheet> createState() =>
      _MacIphoneLinkContextSheetState();
}

class _MacIphoneLinkContextSheetState extends State<MacIphoneLinkContextSheet> {
  MacIphoneLinkContextReport? _report;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(AppBuildIdentity.instance.ensureLoaded());
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final MacIphoneLinkContextReport r =
          await MacIphoneLinkContextProbe.run(
        coreDeviceIdHint: widget.coreDeviceIdHint,
      );
      if (mounted) {
        setState(() {
          _report = r;
          _loading = false;
        });
      }
    } catch (e, st) {
      debugPrint('MacIphoneLinkContextProbe: $e\n$st');
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<void> _copyAll() async {
    final MacIphoneLinkContextReport? r = _report;
    if (r == null) return;
    final String stamp =
        AppBuildIdentity.instance.isLoaded
            ? AppBuildIdentity.instance.versionPlusBuild
            : '';
    await Clipboard.setData(
      ClipboardData(
        text: '${r.copyPlaintext()}\n— Delete Fix $stamp',
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('진단 텍스트를 클립보드에 복사했어요')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      maxChildSize: 0.94,
      initialChildSize: 0.9,
      minChildSize: 0.45,
      builder: (BuildContext _, ScrollController scroll) {
        return Container(
          decoration: BoxDecoration(
            color: Colors.grey.shade50,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.security_rounded, size: 26),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Mac ↔ iPhone 연결 환경',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '다시 검사',
                      onPressed: _loading ? null : _load,
                      icon: _loading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded),
                    ),
                    IconButton(
                      tooltip: '전체 복사',
                      onPressed: _report == null ? null : _copyAll,
                      icon: const Icon(Icons.copy_rounded),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              if (widget.coreDeviceIdHint != null &&
                  widget.coreDeviceIdHint!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '선택 기기 CoreDevice UUID: ${widget.coreDeviceIdHint}',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.blueGrey.shade700,
                        fontFamily: 'Menlo',
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: _buildBody(scroll),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                child: Text(
                  AppBuildIdentity.instance.isLoaded
                      ? 'Delete Fix ${AppBuildIdentity.instance.versionPlusBuild}'
                      : '',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBody(ScrollController scroll) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return ListView(
        controller: scroll,
        padding: const EdgeInsets.all(24),
        children: <Widget>[
          Text('진단 실행 오류: $_error'),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _load,
            child: const Text('다시 시도'),
          ),
        ],
      );
    }
    final MacIphoneLinkContextReport r = _report!;
    return ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: <Widget>[
        Text(
          '${r.durationMs}ms · ${r.at.toIso8601String()}',
          style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
        ),
        const SizedBox(height: 12),
        ...r.sections.map(_sectionTile),
      ],
    );
  }

  Widget _sectionTile(MacIphoneLinkSection s) {
    final Color border = switch (s.severity) {
      MacIphoneLinkSeverity.error => Colors.red.shade300,
      MacIphoneLinkSeverity.warn => Colors.deepOrange.shade300,
      MacIphoneLinkSeverity.ok => Colors.green.shade300,
      MacIphoneLinkSeverity.info => Colors.blue.shade200,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: border, width: 1.2),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                _severityChip(s.severity),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ...s.lines.map(
              (String line) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: SelectableText(
                  line,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.35,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _severityChip(MacIphoneLinkSeverity s) {
    final (String label, Color bg, Color fg) = switch (s) {
      MacIphoneLinkSeverity.error => ('오류', Colors.red.shade100, Colors.red.shade900),
      MacIphoneLinkSeverity.warn => ('주의', Colors.orange.shade100, Colors.deepOrange.shade900),
      MacIphoneLinkSeverity.ok => ('양호', Colors.green.shade100, Colors.green.shade900),
      MacIphoneLinkSeverity.info => ('정보', Colors.blue.shade50, Colors.blue.shade900),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
