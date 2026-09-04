import 'package:app_delete_assistant/desktop/ios_rebuild_survival.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('IosRebuildSurvival.looksLikeMacKilledDuringIosRebuild', () {
    test('true when ios_rebuild phase and no uncaught error', () {
      expect(
        IosRebuildSurvival.looksLikeMacKilledDuringIosRebuild(<String, dynamic>{
          'phase': 'ios_rebuild',
          'lastUncaughtError': null,
        }),
        isTrue,
      );
    });

    test('false when Dart error present', () {
      expect(
        IosRebuildSurvival.looksLikeMacKilledDuringIosRebuild(<String, dynamic>{
          'phase': 'ios_rebuild',
          'lastUncaughtError': 'Exception: build failed',
        }),
        isFalse,
      );
    });

    test('false for idle phase', () {
      expect(
        IosRebuildSurvival.looksLikeMacKilledDuringIosRebuild(<String, dynamic>{
          'phase': 'idle',
          'lastUncaughtError': null,
        }),
        isFalse,
      );
    });
  });
}
