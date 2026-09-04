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
}
