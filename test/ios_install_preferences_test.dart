import 'package:app_delete_assistant/ai/ios_install_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test(
    'resolves a remembered project only for one exact bundle mapping',
    () async {
      await IosInstallPreferences.add(const <IosInstallPreference>[
        IosInstallPreference(
          name: 'Target app',
          bundleId: 'com.example.target',
          projectRoot: '/projects/target',
        ),
        IosInstallPreference(
          name: 'Other app',
          bundleId: 'com.example.other',
          projectRoot: '/projects/other',
        ),
      ]);

      expect(
        await IosInstallPreferences.uniqueProjectRootForBundleId(
          'com.example.target',
        ),
        '/projects/target',
      );
      expect(
        await IosInstallPreferences.uniqueProjectRootForBundleId(
          'com.example.missing',
        ),
        isNull,
      );
    },
  );

  test(
    'refuses to guess when one bundle ID has multiple source projects',
    () async {
      await IosInstallPreferences.add(const <IosInstallPreference>[
        IosInstallPreference(
          name: 'Target app',
          bundleId: 'com.example.target',
          projectRoot: '/projects/target-a',
        ),
        IosInstallPreference(
          name: 'Target app copy',
          bundleId: 'com.example.target',
          projectRoot: '/projects/target-b',
        ),
      ]);

      expect(
        await IosInstallPreferences.uniqueProjectRootForBundleId(
          'com.example.target',
        ),
        isNull,
      );
    },
  );
}
