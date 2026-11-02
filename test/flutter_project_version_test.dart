import 'dart:io';

import 'package:app_delete_assistant/desktop/flutter_project_version.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('df_version_test_');
  });

  tearDown(() async {
    if (await tmp.exists()) {
      await tmp.delete(recursive: true);
    }
  });

  test('auto-syncs pubspec from app_version.dart', () async {
    await File('${tmp.path}/pubspec.yaml').writeAsString('''
name: demo
version: 1.0.1+2
''');
    await Directory('${tmp.path}/lib/core').create(recursive: true);
    await File('${tmp.path}/lib/core/app_version.dart').writeAsString('''
const String macAppVersion = '1.0.3';
const int macAppBuildNumber = 3;
const String iosAppVersion = '1.0.3';
const int iosAppBuildNumber = 5;
''');
    final List<String> log = <String>[];
    final FlutterVersionAlignResult r =
        await ensureFlutterReleaseVersionsAligned(
          projectRoot: tmp.path,
          platform: FlutterVersionPlatform.ios,
          log: log.add,
        );
    expect(r.hadMismatch, isTrue);
    expect(r.syncedPubspec, isTrue);
    expect(r.flags.fullVersion, '1.0.3+5');
    final String pub = await File('${tmp.path}/pubspec.yaml').readAsString();
    expect(pub, contains('version: 1.0.3+5'));
    expect(
      flutterIosReleaseBuildArgs(r.flags),
      containsAll(<String>['--build-name', '1.0.3', '--build-number', '5']),
    );
  });

  test('macos prefers mac constants', () async {
    await File('${tmp.path}/pubspec.yaml').writeAsString('''
name: demo
version: 1.0.0+1
''');
    await Directory('${tmp.path}/lib/core').create(recursive: true);
    await File('${tmp.path}/lib/core/app_version.dart').writeAsString('''
const String macAppVersion = '2.0.0';
const int macAppBuildNumber = 5;
''');
    final FlutterVersionAlignResult r =
        await ensureFlutterReleaseVersionsAligned(
          projectRoot: tmp.path,
          platform: FlutterVersionPlatform.macos,
          log: (_) {},
        );
    expect(r.flags.fullVersion, '2.0.0+5');
    expect(
      await File('${tmp.path}/pubspec.yaml').readAsString(),
      contains('version: 2.0.0+5'),
    );
  });
}
