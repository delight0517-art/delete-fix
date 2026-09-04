import 'agent_live_context.dart';
import 'app_activity_console.dart';
import 'jobs.dart';
import 'terminal_phase_progress.dart';

/// Mirrors external Terminal.app output into the job drawer + in-app console.
abstract final class ExternalTerminalLogMirror {
  ExternalTerminalLogMirror._();

  static void mirrorLines(
    Job job,
    List<String> lines, {
    bool lightHandoff = false,
    String? terminalLogPath,
    String? projectRoot,
  }) {
    if (lines.isEmpty) return;
    AgentLiveContext.noteTerminalLines(
      lines: lines,
      terminalLogPath: terminalLogPath,
      projectRoot: projectRoot ?? job.subtitle,
    );
    for (final String raw in lines) {
      final String line = raw.trimRight();
      if (line.isEmpty) continue;
      if (lightHandoff && !_isInteresting(line)) continue;

      job.appendLine('│ $line', fromChild: true);
      AppActivityConsole.instance.log(
        line,
        tag: lightHandoff ? 'Terminal†' : 'Terminal',
      );

      final String? status = _statusFromLine(line);
      if (status != null) {
        job.setExternalTerminalMonitor(active: true, phase: status);
      }

      final TerminalPhaseProgressSnapshot? progress =
          TerminalPhaseProgress.tryParseLine(line);
      if (progress != null) {
        job.setTerminalProgress(
          donePercent: progress.donePercent,
          remainingPercent: progress.remainingPercent,
          label: progress.label,
        );
        job.setExternalTerminalMonitor(
          active: true,
          phase: progress.phaseSummary,
        );
      }
    }
  }

  static bool _isInteresting(String line) {
    final String l = line.toLowerCase();
    if (line.contains(TerminalPhaseProgress.linePrefix)) return true;
    if (line.contains('Error:') || line.contains('error:')) return true;
    if (line.contains('BUILD FAILED') || line.contains('BUILD SUCCEEDED')) {
      return true;
    }
    if (line.contains('Built ') || line.contains('Installing')) return true;
    if (line.contains('devicectl')) return true;
    if (line.contains('flutter build')) return true;
    if (line.contains('Running Xcode build')) return true;
    if (line.contains('No such file or directory')) return true;
    if (l.contains('fatal') || l.contains('failed')) return true;
    if (line.contains('✓') || line.contains('✗')) return true;
    return false;
  }

  static String? _statusFromLine(String line) {
    if (line.contains('flutter build')) return 'Flutter 빌드 중 (Terminal)';
    if (line.contains('Running Xcode build')) {
      return 'Xcode 컴파일 중 (Terminal)';
    }
    if (line.contains('앱 데이터 백업')) return '앱 데이터 백업 중 (Terminal)';
    if (line.contains(TerminalPhaseProgress.linePrefix)) return null;
    if (line.contains('devicectl device install')) {
      return 'iPhone 설치 중 (Terminal)';
    }
    if (line.contains('Error:') || line.contains('BUILD FAILED')) {
      return 'Terminal · 컴파일 오류';
    }
    if (line.contains('BUILD SUCCEEDED') || line.contains('Built ')) {
      return 'Terminal · 빌드 완료 단계';
    }
    return null;
  }
}
