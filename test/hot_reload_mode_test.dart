import 'package:flutter_test/flutter_test.dart';
import 'package:app_delete_assistant/desktop/hot_reload_mode.dart';

void main() {
  test('hot-reload safe mode is opt-in at compile time', () {
    const bool expected = bool.fromEnvironment(
      'EXPECT_HOT_RELOAD_SAFE_SESSION',
    );
    expect(deleteFixHotReloadSafeSession, expected);
  });
}
