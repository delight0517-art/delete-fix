import 'package:app_delete_assistant/desktop/crash_session_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('self-build handoff is not treated as user crash', () {
    expect(
      CrashSessionTracker.previousRunLooksLikeSelfBuildHandoff(
        <String, dynamic>{
          'activeJobTitle': 'Delete Fix 최신 빌드',
          'lastUncaughtError': null,
          'lastJobLogTail': <String>[
            'flutter build macos --release',
          ],
        },
      ),
      isTrue,
    );
    expect(
      CrashSessionTracker.previousRunLooksLikeSelfBuildHandoff(
        <String, dynamic>{
          'activeJobTitle': 'Delete Fix 최신 빌드',
          'lastUncaughtError': 'Exception: compile failed',
          'lastJobLogTail': <String>['flutter build macos'],
        },
      ),
      isFalse,
    );
  });

  test('normal exit marker is limited to idle error-free sessions', () {
    final DateTime now = DateTime(2026, 10, 30, 17);
    final Map<String, dynamic> idle = <String, dynamic>{
      'phase': 'idle',
      'activeJobTitle': null,
      'lastUncaughtError': null,
      'lastHeartbeat': now
          .subtract(const Duration(seconds: 3))
          .toIso8601String(),
    };
    final Map<String, dynamic>? planned =
        CrashSessionTracker.plannedExitSession(
      idle,
      'normal_app_quit',
      onlyWhenIdle: true,
      at: now,
    );

    expect(planned?['plannedExit'], isTrue);
    expect(planned?['cleanExit'], isTrue);
    expect(planned?['plannedExitReason'], 'normal_app_quit');
    expect(
      CrashSessionTracker.previousRunLooksLikeCrash(planned!, now: now),
      isFalse,
    );
    expect(
      CrashSessionTracker.plannedExitSession(
        <String, dynamic>{
          ...idle,
          'phase': 'ios_build',
          'activeJobTitle': 'iPhone Terminal build',
        },
        'normal_app_quit',
        onlyWhenIdle: true,
        at: now,
      ),
      isNull,
    );
    expect(
      CrashSessionTracker.plannedExitSession(
        <String, dynamic>{...idle, 'lastUncaughtError': 'build failed'},
        'normal_app_quit',
        onlyWhenIdle: true,
        at: now,
      ),
      isNull,
    );
  });
}
