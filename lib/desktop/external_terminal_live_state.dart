import 'package:flutter/foundation.dart';

import 'terminal_phase_progress.dart';

/// Global mirror of external Terminal.app output — even when the user runs
/// `exec bash …/term_build_*.sh` directly without starting a Delete Fix job.
class ExternalTerminalLiveState extends ChangeNotifier {
  ExternalTerminalLiveState._();
  static final ExternalTerminalLiveState instance = ExternalTerminalLiveState._();

  String? _projectLabel;
  String? _logPath;
  String _phase = '대기';
  int _donePercent = 0;
  int _remainingPercent = 100;
  final List<String> _tail = <String>[];
  DateTime? _lastLineAt;
  bool _active = false;

  String? get projectLabel => _projectLabel;
  String? get logPath => _logPath;
  String get phase => _phase;
  int get donePercent => _donePercent;
  int get remainingPercent => _remainingPercent;
  List<String> get tail => List.unmodifiable(_tail);
  DateTime? get lastLineAt => _lastLineAt;
  bool get active => _active;

  void ingestLines({
    required String projectLabel,
    required String logPath,
    required List<String> lines,
  }) {
    if (lines.isEmpty) return;
    _projectLabel = projectLabel;
    _logPath = logPath;
    _active = true;
    _lastLineAt = DateTime.now();
    for (final String raw in lines) {
      final String line = raw.trimRight();
      if (line.isEmpty) continue;
      _tail.add(line);
      while (_tail.length > 400) {
        _tail.removeAt(0);
      }
      final TerminalPhaseProgressSnapshot? snap =
          TerminalPhaseProgress.tryParseLine(line);
      if (snap != null) {
        _donePercent = snap.donePercent;
        _remainingPercent = snap.remainingPercent;
        _phase = snap.phaseSummary;
        continue;
      }
      final String? phase = _phaseFromInterestingLine(line);
      if (phase != null) _phase = phase;
    }
    notifyListeners();
  }

  void markIdle() {
    if (!_active) return;
    _active = false;
    notifyListeners();
  }

  void reset() {
    _projectLabel = null;
    _logPath = null;
    _phase = '대기';
    _donePercent = 0;
    _remainingPercent = 100;
    _tail.clear();
    _lastLineAt = null;
    _active = false;
    notifyListeners();
  }

  static String? _phaseFromInterestingLine(String line) {
    if (line.contains('flutter build')) return 'Flutter 빌드 중 (Terminal)';
    if (line.contains('Running Xcode build')) return 'Xcode 컴파일 중 (Terminal)';
    if (line.contains('앱 데이터 백업')) return '앱 데이터 백업 중 (Terminal)';
    if (line.contains('devicectl device install')) {
      return 'iPhone 설치 중 (Terminal)';
    }
    if (line.contains('BUILD SUCCEEDED') || line.contains('Built ')) {
      return '빌드 완료 · 설치 단계 (Terminal)';
    }
    if (line.contains('빌드·설치가 완료')) return '완료';
    return null;
  }
}
