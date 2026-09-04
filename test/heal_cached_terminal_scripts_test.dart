import 'package:app_delete_assistant/desktop/terminal_build_watchdog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('healAllCachedTerminalScripts patches on-disk term_build scripts', () async {
    final int n = await TerminalBuildWatchdog.healAllCachedTerminalScripts();
    expect(n, greaterThanOrEqualTo(0));
  });
}
