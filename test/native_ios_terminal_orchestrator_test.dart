import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/native_apple_build.dart';
import 'package:app_delete_assistant/desktop/native_ios_terminal_orchestrator.dart';

void main() {
  test('compose bash includes xcodebuild and devicectl', () {
    final String body = NativeIosTerminalOrchestrator.composeBashBodyForTest(
      projectRoot: '/tmp/MyApp',
      layout: NativeXcodeLayout(projectPath: '/tmp/MyApp/MyApp.xcodeproj'),
      scheme: 'MyApp',
      derivedDataPath: '/tmp/MyApp/build/DeleteFixNativeDerivedData',
      coreDeviceUuid: 'DEVICE-UUID',
      bundleIdentifier: 'com.example.myapp',
    );
    expect(body, contains('xcodebuild -project'));
    expect(body, contains('DerivedData active'));
    expect(body, contains('_DF_DD_ACTIVE'));
    expect(body, contains('_df_native_promote_legacy_run_to_active'));
    expect(body, contains('DELETEFIX_NATIVE_CONFIGURATION'));
    expect(body, contains('deletefix_guard_project_path'));
    expect(body, isNot(contains('run_20')));
    expect(body, contains('scheme=MyApp'));
    expect(body, contains('-scheme'));
    expect(body, contains('generic/platform=iOS'));
    expect(body, contains('df_run_with_build_watchdog'));
    expect(body, contains('Delete Fix watchdog'));
    expect(body, contains('devicectl device install app'));
    expect(body, contains('devicectl device process launch'));
    expect(body, contains('com.example.myapp'));
    expect(body, contains('xcodebuild 실패'));
    expect(body, isNot(contains('YOUR.app')));
    expect(body, contains('DF_LAUNCH_BUNDLE'));
    expect(body, contains('_df_warm_coredevice_tunnel'));
    expect(body, contains('_df_install_ios_deploy_fallback_if_needed'));
    expect(body, contains('_df_try_ios_deploy_install'));
    expect(body, contains('_df_devicectl_launch_bounded'));
  });

  test('version floor runs before native device installation', () {
    final String body = NativeIosTerminalOrchestrator.composeBashBodyForTest(
      projectRoot: '/tmp/MyApp',
      layout: NativeXcodeLayout(projectPath: '/tmp/MyApp/MyApp.xcodeproj'),
      scheme: 'MyApp',
      derivedDataPath: '/tmp/MyApp/build/DeleteFixNativeDerivedData',
      coreDeviceUuid: 'DEVICE-UUID',
      bundleIdentifier: 'com.example.myapp',
    );

    final int guard = body.indexOf(
      r'_df_ios_install_version_floor "$APP" "$DF_DEVICE_ID" "$DF_TARGET_BUNDLE"',
    );
    final int install = body.indexOf('xcrun devicectl device install app');
    expect(guard, greaterThanOrEqualTo(0));
    expect(install, greaterThan(guard));
  });

  test(
    'selected extension bundle resolves to the built host for install and launch',
    () {
      final String body = NativeIosTerminalOrchestrator.composeBashBodyForTest(
        projectRoot: '/tmp/Pomodoro',
        layout: NativeXcodeLayout(
          projectPath: '/tmp/Pomodoro/Pomodoro.xcodeproj',
        ),
        scheme: 'PomodoroCage',
        derivedDataPath: '/tmp/Pomodoro/build/DeleteFixNativeDerivedData',
        coreDeviceUuid: 'DEVICE-UUID',
        bundleIdentifier: 'com.rogan.pomodorocage.screentime',
      );

      final int normalize = body.indexOf('DF_BUILT_APP_BUNDLE=');
      final int guard = body.indexOf(
        r'_df_ios_install_version_floor "$APP" "$DF_DEVICE_ID" "$DF_TARGET_BUNDLE"',
      );
      final int install = body.indexOf(r'_df_install_route_execute "$APP"');
      final int launch = body.indexOf(r'DF_PLANNED_BUNDLE="$DF_TARGET_BUNDLE"');

      expect(body, contains('com.rogan.pomodorocage.screentime'));
      expect(body, contains(r'"$DF_BUILT_APP_BUNDLE."*'));
      expect(body, contains(r'DF_TARGET_BUNDLE="$DF_BUILT_APP_BUNDLE"'));
      expect(normalize, greaterThanOrEqualTo(0));
      expect(guard, greaterThan(normalize));
      expect(install, greaterThan(guard));
      expect(launch, greaterThan(install));
    },
  );

  test('compose bash self-heals stale parallelizeTargets YES at runtime', () {
    final String body = NativeIosTerminalOrchestrator.composeBashBodyForTest(
      projectRoot: '/tmp/MyApp',
      layout: NativeXcodeLayout(projectPath: '/tmp/MyApp/MyApp.xcodeproj'),
      scheme: 'MyApp',
      derivedDataPath: '/tmp/MyApp/build/DeleteFixNativeDerivedData',
      coreDeviceUuid: 'DEVICE-UUID',
      bundleIdentifier: 'com.example.myapp',
    );
    expect(body, contains('_df_xc_speed_sanitize'));
    expect(body, isNot(contains('_DF_XC_SPEED="-parallelizeTargets YES')));
  });

  test('compose bash forces ENABLE_DEBUG_DYLIB=NO on the Debug fast-path '
      '(2026-09-13 harugirok "즉시 종료" fix, generalized to every native '
      'Xcode project Delete Fix builds)', () {
    final String body = NativeIosTerminalOrchestrator.composeBashBodyForTest(
      projectRoot: '/tmp/MyApp',
      layout: NativeXcodeLayout(projectPath: '/tmp/MyApp/MyApp.xcodeproj'),
      scheme: 'MyApp',
      derivedDataPath: '/tmp/MyApp/build/DeleteFixNativeDerivedData',
      coreDeviceUuid: 'DEVICE-UUID',
      bundleIdentifier: 'com.example.myapp',
    );
    // Only applied inside the Debug-configuration branch of the script —
    // must sit next to the other Debug-only speed flags, not unconditionally.
    expect(
      body,
      contains(
        '_DF_XC_SPEED="-parallelizeTargets COMPILER_INDEX_STORE_ENABLE=NO '
        '-jobs \$_DF_JOBS ENABLE_DEBUG_DYLIB=NO"',
      ),
    );
  });

  test('compose bash omits preserve by default (faster install path)', () {
    final String body = NativeIosTerminalOrchestrator.composeBashBodyForTest(
      projectRoot: '/tmp/MyApp',
      layout: NativeXcodeLayout(projectPath: '/tmp/MyApp/MyApp.xcodeproj'),
      scheme: 'MyApp',
      derivedDataPath: '/tmp/MyApp/build/DeleteFixNativeDerivedData',
      coreDeviceUuid: 'DEVICE-UUID',
      bundleIdentifier: 'com.example.myapp',
    );
    expect(body, contains('앱 데이터 백업 끔'));
    expect(body, isNot(contains('_df_preserve_backup_maybe')));
    expect(body, isNot(contains('_df_preserve_restore')));
    expect(body, contains('_df_progress_emit()'));
    expect(
      body.indexOf('_df_progress_emit()'),
      lessThan(body.indexOf('_df_install_route_execute')),
    );
  });

  test('compose bash preserves app data when opt-in', () {
    final String body = NativeIosTerminalOrchestrator.composeBashBodyForTest(
      projectRoot: '/tmp/MyApp',
      layout: NativeXcodeLayout(projectPath: '/tmp/MyApp/MyApp.xcodeproj'),
      scheme: 'MyApp',
      derivedDataPath: '/tmp/MyApp/build/DeleteFixNativeDerivedData',
      coreDeviceUuid: 'DEVICE-UUID',
      bundleIdentifier: 'com.example.myapp',
      preserveAppData: true,
    );
    expect(body, contains('_df_preserve_backup_maybe'));
    expect(body, contains('_df_preserve_restore'));
    expect(body, contains('DELETEFIX_PRESERVE_APP_DATA'));
    expect(
      body.indexOf('\n_df_preserve_restore\n'),
      greaterThan(body.indexOf('_df_record_install_route_json')),
    );
  });
}
