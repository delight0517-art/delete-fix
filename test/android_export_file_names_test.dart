import 'package:app_delete_assistant/desktop/build_artifact_paths.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});

  test('android export stems disambiguate duplicate leaf folders', () {
    const String first =
        '/Users/test-user/Desktop/appDev/library-content-sns/11Isle_SNS_contorl/isle';
    const String second =
        '/Users/test-user/Desktop/appDev/library-content-sns/11-1Isle_Original/isle';

    final String a = BuildArtifactPaths.androidExportFileStem(first);
    final String b = BuildArtifactPaths.androidExportFileStem(second);

    expect(a, isNot(b));
    expect(a, startsWith('isle_11Isle_SNS_contorl_'));
    expect(b, startsWith('isle_11-1Isle_Original_'));
  });

  test('android export paths keep apk and aab suffixes', () async {
    const String root =
        '/Users/test-user/Desktop/appDev/library-content-sns/11Isle_SNS_contorl/isle';

    final String apk = await BuildArtifactPaths.androidKakaoExportApkPath(
      root,
      versionLabel: '1.6.0+308',
    );
    final String aab = await BuildArtifactPaths.androidPlayStoreExportAabPath(
      root,
      localeCode: 'ko',
      versionLabel: '1.6.0+308',
    );

    expect(apk, endsWith('_1.6.0_308_카톡용.apk'));
    expect(aab, endsWith('_1.6.0_308_playstore_ko.aab'));
    expect(apk, contains('isle_11Isle_SNS_contorl_'));
    expect(aab, contains('isle_11Isle_SNS_contorl_'));
  });
}
