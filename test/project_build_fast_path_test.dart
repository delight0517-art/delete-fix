import 'dart:io';

import 'package:app_delete_assistant/desktop/project_build_fast_path.dart';
import 'package:app_delete_assistant/desktop/self_heal_remedy_ledger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('df_fast_path_');
  });

  tearDown(() async {
    if (await tmp.exists()) {
      await tmp.delete(recursive: true);
    }
  });

  test('record and load profile fingerprints', () async {
    final File pubLock = File('${tmp.path}/pubspec.lock');
    await pubLock.writeAsString('lock v1\n');
    final Directory ios = Directory('${tmp.path}/ios');
    await ios.create(recursive: true);
    await File('${ios.path}/Podfile.lock').writeAsString('pods v1\n');

    await ProjectBuildFastPath.recordIosTerminalSuccess(
      projectRoot: tmp.path,
      bundleId: 'com.test.app',
      deviceId: 'DEVICE-UUID',
      builtVersion: '42',
    );

    final profile = await ProjectBuildFastPath.loadProfile(
      projectRoot: tmp.path,
      bundleId: 'com.test.app',
      platform: 'ios',
    );
    expect(profile, isNotNull);
    expect(profile!.successCount, 1);
    expect(profile.builtVersion, '42');
    expect(profile.pubspecLockSha256, isNotEmpty);
  });

  test('bash embed skips pub when lock unchanged', () async {
    final File pubLock = File('${tmp.path}/pubspec.lock');
    await pubLock.writeAsString('same\n');
    await ProjectBuildFastPath.recordIosTerminalSuccess(
      projectRoot: tmp.path,
      bundleId: 'com.test.app',
      deviceId: 'DEV1',
    );

    final String bash = await ProjectBuildFastPath.bashEmbedBlock(
      projectRoot: tmp.path,
      bundleId: 'com.test.app',
      deviceId: 'DEV1',
    );
    expect(bash, contains('DF_FP_SKIP_PUB_GET=1'));
    expect(bash, contains('DF_FP_SKIP_TUNNEL_HEAVY=1'));
  });

  test('project key matches remedy ledger', () async {
    expect(
      SelfHealRemedyLedger.projectKey('/tmp/foo'),
      SelfHealRemedyLedger.projectKey('/tmp/foo'),
    );
  });
}
