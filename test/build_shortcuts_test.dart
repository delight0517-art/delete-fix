import 'package:app_delete_assistant/desktop/build_shortcut.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('BuildShortcut round-trip json', () {
    final BuildShortcut s = BuildShortcut(
      id: 'iphone_1',
      projectRoot: '/tmp/foo',
      label: 'Isle',
      platform: BuildShortcutPlatform.iphone,
      createdAtMs: 1,
    );
    final BuildShortcut? parsed =
        BuildShortcut.fromJson(s.toJson());
    expect(parsed?.id, 'iphone_1');
    expect(parsed?.platform, BuildShortcutPlatform.iphone);
  });
}
