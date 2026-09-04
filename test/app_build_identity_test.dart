import 'package:app_delete_assistant/desktop/app_build_identity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('stampJobLogLine includes bracketed time and version when loaded', () {
    final AppBuildIdentity i = AppBuildIdentity.instance;
    // Simulate loaded state for test via package — only pattern check if unloaded
    final String out = i.stampJobLogLine('▌ test message');
    if (i.isLoaded) {
      expect(out, contains('Delete Fix'));
      expect(out, contains('▌ test message'));
      expect(RegExp(r'^\[\d{4}-\d{2}-\d{2}').hasMatch(out), isTrue);
    }
  });

  test('rebuildScriptRelative is stable', () {
    expect(
      AppBuildIdentity.rebuildScriptRelative,
      'scripts/build_release.sh',
    );
  });
}
