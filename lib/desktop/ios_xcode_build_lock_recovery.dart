import 'dart:io';

/// Waits for other `xcodebuild` processes to finish (build.db lock relief).
Future<void> waitForXcodeBuildDatabaseUnlock({
  void Function(String line)? log,
  Duration maxWait = const Duration(seconds: 45),
}) async {
  log?.call(
    '▌ Xcode `build.db` 잠금 완화: 다른 xcodebuild 가 끝날 때까지 최대 '
    '${maxWait.inSeconds}초 대기합니다. (터미널/Xcode 동시 빌드는 끄세요)',
  );
  final DateTime deadline = DateTime.now().add(maxWait);
  while (DateTime.now().isBefore(deadline)) {
    final int n = await _countXcodebuildProcesses();
    if (n <= 1) {
      log?.call('▌ ✓ 동시 xcodebuild 가 없어 보입니다 — 빌드를 다시 시도합니다.');
      return;
    }
    log?.call('▌ … xcodebuild $n개 실행 중 — 10초 후 다시 확인');
    await Future<void>.delayed(const Duration(seconds: 10));
  }
  log?.call('▌ ⚠ 대기 시간 초과 — 그래도 한 번 더 빌드를 시도합니다.');
}

Future<int> _countXcodebuildProcesses() async {
  try {
    final ProcessResult r = await Process.run(
      'pgrep',
      <String>['-x', 'xcodebuild'],
      runInShell: false,
    );
    if (r.exitCode != 0) return 0;
    return r.stdout
        .toString()
        .split('\n')
        .where((String l) => l.trim().isNotEmpty)
        .length;
  } catch (_) {
    return 0;
  }
}
