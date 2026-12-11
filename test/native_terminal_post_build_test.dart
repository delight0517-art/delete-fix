import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/native_terminal_post_build.dart';

void main() {
  test('Mac post-build deploys to /Applications with version verify', () {
    final String body = NativeTerminalPostBuild.shellAfterBuild(
      derivedDataPath: '/tmp/proj/build/DeleteFixNativeDerivedData',
      iosDestination: false,
      preferredAppBaseName: '4VPN',
    );
    expect(body, contains('Mac 자동 배포'));
    expect(body, contains('killall'));
    expect(body, contains('osascript'));
    expect(body, contains('/Applications/'));
    expect(body, contains('lsregister'));
    expect(body, contains('CFBundleVersion'));
    expect(body, contains('Application Support'));
    expect(body, contains('Library 데이터는 유지'));
  });

  test('iPhone post-build version guard runs before devicectl install', () {
    final String body = NativeTerminalPostBuild.shellAfterBuild(
      derivedDataPath: '/tmp/proj/build/DeleteFixNativeDerivedData',
      iosDestination: true,
      preferredAppBaseName: 'Example',
    );

    final int guard = body.indexOf(
      r'_df_ios_install_version_floor "$DF_APP" "$DF_DEV" "$DF_BUNDLE"',
    );
    final int install = body.indexOf('xcrun devicectl device install app');
    expect(guard, greaterThanOrEqualTo(0));
    expect(install, greaterThan(guard));
  });
}
