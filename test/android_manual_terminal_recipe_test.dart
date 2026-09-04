import 'dart:io';

import 'package:app_delete_assistant/desktop/android_manual_terminal_recipe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('buildDeviceInstallRecipe runs inline block (never exec to stale cache)', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final String recipe = await AndroidManualTerminalRecipe.buildDeviceInstallRecipe(
      projectRoot: '/tmp/df_fake_mobile',
      adbSerial: 'LMQ630NTKK7VWAAOBG',
      applicationId: 'com.sixcleanroom.six_clean_room',
      exportApkPath: '/tmp/df_fake_mobile_export/mobile_kakao.apk',
    );

    final List<String> activeLines = recipe
        .split('\n')
        .where((String l) {
          final String t = l.trimLeft();
          return !t.startsWith('#') && t.isNotEmpty;
        })
        .toList();
    final bool hasActiveExecToCache = activeLines.any((String l) =>
        l.contains('exec bash') && l.contains('term_apk_'));
    expect(
      hasActiveExecToCache,
      isFalse,
      reason: 'recipe must not exec to the cached term_apk_*.sh — that script may '
          'be from an older Delete Fix build and would skip the inline verification.\n'
          '---recipe---\n$recipe\n---end---',
    );

    expect(recipe, contains('>> [SOP 0] flutter devices'),
        reason: 'inline block must include SOP device check');
    expect(recipe, contains('adb guaranteed install'),
        reason: 'inline block must use adb guaranteed install');
    expect(recipe, contains(r'flutter') /* the resolved bin path will end with /flutter */);
    expect(recipe, contains('build apk --release'));
    expect(recipe, contains("PACKAGE_ID='com.sixcleanroom.six_clean_room'"));
    expect(recipe, contains("ADB_SERIAL='LMQ630NTKK7VWAAOBG'"));

    final File f = File('${Directory.systemTemp.path}/df_android_recipe_smoke.sh');
    await f.writeAsString('#!/bin/bash\nset -uo pipefail\n$recipe\n');
    final ProcessResult r = await Process.run('bash', <String>['-n', f.path]);
    expect(
      r.exitCode,
      0,
      reason: 'bash syntax check failed:\nstdout=${r.stdout}\nstderr=${r.stderr}',
    );
  });
}
