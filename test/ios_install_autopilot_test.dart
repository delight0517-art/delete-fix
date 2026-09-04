import 'package:app_delete_assistant/desktop/ios_install_autopilot.dart';
import 'package:app_delete_assistant/desktop/ios_install_stall_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('stall autopilot threshold scales with last success', () {
    expect(
      IosInstallStallGuard.stallAutopilotSeconds(lastSuccessWallSeconds: 130),
      52,
    );
    expect(
      IosInstallStallGuard.stallAutopilotSeconds(lastSuccessWallSeconds: 31),
      40,
    );
    expect(IosInstallAutopilot.maxInstallAttempts, greaterThanOrEqualTo(5));
  });
}
