import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/internal_error_auto_recovery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('InternalErrorAutoRecovery.analyzePendingCrash', () {
    test('detects scroll corruption and dismisses on fixed build', () {
      final BootRecoveryDecision? d =
          InternalErrorAutoRecovery.analyzePendingCrash(<String, dynamic>{
        'phase': 'uncaught_error',
        'appBuild': '1.2.0+2605152203',
        'lastUncaughtError':
            "type 'bool' is not a subtype of type 'double?' in type cast\n"
            '#0 ScrollPosition.restoreScrollOffset',
      });
      expect(d, isNotNull);
      expect(d!.dismissCrashSheet, isTrue);
      expect(d.resolveScrollNoise, isTrue);
    });

    test('ignores unrelated crashes', () {
      expect(
        InternalErrorAutoRecovery.analyzePendingCrash(<String, dynamic>{
          'phase': 'ios_rebuild',
          'lastUncaughtError': 'Lost connection to device',
        }),
        isNull,
      );
    });
  });

  group('failureLogLooksLikeScrollRestoreBoolDoubleCast', () {
    test('matches user crash bundle', () {
      expect(
        failureLogLooksLikeScrollRestoreBoolDoubleCast(
          "type 'bool' is not a subtype of type 'double?'\n"
          '#0 ScrollPosition.restoreScrollOffset',
        ),
        isTrue,
      );
    });
  });
}
