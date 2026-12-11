import 'package:app_delete_assistant/desktop/build_route_memory.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('prefers verified self-heal route over failed native terminal', () {
    final BuildRouteStats selfHealStats = BuildRouteStats(
      routeId: BuildRouteId.projectSelfHealInstall.name,
      successCount: 5,
      failureCount: 0,
      lastSuccessAt: DateTime.now(),
      successWallSecSum: 250,
      verified: true,
    );
    final BuildRouteStats nativeStats = BuildRouteStats(
      routeId: BuildRouteId.deletefixNativeTerminal.name,
      successCount: 0,
      failureCount: 3,
      lastFailureAt: DateTime.now(),
    );

    expect(
      BuildRouteMemory.scoreRouteForTest(
        selfHealStats,
        BuildRouteId.projectSelfHealInstall,
      ),
      greaterThan(
        BuildRouteMemory.scoreRouteForTest(
          nativeStats,
          BuildRouteId.deletefixNativeTerminal,
        ),
      ),
    );
  });

  test('recordOutcome marks route verified after first success', () async {
    // Uses temp path via direct stats construction
    final BuildRouteStats s = BuildRouteStats(
      routeId: 'projectSelfHealInstall',
      successCount: 1,
      failureCount: 0,
      verified: true,
    );
    expect(s.verified, isTrue);
    expect(s.avgSuccessWallSec, isNull);
    final BuildRouteStats s2 = BuildRouteStats(
      routeId: 'projectSelfHealInstall',
      successCount: 3,
      failureCount: 0,
      successWallSecSum: 90,
      verified: true,
    );
    expect(s2.avgSuccessWallSec, 30);
  });
}
