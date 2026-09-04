import 'package:app_delete_assistant/desktop/ios_install_stall_guard.dart';
import 'package:app_delete_assistant/desktop/ios_native_dep_tier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('detects misleading build heartbeat after Runner.app built', () {
    const String log = '''
✓ Built build/ios/iphoneos/Runner.app
▶︎ xcrun devicectl device install app
▌ ⏳ 8분 — **빌드는 진행 중**
''';
    expect(IosInstallStallGuard.logLooksLikeStuckInstallMisreportedAsBuild(log),
        isTrue);
  });

  test('install timeout scales with last success', () {
    expect(
      IosInstallStallGuard.recommendedInstallTimeoutSeconds(
        lastSuccessTotalSeconds: 75,
      ),
      225,
    );
  });

  test('fast upgrade install does not shrink timeout below tier floor', () {
    expect(
      IosInstallStallGuard.recommendedInstallTimeoutSeconds(
        lastInstallOnlySeconds: 10,
      ),
      300,
    );
    expect(
      IosInstallStallGuard.recommendedInstallTimeoutSeconds(
        lastInstallOnlySeconds: 10,
        tier: IosNativeDepTier.light,
      ),
      240,
    );
    expect(
      IosInstallStallGuard.recommendedInstallTimeoutSeconds(
        lastInstallOnlySeconds: 120,
      ),
      300,
    );
  });
}
