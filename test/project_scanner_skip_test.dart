import 'package:app_delete_assistant/desktop/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regression test for the 2026-09-13 incident: `ProjectStore.rescan`'s
/// "user-added source root" safety-net fallback used to list every direct
/// subfolder of a custom source root and classify anything the deep scan
/// missed as an "알 수 없음" (unknown) project — without ever checking the
/// backup/archive folder-name filter the deep scan (`ProjectScanner._walk`)
/// already applies. That's how `_backup_harugirok_lib_20260830_182707`
/// (a plain backup folder) ended up showing in Delete Fix's project list.
///
/// The fix made both call sites share one function —
/// `ProjectScanner.isSkippableFolderPath` — so a folder pattern is either
/// excluded everywhere or nowhere. This test exercises that shared function
/// directly against the real folder name from the incident.
void main() {
  group('ProjectScanner.isSkippableFolderPath', () {
    test('skips the exact backup folder from the 2026-09-13 incident', () {
      expect(
        ProjectScanner.isSkippableFolderPath(
          '/Users/test-user/appDev/_backup_harugirok_lib_20260830_182707',
        ),
        isTrue,
      );
    });

    test('skips other backup/archive naming patterns', () {
      for (final String path in <String>[
        '/Users/x/appDev/_backup_risesync_20260830_185319',
        '/Users/x/appDev/Foo_backup',
        '/Users/x/appDev/Foo_bak',
        '/Users/x/appDev/Foo_old',
        '/Users/x/appDev/_archive_old_thing',
        '/Users/test-user/appDev/schedule/pomodoro/.worktrees/mac-morning-wake-block-20261113/ios',
        '/Users/test-user/Documents/Codex/2026-10-05/3/work/pomodoro-wake-fix/ios',
      ]) {
        expect(
          ProjectScanner.isSkippableFolderPath(path),
          isTrue,
          reason: path,
        );
      }
    });

    test('does not skip a real project folder that merely contains "back"', () {
      // Guard against an over-eager substring match swallowing legitimate
      // project names (e.g. a hypothetical "Feedback" or "Backcountry" app).
      expect(
        ProjectScanner.isSkippableFolderPath('/Users/x/appDev/FeedbackApp'),
        isFalse,
      );
    });

    test('does not skip the real harugirok project folder', () {
      expect(
        ProjectScanner.isSkippableFolderPath('/Users/x/appDev/harugirok'),
        isFalse,
      );
    });
  });
}
