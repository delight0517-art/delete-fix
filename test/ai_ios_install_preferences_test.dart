import 'package:app_delete_assistant/ai/ios_install_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('stores unique app targets across chat turns', () async {
    const IosInstallPreference first = IosInstallPreference(
      name: 'RiseSync',
      bundleId: 'com.example.rise',
      projectRoot: '/apps/rise',
    );
    const IosInstallPreference other = IosInstallPreference(
      name: 'Pomodoro',
      bundleId: 'com.example.pomodoro',
      projectRoot: '/apps/pomodoro',
    );

    await IosInstallPreferences.add(<IosInstallPreference>[first]);
    await IosInstallPreferences.add(<IosInstallPreference>[first, other]);

    final List<IosInstallPreference> saved = await IosInstallPreferences.load();
    expect(saved.map((app) => app.bundleId), <String>[
      'com.example.rise',
      'com.example.pomodoro',
    ]);
  });
}
