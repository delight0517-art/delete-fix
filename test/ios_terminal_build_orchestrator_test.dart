import 'package:app_delete_assistant/desktop/ios_manual_terminal_recipe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('IosManualTerminalRecipe.orchestratorPostBuildInstallLaunch', () {
    test('includes framework resign and signature install recovery', () {
      final String bash =
          IosManualTerminalRecipe.orchestratorPostBuildInstallLaunch(
            flutterQuoted: "'flutter'",
            qRunnerApp: "'/tmp/p/build/ios/iphoneos/Runner.app'",
            qDev: "'FF688590-6923-5264-8C92-DEA3F99775A5'",
            qRoot: "'/tmp/p'",
            targetBundle: 'com.rogan.everytimeReminder',
          );

      expect(bash, contains('_df_resign_embedded_frameworks'));
      expect(bash, contains('_df_ios_signature_install_recovery'));
      expect(bash, contains('_df_install_log_looks_like_invalid_signature'));
      expect(bash, contains('_df_build_stamps_match'));
      expect(bash, contains('>/dev/null 2>/dev/null'));
      expect(
        bash,
        contains('_df_install_log_looks_like_invalid_signature; then'),
        reason: 'signature recovery must be gated — orphan fi breaks bash -n',
      );
      expect(bash, contains('DF_INSTALL_EXIT'));
      expect(bash, contains('_df_run_install_with_progress'));
      expect(
        bash,
        isNot(contains(r'2>&1 | tee "$DF_INSTALL_LOG"')),
        reason:
            'legacy raw devicectl install bypasses stall guard and ios-deploy fallback',
      );
      expect(bash, contains('_df_preserve_backup_maybe'));
      expect(bash, contains('_df_progress_emit'));
      expect(
        bash,
        contains('DF_TARGET_BUNDLE=\${DF_TARGET_BUNDLE:-'),
        reason:
            'default must be unquoted so shell quotes are not stored in the variable',
      );
      expect(
        bash,
        isNot(contains('DF_TARGET_BUNDLE="\${DF_TARGET_BUNDLE:-')),
        reason:
            'double-quoted default leaks literal single quotes into DF_TARGET_BUNDLE',
      );
      expect(bash, contains('target 번들 ID 쉘 따옴표 아티팩트 제거'));
    });
  });
}
