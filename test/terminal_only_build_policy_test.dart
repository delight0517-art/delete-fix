import 'package:app_delete_assistant/desktop/terminal_only_build_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TerminalOnlyBuildPolicy', () {
    test('sentinel helpers distinguish terminal handoff from local app', () {
      expect(
        TerminalOnlyBuildPolicy.macRebuildSucceeded(
          TerminalOnlyBuildPolicy.launchedInTerminalSentinel,
        ),
        isTrue,
      );
      expect(
        TerminalOnlyBuildPolicy.macRebuildProducedLocalApp(
          TerminalOnlyBuildPolicy.launchedInTerminalSentinel,
        ),
        isFalse,
      );
      expect(
        TerminalOnlyBuildPolicy.macRebuildProducedLocalApp(
          '/tmp/Runner.app',
        ),
        isTrue,
      );
      expect(TerminalOnlyBuildPolicy.macRebuildSucceeded(null), isFalse);
    });
  });
}
