import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/native_apple_build.dart';
import 'package:app_delete_assistant/desktop/native_ios_device_blueprint.dart';
import 'package:app_delete_assistant/desktop/native_ios_terminal_orchestrator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bash blocks include xcodegen and blueprint banner', () {
    final String blocks = NativeIosDeviceBlueprint.bashBlocks();
    expect(blocks, contains('_df_native_run_xcodegen_if_needed'));
    expect(blocks, contains('DF_FP_SKIP_XCODEGEN'));
    expect(blocks, contains('generic/platform=iOS'));
  });

  test('failure patterns detect device busy and blueprint markers', () {
    expect(
      failureLogLooksLikeXcodebuildDeviceBusyConnecting(
        'xcodebuild: error: Device is busy (Connecting)',
      ),
      isTrue,
    );
    expect(
      failureLogLooksLikeNativeXcodegenProject(
        '▌ blueprint · generic/platform=iOS 빌드 → devicectl 분리 설치',
      ),
      isTrue,
    );
    expect(
      failureLogLooksLikeUntrustedDeveloperOnDevice(
        'Untrusted Developer: Your device management settings do not allow',
      ),
      isTrue,
    );
  });

  test('native orchestrator body embeds blueprint', () {
    final String body = NativeIosTerminalOrchestrator.composeBashBodyForTest(
      projectRoot: '/tmp/RiseSync',
      layout: NativeXcodeLayout(
        projectPath: '/tmp/RiseSync/RiseSync.xcodeproj',
      ),
      scheme: 'RiseSync',
      derivedDataPath: '/tmp/RiseSync/build/DeleteFixNativeDerivedData',
      coreDeviceUuid: 'FF688590-6923-5264-8C92-DEA3F99775A5',
      bundleIdentifier: 'com.rogan.risesync',
    );
    expect(body, contains('_df_native_run_xcodegen_if_needed'));
    expect(body, contains('generic/platform=iOS'));
    expect(body, contains('DF_FP_SKIP_XCODEGEN'));
  });
}
