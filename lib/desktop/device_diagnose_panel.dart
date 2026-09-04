import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_build_identity.dart';
import 'ios_device_connectivity_probe.dart';
import 'last_known_iphone_per_project.dart';
import 'silent_log.dart';

/// In-app **연결 진단** panel — shows live what Delete Fix is reading from
/// the Mac about the iPhone connection, side-by-side at both layers
/// (lockdownd / Finder vs CoreDevice / devicectl). Auto-refreshes every 5
/// seconds, with a big "전체 진단 복사" button so the user can paste the
/// answer into any AI for help.
///
/// Why this exists: the app and Finder occasionally disagree about whether
/// the iPhone is connected. This panel makes the disagreement **visible**
/// instead of hidden behind a generic "phone not connected" toast.
class DeviceDiagnosePanel extends StatefulWidget {
  const DeviceDiagnosePanel({
    super.key,
    this.expectedUdid,
    this.currentProjectRoot,
  });

  /// The UDID the home screen currently has selected (if any).
  final String? expectedUdid;

  /// Project the user is about to build (used to look up last-known iPhone).
  final String? currentProjectRoot;

  static Future<void> show(
    BuildContext context, {
    String? expectedUdid,
    String? currentProjectRoot,
  }) async {
    await showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      builder: (BuildContext ctx) => Dialog(
        backgroundColor: const Color(0xFFF7FAFC),
        insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 40),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 720),
          child: DeviceDiagnosePanel(
            expectedUdid: expectedUdid,
            currentProjectRoot: currentProjectRoot,
          ),
        ),
      ),
    );
  }

  @override
  State<DeviceDiagnosePanel> createState() => _DeviceDiagnosePanelState();
}

class _DeviceDiagnosePanelState extends State<DeviceDiagnosePanel> {
  IosDeviceConnectivityReport? _report;
  LastKnownIphoneRecord? _lastKnownProject;
  LastKnownIphoneRecord? _lastKnownGlobal;
  String _ioregHead = '';
  String _devicectlHead = '';
  Timer? _refreshTimer;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshAll());
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_refreshAll()),
    );
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _refreshAll() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final IosDeviceConnectivityReport report =
          await IosDeviceConnectivityProbe.probe(
        expectedUdid: widget.expectedUdid,
      );
      final LastKnownIphoneRecord? lkProj = widget.currentProjectRoot == null
          ? null
          : await LastKnownIphonePerProject.get(widget.currentProjectRoot!);
      final LastKnownIphoneRecord? lkGlob =
          await LastKnownIphonePerProject.globalMostRecent();
      final String ioreg = await _runHead(
        'ioreg',
        const <String>['-p', 'IOUSB', '-l', '-w', '0'],
        grep: 'iPhone|iPad|iPod|USB Product Name',
        max: 30,
      );
      final String dctl = await _runHead(
        'xcrun',
        const <String>['devicectl', 'list', 'devices'],
        max: 30,
      );
      if (!mounted) return;
      setState(() {
        _report = report;
        _lastKnownProject = lkProj;
        _lastKnownGlobal = lkGlob;
        _ioregHead = ioreg;
        _devicectlHead = dctl;
      });
    } catch (e) {
      await SilentLog.info('device_diagnose_panel', 'probe_failed: $e');
    } finally {
      _refreshing = false;
    }
  }

  /// Run a command, return up to `max` lines from stdout, optionally only
  /// lines matching `grep` (case-insensitive substring OR alternation).
  Future<String> _runHead(
    String exe,
    List<String> args, {
    String? grep,
    int max = 40,
  }) async {
    try {
      final ProcessResult r =
          await Process.run(exe, args).timeout(const Duration(seconds: 6));
      final String out = r.stdout.toString();
      final List<String> lines = out.split('\n');
      Iterable<String> kept = lines;
      if (grep != null) {
        final List<String> needles =
            grep.split('|').map((String s) => s.toLowerCase()).toList();
        kept = lines.where((String l) {
          final String low = l.toLowerCase();
          return needles.any(low.contains);
        });
      }
      return kept.take(max).join('\n').trim();
    } catch (e) {
      return '(예외: $e)';
    }
  }

  Future<void> _copyAll() async {
    final String text = _buildCopyText();
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('▌ 연결 진단 번들을 클립보드에 복사했어요.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String _buildCopyText() {
    final StringBuffer b = StringBuffer();
    b.writeln('=== Delete Fix · 연결 진단 (라이브) ===');
    b.writeln('생성: ${DateTime.now().toIso8601String()}');
    b.writeln('Delete Fix: ${AppBuildIdentity.instance.versionPlusBuild}');
    b.writeln('macOS: ${Platform.operatingSystemVersion}');
    if (widget.expectedUdid != null) {
      b.writeln('선택된 폰 UDID: ${widget.expectedUdid}');
    }
    if (widget.currentProjectRoot != null) {
      b.writeln('대상 프로젝트: ${widget.currentProjectRoot}');
    }
    b.writeln();
    b.writeln('## 두 계층 프로브 결과');
    final IosDeviceConnectivityReport? r = _report;
    if (r == null) {
      b.writeln('(아직 측정 중)');
    } else {
      b.writeln('state: ${r.state.name}');
      b.writeln('usbmuxd(ioreg)         : ${r.usbmuxdReachable ? "OK" : "NO"} — ${r.usbmuxDetail}');
      b.writeln('CoreDevice(devicectl)  : ${r.coreDeviceReachable ? "OK" : "NO"} — ${r.coreDeviceDetail}');
      b.writeln('probe 소요: ${r.probeDurationMs}ms');
    }
    b.writeln();
    b.writeln('## 직전 연결값 (per project)');
    b.writeln(
      _lastKnownProject == null
          ? '(없음 — 이 프로젝트로 한 번도 빌드한 적 없음)'
          : _lastKnownProject!.oneLineKo(),
    );
    b.writeln('## 직전 연결값 (global)');
    b.writeln(
      _lastKnownGlobal == null
          ? '(없음)'
          : _lastKnownGlobal!.oneLineKo(),
    );
    b.writeln();
    b.writeln('## ioreg (USB 트리, iPhone/iPad/Product Name 필터)');
    b.writeln(_ioregHead.isEmpty ? '(empty)' : _ioregHead);
    b.writeln();
    b.writeln('## xcrun devicectl list devices');
    b.writeln(_devicectlHead.isEmpty ? '(empty)' : _devicectlHead);
    b.writeln();
    b.writeln('## 해석');
    b.writeln(_interpretation());
    return b.toString();
  }

  String _interpretation() {
    final IosDeviceConnectivityReport? r = _report;
    if (r == null) return '(아직 측정 중)';
    switch (r.state) {
      case IosConnectivityState.bothLayersWork:
        return '✓ 두 계층 모두 정상 — devicectl 설치가 동작합니다.';
      case IosConnectivityState.usbmuxdOnlyCoreDeviceBroken:
        return '⚠ Finder/lockdownd는 폰을 봅니다만 CoreDevice 가 끊겼습니다. '
            'devicectl 설치는 멈출 수 있고, ios-deploy 같은 lockdownd 경로 '
            '도구가 더 안정적이에요. Delete Fix는 이 경우 자동으로 ios-deploy '
            '를 우선합니다.';
      case IosConnectivityState.coreDeviceOnly:
        return '⚠ CoreDevice 만 통하고 USB 가 안 보입니다 (무선 디버깅 추정).';
      case IosConnectivityState.neitherLayerReachable:
        if (_lastKnownProject != null || _lastKnownGlobal != null) {
          return '✗ 두 계층 모두 폰을 못 봅니다. **직전 연결값**으로 '
              'Terminal 명령은 만들 수 있어요. 케이블/포트 교체, 폰 잠금 해제, '
              '신뢰 프롬프트 확인을 권장합니다.';
        }
        return '✗ 두 계층 모두 폰을 못 봅니다. 케이블·잠금·Trust 점검 필요.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final IosDeviceConnectivityReport? r = _report;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
          child: Row(
            children: <Widget>[
              const Icon(Icons.health_and_safety_rounded, size: 22),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '연결 진단 (라이브 · 5초마다 갱신)',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                tooltip: '닫기',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (r == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else
                  _ProbeSummaryTile(report: r, interpretation: _interpretation()),
                const SizedBox(height: 12),
                _SectionHeader(
                  icon: Icons.cable_rounded,
                  label: '직전 연결값 (Terminal 명령 폴백)',
                ),
                _RememberedDeviceTile(
                  label: '이 프로젝트',
                  record: _lastKnownProject,
                ),
                _RememberedDeviceTile(
                  label: '전역',
                  record: _lastKnownGlobal,
                ),
                const SizedBox(height: 12),
                _SectionHeader(
                  icon: Icons.developer_board_rounded,
                  label: 'ioreg (USB · Finder가 보는 계층)',
                ),
                _MonoBlock(text: _ioregHead),
                const SizedBox(height: 12),
                _SectionHeader(
                  icon: Icons.cloud_sync_rounded,
                  label: 'xcrun devicectl list devices (CoreDevice 계층)',
                ),
                _MonoBlock(text: _devicectlHead),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          child: Row(
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: () => unawaited(_refreshAll()),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('지금 다시 측정'),
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: () => unawaited(_copyAll()),
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('전체 진단 복사'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ProbeSummaryTile extends StatelessWidget {
  const _ProbeSummaryTile({
    required this.report,
    required this.interpretation,
  });
  final IosDeviceConnectivityReport report;
  final String interpretation;

  @override
  Widget build(BuildContext context) {
    final Color accent;
    switch (report.state) {
      case IosConnectivityState.bothLayersWork:
        accent = Colors.green.shade700;
        break;
      case IosConnectivityState.usbmuxdOnlyCoreDeviceBroken:
      case IosConnectivityState.coreDeviceOnly:
        accent = Colors.orange.shade800;
        break;
      case IosConnectivityState.neitherLayerReachable:
        accent = Colors.red.shade700;
        break;
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.06),
        border: Border.all(color: accent.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            report.state.name,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: accent,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 6),
          _LayerRow(
            label: 'lockdownd / Finder (ioreg)',
            ok: report.usbmuxdReachable,
            detail: report.usbmuxDetail,
          ),
          const SizedBox(height: 4),
          _LayerRow(
            label: 'CoreDevice (devicectl)',
            ok: report.coreDeviceReachable,
            detail: report.coreDeviceDetail,
          ),
          const SizedBox(height: 8),
          SelectableText(
            interpretation,
            style: const TextStyle(fontSize: 12, height: 1.4),
          ),
        ],
      ),
    );
  }
}

class _LayerRow extends StatelessWidget {
  const _LayerRow({
    required this.label,
    required this.ok,
    required this.detail,
  });
  final String label;
  final bool ok;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(
          ok ? Icons.check_circle_rounded : Icons.cancel_rounded,
          size: 16,
          color: ok ? Colors.green.shade700 : Colors.red.shade700,
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 200,
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(
          child: Text(
            detail,
            style: TextStyle(fontSize: 11, color: Colors.grey.shade800),
          ),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 14, color: Colors.grey.shade700),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Colors.grey.shade800,
            ),
          ),
        ],
      ),
    );
  }
}

class _RememberedDeviceTile extends StatelessWidget {
  const _RememberedDeviceTile({required this.label, required this.record});
  final String label;
  final LastKnownIphoneRecord? record;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 80,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: Colors.grey.shade700,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              record?.oneLineKo() ?? '(없음)',
              style: const TextStyle(
                fontSize: 11.5,
                fontFamily: 'Menlo',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MonoBlock extends StatelessWidget {
  const _MonoBlock({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFEDF2F7),
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(8),
      ),
      child: SelectableText(
        text.isEmpty ? '(empty)' : text,
        style: const TextStyle(
          fontFamily: 'Menlo',
          fontSize: 10.5,
          height: 1.3,
        ),
      ),
    );
  }
}
