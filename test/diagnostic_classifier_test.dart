import 'package:app_delete_assistant/desktop/diagnostic_classifier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DiagnosticClassifier', () {
    test('detects stale scroll errors from old build only', () {
      const String errors = '''
[2026-05-15T22:06:23] uncaught :: type 'bool' is not a subtype of type 'double?'  |  version=1.2.0+2605152203
ScrollPosition.restoreScrollOffset
''';
      final DiagnosticReport report = DiagnosticClassifier.analyze(
        DiagnosticInputs(
          errorsLogTail: errors,
          activeJobLog: '',
          failuresBundle: '(no matching records)',
          recentJobsSection: '',
          currentAppBuild: '1.2.0+2605152229',
        ),
      );
      expect(
        report.findings.any((DiagnosticFinding f) => f.id == 'scroll_bug_historical'),
        isTrue,
      );
      expect(
        report.findings.any((DiagnosticFinding f) => f.id == 'scroll_bug_active'),
        isFalse,
      );
    });

    test('prioritizes stuck install over stale unclean exit', () {
      const String jobs = '''
--- job 1 ---
title: 재설치
status: JobStatus.running
✓ Built build/ios/iphoneos/Runner.app
▶︎ xcrun devicectl device install app
▌ ⏳ 9분 0초 — 조용한 구간이지만 **빌드는 진행 중**
--- job 2 ---
title: 재설치
status: JobStatus.running
''';
      final DiagnosticReport report = DiagnosticClassifier.analyze(
        DiagnosticInputs(
          errorsLogTail: 'previous_run_unclean_exit phase=ios_rebuild',
          activeJobLog: '',
          failuresBundle: '',
          recentJobsSection: jobs,
          currentAppBuild: '1.2.0+2605152332',
        ),
      );
      expect(
        report.findings.any((DiagnosticFinding f) => f.id == 'ios_install_stuck'),
        isTrue,
      );
      expect(
        report.findings.any((DiagnosticFinding f) => f.id == 'ios_parallel_rebuild'),
        isTrue,
      );
      expect(report.primary?.id, 'ios_install_stuck');
    });

    test('detects successful self-build handoff', () {
      const String job = '''
✓ 빌드 완료 — /Applications/Delete Fix.app 갱신됨.
▶︎ opening Delete Fix…
''';
      final DiagnosticReport report = DiagnosticClassifier.analyze(
        DiagnosticInputs(
          errorsLogTail: '',
          activeJobLog: job,
          failuresBundle: '',
          recentJobsSection: '',
          currentAppBuild: '1.2.0+2605152229',
        ),
      );
      expect(
        report.findings.any((DiagnosticFinding f) => f.id == 'self_build_ok'),
        isTrue,
      );
    });

    test('detects Flutter CLI no supported physical device', () {
      final DiagnosticReport report = DiagnosticClassifier.analyze(
        DiagnosticInputs(
          errorsLogTail: '',
          activeJobLog: '''
▶︎ flutter install --release -d SOME-ID
No supported devices found. Checking for wireless devices...
''',
          failuresBundle: '',
          recentJobsSection: '',
          currentAppBuild: '1.2.0+2605160757',
        ),
      );
      expect(
        report.findings.any(
          (DiagnosticFinding f) => f.id == 'ios_flutter_cli_no_physical_device',
        ),
        isTrue,
      );
    });

    test('detects CoreDevice tunnel inventory from failure bundle text', () {
      final DiagnosticReport report = DiagnosticClassifier.analyze(
        DiagnosticInputs(
          errorsLogTail: '',
          activeJobLog: '',
          failuresBundle:
              '앱 목록을 불러오지 못했어요\n▌ Finder에 보여도 CoreDevice(devicectl)',
          recentJobsSection: '',
          currentAppBuild: '1.2.0+2605160757',
        ),
      );
      expect(
        report.findings.any(
          (DiagnosticFinding f) => f.id == 'ios_coredevice_tunnel_inventory',
        ),
        isTrue,
      );
    });
  });
}
