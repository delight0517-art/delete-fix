import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/ui_nag_prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('projectScanMaxDepth respects lightweight flag cache', () async {
    UiNagPrefs.minimizeRamNagsCache = false;
    expect(await UiNagPrefs.projectScanMaxDepth(), 6);
  });
}
