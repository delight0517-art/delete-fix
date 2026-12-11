import 'package:app_delete_assistant/desktop/ios_installed_build_probe.dart';
import 'package:app_delete_assistant/desktop/ios_manual_terminal_recipe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('IosInstalledBuildProbe', () {
    test(
      'bash helper redirects devicectl stdout and normalizes build stamps',
      () {
        final String bash = IosInstalledBuildProbe.bashHelperBlock();
        expect(bash, contains('>/dev/null 2>/dev/null'));
        expect(bash, contains('_df_normalize_build_stamp'));
        expect(bash, contains('_df_build_stamps_match'));
        expect(bash, contains('re.fullmatch(r"[0-9]{1,12}"'));
      },
    );
  });

  group('orchestrator install block', () {
    test('uses stamp match and skips uninstall when backup missing', () {
      final String bash =
          IosManualTerminalRecipe.orchestratorPostBuildInstallLaunch(
            flutterQuoted: "'flutter'",
            qRunnerApp: "'/tmp/p/build/ios/iphoneos/Runner.app'",
            qDev: "'FF688590-6923-5264-8C92-DEA3F99775A5'",
            qRoot: "'/tmp/p'",
            targetBundle: 'com.isle.app.isle.dev',
          );

      expect(bash, contains('_df_build_stamps_match'));
      expect(bash, contains('업데이트 설치'));
      expect(bash, contains('데이터 백업 실패'));
      expect(bash, contains('강제 제거·재설치를 **건너뜁니다**'));
      expect(
        bash,
        isNot(
          contains('FAIL: reinstall completed but installed build is still'),
        ),
      );
    });
  });
}
