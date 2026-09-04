/// Human-readable footer lines appended after selected subprocess runs so job
/// logs stay honest about exit codes (SIGTERM vs timeout vs tool errors).
class JobSubprocessDiagnostics {
  JobSubprocessDiagnostics._();

  /// Matches [Job.exitTimedOut] in jobs.dart — duplicated to avoid import cycles.
  static const int exitTimedOut = 124;

  static String interpretExitKo(int code) {
    if (code == 0) return '정상 종료';
    if (code == exitTimedOut) {
      return '하드 타임아웃으로 종료(${exitTimedOut}) — 프로세스에 SIGTERM';
    }
    if (code == -15) {
      return 'SIGTERM(15) — 무응답 감지·취소·또는 Xcode가 자식을 끊음';
    }
    if (code < 0) {
      final int sig = -code;
      return '시그널로 종료 (-$sig) — 도구가 비정상 종료';
    }
    return '비정상 exit ($code) — 위쪽 stderr/stdout 줄 참고';
  }

  /// Short command fingerprint for the log (avoid dumping huge argv).
  static String commandFingerprint(String executable, List<String> arguments) {
    final String base = executable.split('/').last;
    if (arguments.isEmpty) return base;
    final int take = arguments.length <= 5 ? arguments.length : 5;
    final String head = arguments.take(take).join(' ');
    final String tail = arguments.length > take ? ' …(+${arguments.length - take})' : '';
    return '$base $head$tail';
  }

  static String subprocessFooterKo({
    required String executable,
    required List<String> arguments,
    required int exitCode,
    required Duration elapsed,
  }) {
    return '▌ ← subprocess 종료 · ${commandFingerprint(executable, arguments)} · '
        'exit=$exitCode · ${interpretExitKo(exitCode)} · '
        '${elapsed.inMilliseconds}ms';
  }
}
