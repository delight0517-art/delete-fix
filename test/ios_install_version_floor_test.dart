import 'dart:convert';
import 'dart:io';

import 'package:app_delete_assistant/desktop/ios_install_version_floor.dart';
import 'package:flutter_test/flutter_test.dart';

String _shellQuote(String value) => "'${value.replaceAll("'", "'\\''")}'";

Future<ProcessResult> _runVersionGuard({
  required String installedShortVersion,
  required String installedBuild,
  String builtShortVersion = '1.2.0',
  String builtBuild = '10',
  bool allowSameVersion = false,
}) async {
  final Directory sandbox = await Directory.systemTemp.createTemp(
    'deletefix-version-floor-test-',
  );
  try {
    const String bundleId = 'com.example.app';
    final Directory app = Directory('${sandbox.path}/Candidate.app');
    await app.create(recursive: true);
    await File('${app.path}/Info.plist').writeAsString('''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$bundleId</string>
  <key>CFBundleShortVersionString</key><string>$builtShortVersion</string>
  <key>CFBundleVersion</key><string>$builtBuild</string>
</dict></plist>
''');

    final Directory bin = Directory('${sandbox.path}/bin');
    await bin.create();
    final File xcrun = File('${bin.path}/xcrun');
    await xcrun.writeAsString('''#!/bin/sh
while [ "\$#" -gt 0 ]; do
  if [ "\$1" = "--json-output" ]; then
    shift
    /bin/cat "\$DF_DEVICE_JSON_FIXTURE" > "\$1"
    exit \$?
  fi
  shift
done
exit 2
''');
    final ProcessResult chmod = await Process.run(
      '/bin/chmod',
      <String>['+x', xcrun.path],
    );
    if (chmod.exitCode != 0) {
      throw StateError('Could not prepare fake xcrun for the unit test.');
    }

    final File deviceApps = File('${sandbox.path}/device-apps.json');
    await deviceApps.writeAsString(
      jsonEncode(<String, Object?>{
        'apps': <Object?>[
          <String, String>{
            'bundleIdentifier': bundleId,
            'shortVersionString': installedShortVersion,
            'buildVersion': installedBuild,
          },
        ],
      }),
    );

    final String script = '''
${IosInstallVersionFloor.bashHelperBlock()}
_df_ios_install_version_floor ${_shellQuote(app.path)} 'fake-device' '$bundleId'
''';
    return await Process.run(
      '/bin/bash',
      <String>['-c', script],
      environment: <String, String>{
        ...Platform.environment,
        'PATH': '${bin.path}:${Platform.environment['PATH'] ?? ''}',
        'DF_DEVICE_JSON_FIXTURE': deviceApps.path,
        'DELETEFIX_ALLOW_SAME_VERSION': allowSameVersion ? '1' : '0',
      },
      runInShell: false,
    );
  } finally {
    await sandbox.delete(recursive: true);
  }
}

void main() {
  test('blocks a candidate below the installed marketing version', () async {
    final ProcessResult result = await _runVersionGuard(
      installedShortVersion: '1.3.0',
      installedBuild: '1',
    );

    expect(result.exitCode, 1);
    expect(result.stdout, contains('보다 낮음'));
  });

  test('allows a higher build of the same marketing version', () async {
    final ProcessResult result = await _runVersionGuard(
      installedShortVersion: '1.2.0',
      installedBuild: '9',
    );

    expect(result.exitCode, 0);
    expect(result.stdout, contains('빌드 1.2.0+10 > 기기 1.2.0+9'));
  });

  test('requires an explicit flag to reinstall the same version', () async {
    final ProcessResult blocked = await _runVersionGuard(
      installedShortVersion: '1.2.0',
      installedBuild: '10',
    );
    final ProcessResult allowed = await _runVersionGuard(
      installedShortVersion: '1.2.0',
      installedBuild: '10',
      allowSameVersion: true,
    );

    expect(blocked.exitCode, 1);
    expect(blocked.stdout, contains('명시적 재설치만'));
    expect(allowed.exitCode, 0);
    expect(allowed.stdout, contains('explicit reinstall guard'));
  });

  test('fails closed when an installed version cannot be compared', () async {
    final ProcessResult result = await _runVersionGuard(
      installedShortVersion: 'unknown',
      installedBuild: '1',
    );

    expect(result.exitCode, 1);
    expect(result.stdout, contains('비교할 수 없음'));
  });
}
