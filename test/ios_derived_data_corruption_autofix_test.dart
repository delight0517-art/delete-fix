import 'package:app_delete_assistant/desktop/ios_derived_data_corruption_autofix.dart';
import 'package:app_delete_assistant/desktop/ios_terminal_build_orchestrator.dart';
import 'package:app_delete_assistant/desktop/terminal_autofix_wrapper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('matches Isle disk I/O DerivedData log', () {
    const String log = r'''
Error (Xcode): error: accessing build database "/Users/test-user/Library/Developer/Xcode/DerivedData/Runner-cpmiydiehflvcddgzlxutcxtfzkd/Build/Intermediates.noindex/XCBuildData/build.db": disk I/O error
Swift Compiler Error (Xcode): Mkdtemp(/Users/test-user/Library/Developer/Xcode/DerivedData/Runner-cpmiydiehflvcddgzlxutcxtfzkd/Build/Intermediates.noindex/Pods.build/Release-iphoneos/flutter_inappwebview: No such file or directory (2)
''';
    expect(IosDerivedDataCorruptionAutofix.matches(log), isTrue);
  });

  test('terminal autofix wrapper embeds deriveddata python', () {
    final String script = TerminalAutofixWrapper.compose(
      preamble: '#!/bin/bash\n',
      setOptions: 'set -uo pipefail',
      body: 'echo build',
      projectRoot: '/tmp/p',
      logPath: '/tmp/log',
      scriptKindKo: 'test',
    );
    expect(script, contains('deriveddata-autofix'));
    expect(script, contains('ModuleCache.noindex'));
  });

  test('orchestrator body includes xcodebuild peer wait before flutter build', () {
    expect(
      IosDerivedDataCorruptionAutofix.bashPreFlutterBuildWaitSnippet,
      contains('_df_wait_peer_xcodebuild'),
    );
  });
}
