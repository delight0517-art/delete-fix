import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app_delete_assistant/desktop/ui_nag_prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('projectScanMaxDepth respects lightweight flag cache', () async {
    UiNagPrefs.minimizeRamNagsCache = false;
    expect(await UiNagPrefs.projectScanMaxDepth(), 6);
  });
}
