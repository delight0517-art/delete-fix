import 'dart:convert';
import 'dart:io';

/// Runs `xcrun devicectl …` with a hard wall-clock bound.
///
/// Finder can show a phone while CoreDevice stops responding — without this,
/// [Process.run] may never complete and the UI spins forever.
class DevicectlCli {
  DevicectlCli._();

  static Future<ProcessResult> run(
    List<String> args, {
    Duration timeout = const Duration(seconds: 55),
  }) =>
      runBoundedProcess(
        'xcrun',
        <String>['devicectl', ...args],
        timeout: timeout,
      );
}

/// Shared implementation (testable with any executable).
Future<ProcessResult> runBoundedProcess(
  String executable,
  List<String> args, {
  required Duration timeout,
}) async {
  final Process proc = await Process.start(
    executable,
    args,
    environment: Platform.environment,
  );
  final Future<List<int>> outFut = proc.stdout.fold<List<int>>(
    <int>[],
    (List<int> p, List<int> e) => p..addAll(e),
  );
  final Future<List<int>> errFut = proc.stderr.fold<List<int>>(
    <int>[],
    (List<int> p, List<int> e) => p..addAll(e),
  );
  final int code = await proc.exitCode.timeout(
    timeout,
    onTimeout: () {
      proc.kill(ProcessSignal.sigkill);
      return -15;
    },
  );
  final List<int> outBytes = await outFut;
  final List<int> errBytes = await errFut;
  final String stdoutStr = utf8.decode(outBytes, allowMalformed: true);
  final String stderrStr = utf8.decode(errBytes, allowMalformed: true);
  if (code == -15) {
    return ProcessResult(
      proc.pid,
      -15,
      stdoutStr,
      '$stderrStr\n▌ devicectl 시간 초과 (${timeout.inSeconds}s) — '
      'USB·잠금 해제·다른 Xcode/설치 작업을 확인해 주세요.',
    );
  }
  return ProcessResult(proc.pid, code, stdoutStr, stderrStr);
}
