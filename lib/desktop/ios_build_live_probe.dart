import 'dart:io';

/// Live signals while `flutter build ios` is quiet (Xcode compile has little stdout).
class IosBuildLiveSnapshot {
  const IosBuildLiveSnapshot({
    required this.rootProcessAlive,
    required this.xcodebuildCount,
    required this.compileWorkerCount,
    required this.totalCpuPercent,
    this.buildIosBytes,
    this.buildIosGrowthBytesPerMinute,
  });

  final bool rootProcessAlive;
  final int xcodebuildCount;
  final int compileWorkerCount;
  final double totalCpuPercent;
  final int? buildIosBytes;
  final double? buildIosGrowthBytesPerMinute;

  bool get looksAlive =>
      rootProcessAlive ||
      xcodebuildCount > 0 ||
      compileWorkerCount > 0 ||
      (buildIosGrowthBytesPerMinute != null &&
          buildIosGrowthBytesPerMinute! > 512 * 1024);
}

/// Parses `ps -eo pid=,ppid=,pcpu=,comm=` and walks descendants of [rootPid].
Future<IosBuildLiveSnapshot> probeIosBuildLiveness({
  int? rootPid,
  String? projectRoot,
  int? previousBuildIosBytes,
  DateTime? previousBuildIosAt,
}) async {
  final _PsTree tree = await _PsTree.load();
  final Set<int> subtree =
      rootPid == null ? <int>{} : tree.descendantsOf(rootPid);
  final bool rootAlive = rootPid != null && tree.contains(rootPid);

  int xcode = 0;
  int workers = 0;
  double cpu = 0;
  for (final int pid in subtree) {
    final _PsRow? row = tree.row(pid);
    if (row == null) continue;
    final String comm = row.comm.toLowerCase();
    if (comm.contains('xcodebuild')) {
      xcode++;
      workers++;
      cpu += row.pcpu;
    } else if (comm.contains('swift') ||
        comm.contains('clang') ||
        comm.contains('ld') ||
        comm.contains('libtool') ||
        comm.contains('ibtool')) {
      workers++;
      cpu += row.pcpu;
    }
  }

  if (xcode == 0 && projectRoot != null && projectRoot.isNotEmpty) {
    final int systemXcode = await _countXcodebuildMentioningProject(projectRoot);
    if (systemXcode > 0) {
      xcode = systemXcode;
      workers += systemXcode;
    }
  }

  int? iosBytes;
  double? growthPerMin;
  if (projectRoot != null && projectRoot.isNotEmpty) {
    iosBytes = await _directoryBytes('$projectRoot/build/ios');
    if (iosBytes != null &&
        previousBuildIosBytes != null &&
        previousBuildIosAt != null) {
      final double minutes = DateTime.now()
          .difference(previousBuildIosAt)
          .inMilliseconds /
          60000.0;
      if (minutes > 0.05) {
        growthPerMin = (iosBytes - previousBuildIosBytes) / minutes;
      }
    }
  }

  return IosBuildLiveSnapshot(
    rootProcessAlive: rootAlive,
    xcodebuildCount: xcode,
    compileWorkerCount: workers,
    totalCpuPercent: cpu,
    buildIosBytes: iosBytes,
    buildIosGrowthBytesPerMinute: growthPerMin,
  );
}

String formatIosBuildLiveSnapshot(
  IosBuildLiveSnapshot s, {
  String rootLabel = 'flutter',
}) {
  final List<String> parts = <String>[];
  if (s.rootProcessAlive) parts.add('$rootLabel 실행 중');
  if (s.xcodebuildCount > 0) {
    parts.add('xcodebuild×${s.xcodebuildCount}');
  }
  if (s.compileWorkerCount > 0 && s.xcodebuildCount == 0) {
    parts.add('컴파일러 ${s.compileWorkerCount}');
  } else if (s.compileWorkerCount > s.xcodebuildCount) {
    parts.add('컴파일 ${s.compileWorkerCount}');
  }
  if (s.totalCpuPercent >= 5) {
    parts.add('CPU ${s.totalCpuPercent.round()}%');
  }
  if (s.buildIosBytes != null) {
    parts.add('build/ios ${_fmtBytes(s.buildIosBytes!)}');
  }
  if (s.buildIosGrowthBytesPerMinute != null &&
      s.buildIosGrowthBytesPerMinute!.abs() >= 512 * 1024) {
    final String sign =
        s.buildIosGrowthBytesPerMinute! >= 0 ? '+' : '';
    parts.add(
      '$sign${_fmtBytes(s.buildIosGrowthBytesPerMinute!.round())}/분',
    );
  }
  if (parts.isEmpty) return '프로세스·산출물 변화 없음';
  return parts.join(' · ');
}

String _fmtBytes(int bytes) {
  if (bytes < 1024) return '${bytes}B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)}KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)}GB';
}

/// Flutter sometimes spawns xcodebuild outside the immediate child tree.
Future<int> _countXcodebuildMentioningProject(String projectRoot) async {
  try {
    final ProcessResult r = await Process.run(
      'pgrep',
      <String>['-lf', 'xcodebuild'],
      runInShell: false,
    );
    if (r.exitCode != 0) return 0;
    final String needle = projectRoot;
    int n = 0;
    for (final String line in r.stdout.toString().split('\n')) {
      if (line.contains('xcodebuild') && line.contains(needle)) n++;
    }
    return n;
  } catch (_) {
    return 0;
  }
}

Future<int?> _directoryBytes(String path) async {
  try {
    final Directory d = Directory(path);
    if (!await d.exists()) return null;
    final ProcessResult r = await Process.run(
      '/usr/bin/du',
      <String>['-sk', path],
      runInShell: false,
    );
    if (r.exitCode != 0) return null;
    final String first = r.stdout.toString().trim().split(RegExp(r'\s+')).first;
    final int? kb = int.tryParse(first);
    if (kb == null) return null;
    return kb * 1024;
  } catch (_) {
    return null;
  }
}

class _PsRow {
  _PsRow({required this.pid, required this.ppid, required this.pcpu, required this.comm});
  final int pid;
  final int ppid;
  final double pcpu;
  final String comm;
}

class _PsTree {
  _PsTree(this._rows);

  final Map<int, _PsRow> _rows;
  final Map<int, List<int>> _children = <int, List<int>>{};

  static Future<_PsTree> load() async {
    final ProcessResult r = await Process.run(
      'ps',
      <String>['-eo', 'pid=,ppid=,pcpu=,comm='],
      runInShell: false,
    );
    if (r.exitCode != 0) return _PsTree(<int, _PsRow>{});
    final Map<int, _PsRow> rows = <int, _PsRow>{};
    for (final String raw in r.stdout.toString().split('\n')) {
      final String line = raw.trim();
      if (line.isEmpty) continue;
      final List<String> cols = line.split(RegExp(r'\s+'));
      if (cols.length < 4) continue;
      final int? pid = int.tryParse(cols[0]);
      final int? ppid = int.tryParse(cols[1]);
      final double? pcpu = double.tryParse(cols[2]);
      if (pid == null || ppid == null || pcpu == null) continue;
      final String comm = cols.sublist(3).join(' ');
      rows[pid] = _PsRow(pid: pid, ppid: ppid, pcpu: pcpu, comm: comm);
    }
    final _PsTree tree = _PsTree(rows);
    for (final _PsRow row in rows.values) {
      tree._children.putIfAbsent(row.ppid, () => <int>[]).add(row.pid);
    }
    return tree;
  }

  bool contains(int pid) => _rows.containsKey(pid);

  _PsRow? row(int pid) => _rows[pid];

  Set<int> descendantsOf(int root) {
    final Set<int> out = <int>{root};
    final List<int> queue = <int>[root];
    while (queue.isNotEmpty) {
      final int pid = queue.removeAt(0);
      for (final int child in _children[pid] ?? const <int>[]) {
        if (out.add(child)) queue.add(child);
      }
    }
    return out;
  }
}
