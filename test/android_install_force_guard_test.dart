import 'package:app_delete_assistant/desktop/android_adb_force_install.dart';
import 'package:app_delete_assistant/desktop/android_build_busy_guard.dart';
import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('embedBlock excludes own project slug from busy probe', () {
    final String block =
        AndroidBuildBusyGuard.embedBlock(projectSlug: '56JobandInterest');
    expect(block, contains("DF_PROJECT_SLUG='56JobandInterest'"));
    expect(block, contains(r'term_apk_${DF_PROJECT_SLUG}'));
    expect(block, contains('cap=90'));
    expect(block, contains('_df_term_script_log_stale'));
    expect(block, contains('DF_TERM_LOG_STALE_SEC=120'));
    expect(block, isNot(contains('30s 대기 (is-build-busy)')));
  });

  test('failureLogLooksLikeAndroidBuildBusyWaitAborted', () {
    expect(
      failureLogLooksLikeAndroidBuildBusyWaitAborted(
        '15s 대기 (0/90s)\nbusy: other term_build_ script\n',
      ),
      isTrue,
    );
    expect(
      failureLogLooksLikeAndroidBuildBusyWaitAborted(
        '15s 대기 (0/90s)\n[SOP 1] 빌드 idle\nflutter build apk\n',
      ),
      isFalse,
    );
  });

  test('guaranteedInstallBlock uninstall fallback', () {
    final String block = AndroidAdbForceInstall.guaranteedInstallBlock();
    expect(block, contains('adb guaranteed install'));
    expect(block, contains('uninstall'));
    expect(block, contains('wait-for-device'));
  });

  test('failureLogLooksLikeAndroidBuildBusyWaitStuck', () {
    expect(
      failureLogLooksLikeAndroidBuildBusyWaitStuck(
        '▌ Delete Fix self-heal: 다른 빌드/설치 진행 중 — 30s 대기 (is-build-busy)',
      ),
      isTrue,
    );
  });
}
