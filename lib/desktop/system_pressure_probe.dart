import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// One-shot sample of the Mac's resource state — used both by the boot-time
/// root-cause classifier and the periodic [JobTracer]. All commands here are
/// read-only and bounded (no `sudo`, short timeouts) so we can call this from
/// anywhere safely.
class SystemPressureProbe {
  SystemPressureProbe._();

  /// Take a single snapshot. Returns `null` only on a programming error —
  /// individual probe failures are recorded in the snapshot itself.
  static Future<SystemPressureSnapshot> sample({
    String? projectRootForDisk,
  }) async {
    final DateTime t0 = DateTime.now();

    final Future<_VmStat?> vmStatFuture = _readVmStat();
    final Future<_TopHogs?> topFuture = _readTopHogs();
    final Future<_Diskspace?> diskFuture = _readDiskFree(
      projectRootForDisk ?? '/',
    );
    final Future<_MemPressure?> mpFuture = _readMemoryPressure();
    final Future<List<BuildProc>> procsFuture = _readBuildProcesses();

    final List<dynamic> results = await Future.wait<dynamic>(<Future<dynamic>>[
      vmStatFuture,
      topFuture,
      diskFuture,
      mpFuture,
      procsFuture,
    ]);
    final _VmStat? vm = results[0] as _VmStat?;
    final _TopHogs? top = results[1] as _TopHogs?;
    final _Diskspace? disk = results[2] as _Diskspace?;
    final _MemPressure? mp = results[3] as _MemPressure?;
    final List<BuildProc> procs = results[4] as List<BuildProc>;

    return SystemPressureSnapshot(
      sampledAt: t0,
      // vm_stat's `Pages free` is only immediately empty pages. macOS usually
      // reclaims inactive/speculative pages, so use memory_pressure -Q's
      // system-wide available percentage when that supported value is present.
      freeRamMb: mp?.availableMb ?? vm?.freeMb,
      activeRamMb: vm?.activeMb,
      wiredRamMb: vm?.wiredMb,
      compressorRamMb: vm?.compressorMb,
      swapUsedMb: vm?.swapUsedMb,
      pageoutsPerSec: vm?.pageoutsPerSec,
      memPressureLevel: mp?.level,
      freeDiskGb: disk?.freeGb,
      totalDiskGb: disk?.totalGb,
      topHogs: top?.hogs ?? const <ProcessHog>[],
      buildProcesses: procs,
    );
  }

  @visibleForTesting
  static ({double? availableMb, MemoryPressureLevel level})?
  parseMemoryPressureForTest(String output) {
    final _MemPressure? parsed = _MemPressure.parse(output);
    if (parsed == null) return null;
    return (availableMb: parsed.availableMb, level: parsed.level);
  }

  // ─── vm_stat ──────────────────────────────────────────────────────────────

  static Future<_VmStat?> _readVmStat() async {
    try {
      final ProcessResult r = await Process.run(
        'vm_stat',
        const <String>[],
      ).timeout(const Duration(seconds: 3));
      if (r.exitCode != 0) return null;
      return _VmStat.parse(r.stdout.toString());
    } catch (_) {
      return null;
    }
  }

  // ─── memory_pressure ─────────────────────────────────────────────────────

  static Future<_MemPressure?> _readMemoryPressure() async {
    try {
      final ProcessResult r = await Process.run(
        'memory_pressure',
        const <String>['-Q'],
      ).timeout(const Duration(seconds: 3));
      if (r.exitCode != 0) return null;
      return _MemPressure.parse(r.stdout.toString());
    } catch (_) {
      return null;
    }
  }

  // ─── top -l 1 (process list) ─────────────────────────────────────────────

  static Future<_TopHogs?> _readTopHogs() async {
    try {
      final ProcessResult r = await Process.run('top', const <String>[
        '-l',
        '1',
        '-n',
        '20',
        '-stats',
        'pid,command,mem,cpu',
      ]).timeout(const Duration(seconds: 5));
      if (r.exitCode != 0) return null;
      return _TopHogs.parse(r.stdout.toString());
    } catch (_) {
      return null;
    }
  }

  // ─── df -k path ─────────────────────────────────────────────────────────

  static Future<_Diskspace?> _readDiskFree(String path) async {
    try {
      final ProcessResult r = await Process.run('df', <String>[
        '-k',
        path,
      ]).timeout(const Duration(seconds: 3));
      if (r.exitCode != 0) return null;
      return _Diskspace.parse(r.stdout.toString());
    } catch (_) {
      return null;
    }
  }

  // ─── pgrep for known build processes ─────────────────────────────────────

  static Future<List<BuildProc>> _readBuildProcesses() async {
    final List<String> needles = <String>[
      'xcodebuild',
      'flutter_tools',
      'dart',
      'swift-frontend',
      'clang',
      'devicectl',
      'ld-prime',
    ];
    final List<BuildProc> out = <BuildProc>[];
    for (final String n in needles) {
      try {
        final ProcessResult r = await Process.run('pgrep', <String>[
          '-lf',
          n,
        ]).timeout(const Duration(seconds: 2));
        if (r.exitCode != 0) continue;
        final String s = r.stdout.toString().trim();
        if (s.isEmpty) continue;
        for (final String line in s.split('\n')) {
          final List<String> parts = line.trim().split(RegExp(r'\s+'));
          if (parts.isEmpty) continue;
          final int? pid = int.tryParse(parts.first);
          if (pid == null) continue;
          final String cmd = parts.skip(1).join(' ');
          out.add(BuildProc(pid: pid, command: cmd, matched: n));
        }
      } catch (_) {
        continue;
      }
    }
    return out;
  }
}

/// A resource snapshot suitable for one CSV row of [JobTracer] or one section
/// of the boot-time diagnostic.
class SystemPressureSnapshot {
  const SystemPressureSnapshot({
    required this.sampledAt,
    required this.freeRamMb,
    required this.activeRamMb,
    required this.wiredRamMb,
    required this.compressorRamMb,
    required this.swapUsedMb,
    required this.pageoutsPerSec,
    required this.memPressureLevel,
    required this.freeDiskGb,
    required this.totalDiskGb,
    required this.topHogs,
    required this.buildProcesses,
  });

  final DateTime sampledAt;
  final double? freeRamMb;
  final double? activeRamMb;
  final double? wiredRamMb;
  final double? compressorRamMb;
  final double? swapUsedMb;
  final int? pageoutsPerSec;
  final MemoryPressureLevel? memPressureLevel;
  final double? freeDiskGb;
  final double? totalDiskGb;
  final List<ProcessHog> topHogs;
  final List<BuildProc> buildProcesses;

  /// Crude estimate: is the Mac likely to kill a fresh iOS build right now?
  bool get likelyToKillIosBuild {
    if (memPressureLevel == MemoryPressureLevel.critical) return true;
    if (memPressureLevel == MemoryPressureLevel.normal) {
      return (freeDiskGb ?? double.infinity) < 4;
    }
    if (memPressureLevel == MemoryPressureLevel.warn &&
        (freeRamMb ?? double.infinity) < 1500) {
      return true;
    }
    if ((freeRamMb ?? double.infinity) < 700) return true;
    if ((freeDiskGb ?? double.infinity) < 4) return true;
    return false;
  }

  /// vm_stat "Pages … compressor" mapped to MB — rises with memory pressure
  /// even when Activity Monitor still shows a **large** "Memory Used" bar.
  bool get _memoryTensionHigh =>
      (swapUsedMb ?? 0) > 4000 && (freeRamMb ?? double.infinity) < 5000;

  /// Tighter than [likelyToKillIosBuild]: field logs showed Xcode eating RAM
  /// while "free" was still ~0.8–1.0 GB — turn on memory-safe mode early.
  bool get shouldAutoEnableMemorySafeMode =>
      memPressureLevel == MemoryPressureLevel.normal
      ? false
      : likelyToKillIosBuild ||
            (freeRamMb ?? double.infinity) < 1600 ||
            _memoryTensionHigh;

  /// Show an in-app precaution sheet before `flutter build ios` / xcodebuild.
  /// (macOS can still force-quit without a Flutter callback — we only reduce
  /// risk + explain.)
  bool get shouldPromptUserBeforeHeavyIosBuild =>
      memPressureLevel == MemoryPressureLevel.normal
      ? false
      : likelyToKillIosBuild ||
            (freeRamMb ?? double.infinity) < 2000 ||
            memPressureLevel == MemoryPressureLevel.warn ||
            memPressureLevel == MemoryPressureLevel.critical ||
            _memoryTensionHigh;

  String oneLine() {
    final StringBuffer b = StringBuffer();
    b.write('ram=${_fmtMb(freeRamMb)} free / ');
    b.write('swap=${_fmtMb(swapUsedMb)} / ');
    b.write('press=${memPressureLevel?.label ?? '?'}');
    if (freeDiskGb != null) {
      b.write(' / disk=${freeDiskGb!.toStringAsFixed(1)}G free');
    }
    return b.toString();
  }

  String humanSummaryKo() {
    final StringBuffer b = StringBuffer();
    b.writeln(
      '• 메모리: 여유 ${_fmtMb(freeRamMb)} · 스왑 ${_fmtMb(swapUsedMb)} '
      '· 압력 ${memPressureLevel?.koLabel ?? '?'}',
    );
    if (freeDiskGb != null) {
      b.writeln(
        '• 디스크: 여유 ${freeDiskGb!.toStringAsFixed(1)} GB '
        '/ ${totalDiskGb?.toStringAsFixed(0) ?? '?'} GB',
      );
    }
    if (topHogs.isNotEmpty) {
      b.writeln('• 상위 RAM 사용 (top 5):');
      for (final ProcessHog h in topHogs.take(5)) {
        b.writeln('    - ${h.command} · ${_fmtMb(h.memMb)}');
      }
    }
    if (buildProcesses.isNotEmpty) {
      b.writeln('• 실행 중 빌드 프로세스:');
      for (final BuildProc p in buildProcesses) {
        b.writeln('    - pid=${p.pid} (${p.matched})');
      }
    }
    b.writeln(
      '▌ 참고: 위 **여유 RAM** 은 vm_stat 기준 **순간적으로 비어 있는 페이지**에 '
      '가깝습니다. 활동 모니터의 전체 메모리 막대가 넉넉해 보여도, '
      'Xcode·Flutter 가 한꺼번에 올라오면 **순간적으로 수백 MB 이하**로 떨어질 '
      '수 있어요(그때 맥이 Delete Fix를 끌 수 있음).',
    );
    return b.toString().trimRight();
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'sampledAt': sampledAt.toIso8601String(),
    'freeRamMb': freeRamMb,
    'activeRamMb': activeRamMb,
    'wiredRamMb': wiredRamMb,
    'compressorRamMb': compressorRamMb,
    'swapUsedMb': swapUsedMb,
    'pageoutsPerSec': pageoutsPerSec,
    'memPressureLevel': memPressureLevel?.label,
    'freeDiskGb': freeDiskGb,
    'topHogs': topHogs
        .map(
          (ProcessHog h) => <String, dynamic>{
            'cmd': h.command,
            'memMb': h.memMb,
          },
        )
        .toList(),
    'buildProcesses': buildProcesses
        .map(
          (BuildProc p) => <String, dynamic>{
            'pid': p.pid,
            'matched': p.matched,
            'cmd': p.command,
          },
        )
        .toList(),
  };

  /// CSV header matched by [csvRow]. Stable across versions for log readability.
  static const String csvHeader =
      'when,free_ram_mb,active_ram_mb,wired_ram_mb,compressor_mb,'
      'swap_used_mb,pageouts_per_sec,mem_press,free_disk_gb,'
      'top1_cmd,top1_mb,top2_cmd,top2_mb,top3_cmd,top3_mb,'
      'build_procs';

  String csvRow() {
    String esc(String s) {
      final String stripped = s.replaceAll(',', ' ').replaceAll('"', "'");
      return stripped.length > 40 ? '${stripped.substring(0, 40)}…' : stripped;
    }

    String hogCmd(int i) => i < topHogs.length ? esc(topHogs[i].command) : '';
    String hogMb(int i) =>
        i < topHogs.length ? topHogs[i].memMb.toStringAsFixed(0) : '';
    final String procs = buildProcesses
        .map((BuildProc p) => '${p.matched}#${p.pid}')
        .join(';');
    return <String>[
      sampledAt.toIso8601String(),
      freeRamMb?.toStringAsFixed(0) ?? '',
      activeRamMb?.toStringAsFixed(0) ?? '',
      wiredRamMb?.toStringAsFixed(0) ?? '',
      compressorRamMb?.toStringAsFixed(0) ?? '',
      swapUsedMb?.toStringAsFixed(0) ?? '',
      pageoutsPerSec?.toString() ?? '',
      memPressureLevel?.label ?? '',
      freeDiskGb?.toStringAsFixed(1) ?? '',
      hogCmd(0),
      hogMb(0),
      hogCmd(1),
      hogMb(1),
      hogCmd(2),
      hogMb(2),
      procs,
    ].join(',');
  }
}

class ProcessHog {
  const ProcessHog({required this.command, required this.memMb});
  final String command;
  final double memMb;
}

enum MemoryPressureLevel {
  normal('normal', '정상'),
  warn('warn', '경고'),
  critical('critical', '심각');

  const MemoryPressureLevel(this.label, this.koLabel);
  final String label;
  final String koLabel;
}

class BuildProc {
  const BuildProc({
    required this.pid,
    required this.command,
    required this.matched,
  });
  final int pid;
  final String command;
  final String matched;
}

class _VmStat {
  const _VmStat({
    this.freeMb,
    this.activeMb,
    this.wiredMb,
    this.compressorMb,
    this.swapUsedMb,
    this.pageoutsPerSec,
  });
  final double? freeMb;
  final double? activeMb;
  final double? wiredMb;
  final double? compressorMb;
  final double? swapUsedMb;
  final int? pageoutsPerSec;

  static _VmStat? parse(String out) {
    int pageSize = 4096;
    double? pages(String key) {
      final RegExp re = RegExp(
        '${RegExp.escape(key)}:\\s+(\\d+)',
        caseSensitive: false,
      );
      final RegExpMatch? m = re.firstMatch(out);
      if (m == null) return null;
      final int? n = int.tryParse(m.group(1)!);
      if (n == null) return null;
      return n * pageSize / (1024 * 1024); // MB
    }

    final RegExpMatch? sizeMatch = RegExp(
      r'page size of (\d+)\s+bytes',
    ).firstMatch(out);
    if (sizeMatch != null) {
      pageSize = int.tryParse(sizeMatch.group(1)!) ?? 4096;
    }
    final RegExpMatch? swapOuts = RegExp(r'Pageouts:\s+(\d+)').firstMatch(out);
    return _VmStat(
      freeMb: pages('Pages free'),
      activeMb: pages('Pages active'),
      wiredMb: pages('Pages wired down'),
      compressorMb: pages('Pages occupied by compressor'),
      swapUsedMb: pages('Pages stored in compressor'),
      pageoutsPerSec: swapOuts == null
          ? null
          : int.tryParse(swapOuts.group(1)!),
    );
  }
}

class _MemPressure {
  const _MemPressure({required this.level, this.availableMb});
  final MemoryPressureLevel level;
  final double? availableMb;

  static _MemPressure? parse(String out) {
    final String l = out.toLowerCase();
    MemoryPressureLevel? level;
    if (l.contains('critical')) {
      level = MemoryPressureLevel.critical;
    } else if (l.contains('warn')) {
      level = MemoryPressureLevel.warn;
    } else if (l.contains('normal')) {
      level = MemoryPressureLevel.normal;
    }

    final RegExpMatch? totalMatch = RegExp(
      r'The system has\s+(\d+)',
    ).firstMatch(out);
    final RegExpMatch? percentMatch = RegExp(
      r'System-wide memory free percentage:\s*([\d.]+)%',
      caseSensitive: false,
    ).firstMatch(out);
    final double? totalBytes = totalMatch == null
        ? null
        : double.tryParse(totalMatch.group(1)!);
    final double? freePercent = percentMatch == null
        ? null
        : double.tryParse(percentMatch.group(1)!);
    final double? availableMb = totalBytes == null || freePercent == null
        ? null
        : totalBytes * freePercent / 100 / (1024 * 1024);

    if (level == null && freePercent != null) {
      level = freePercent <= 5
          ? MemoryPressureLevel.critical
          : freePercent <= 15
          ? MemoryPressureLevel.warn
          : MemoryPressureLevel.normal;
    }
    if (level == null) return null;
    return _MemPressure(level: level, availableMb: availableMb);
  }
}

class _TopHogs {
  const _TopHogs({required this.hogs});
  final List<ProcessHog> hogs;

  static _TopHogs? parse(String out) {
    final List<String> lines = out.split('\n');
    int headerIndex = -1;
    for (int i = 0; i < lines.length; i++) {
      final String low = lines[i].toLowerCase();
      if (low.contains('pid') &&
          low.contains('command') &&
          low.contains('mem')) {
        headerIndex = i;
        break;
      }
    }
    if (headerIndex < 0 || headerIndex + 1 >= lines.length) {
      return const _TopHogs(hogs: <ProcessHog>[]);
    }
    final List<ProcessHog> hogs = <ProcessHog>[];
    for (int i = headerIndex + 1; i < lines.length; i++) {
      final String raw = lines[i].trim();
      if (raw.isEmpty) continue;
      final List<String> parts = raw.split(RegExp(r'\s+'));
      if (parts.length < 3) continue;
      // top -stats columns: pid command mem cpu — but command can have spaces.
      // Parse the last two columns (mem, cpu) first.
      final String memTok = parts[parts.length - 2];
      final double? mb = _parseMemToken(memTok);
      if (mb == null) continue;
      final String pid = parts.first;
      if (int.tryParse(pid) == null) continue;
      final String cmd = parts.sublist(1, parts.length - 2).join(' ');
      hogs.add(ProcessHog(command: cmd, memMb: mb));
    }
    hogs.sort((ProcessHog a, ProcessHog b) => b.memMb.compareTo(a.memMb));
    return _TopHogs(hogs: hogs.take(10).toList());
  }

  static double? _parseMemToken(String tok) {
    final RegExpMatch? m = RegExp(r'^([\d.]+)([KMG]?)\+?$').firstMatch(tok);
    if (m == null) return null;
    final double? v = double.tryParse(m.group(1)!);
    if (v == null) return null;
    switch (m.group(2)) {
      case 'G':
        return v * 1024;
      case 'M':
      case '':
        return v;
      case 'K':
        return v / 1024;
      default:
        return v;
    }
  }
}

class _Diskspace {
  const _Diskspace({this.freeGb, this.totalGb});
  final double? freeGb;
  final double? totalGb;

  static _Diskspace? parse(String out) {
    final List<String> lines = out.split('\n');
    if (lines.length < 2) return null;
    final List<String> parts = lines[1].trim().split(RegExp(r'\s+'));
    if (parts.length < 4) return null;
    // df -k columns: Filesystem 1024-blocks Used Available Capacity Mounted-on
    final double? total = double.tryParse(parts[1]);
    final double? avail = double.tryParse(parts[3]);
    if (total == null || avail == null) return null;
    return _Diskspace(
      freeGb: avail / (1024 * 1024),
      totalGb: total / (1024 * 1024),
    );
  }
}

String _fmtMb(double? mb) {
  if (mb == null) return '?';
  if (mb < 1024) return '${mb.toStringAsFixed(0)} MB';
  return '${(mb / 1024).toStringAsFixed(1)} GB';
}
