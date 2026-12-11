import 'dart:io';

import 'package:app_delete_assistant/desktop/ios_manual_terminal_recipe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // build() reads RecoveryPrefs (preserve-app-data toggle) via SharedPreferences.
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{
        'df_preserve_app_data_across_reinstall_v1': true,
      }));

  test('recipe self-corrects: aligns pbxproj, verifies build, launches what was installed', () async {
    final String recipe = await IosManualTerminalRecipe.build(
      projectRoot: '/tmp/df_fake_project',
      coreDeviceUuid: 'FF688590-6923-5264-8C92-DEA3F99775A5',
      bundleIdentifier: 'com.isle.app.isle.dev.dfbeta22',
      deviceNameHint: "Rogan's iPhone",
      siblingSuffixNote: '접미사 .dfbeta22 → com.isle.app.isle.dev.dfbeta22',
    );

    expect(recipe, contains('pbxproj bundle-ID alignment'));
    expect(recipe, contains("DF_TARGET_BUNDLE='com.isle.app.isle.dev.dfbeta22'"));
    expect(recipe, contains('trap _df_restore_pbxproj EXIT'));
    expect(recipe, contains("PlistBuddy -c 'Print :CFBundleIdentifier'"));
    expect(recipe, contains('FAIL: built bundle'));
    // Installed bundle id is parsed from the devicectl install log (awk).
    expect(recipe, contains(r"awk -F': '"));
    expect(recipe, contains('DF_INSTALLED_BUNDLE'));
    expect(recipe, contains(r'"$DF_LAUNCH_BUNDLE"'));
    expect(recipe, contains(r'DF_LAUNCH_BUNDLE="${DF_INSTALLED_BUNDLE:-$DF_PLANNED_BUNDLE}"'));
    expect(
      recipe,
      isNot(contains(r"${DF_INSTALLED_BUNDLE:-'")),
      reason: 'must not embed a single-quoted literal as default — would leak quotes into the variable',
    );

    // Preserve app data across reinstall: back up before install, restore after.
    expect(recipe, contains('_df_preserve_backup_maybe'));
    expect(recipe, contains('_df_preserve_backup'));
    expect(recipe, contains('_df_preserve_restore'));
    expect(recipe, contains('_df_preserve_run_bounded'));
    expect(recipe, contains('_df_run_install_with_progress'));
    expect(recipe, contains('DELETEFIX_PRESERVE_COPY_TIMEOUT'));
    expect(recipe, contains('DELETEFIX_PRESERVE_APP_DATA'));
    expect(recipe, contains('devicectl device copy from'));
    expect(recipe, contains('devicectl device copy to'));
    expect(
      recipe,
      contains(
        r'_df_ios_install_version_floor "$DF_APP" "$DF_DEVICE_ID" "$DF_TARGET_BUNDLE" || exit 1',
      ),
    );
    expect(
      recipe.indexOf(r'_df_ios_install_version_floor "$DF_APP"'),
      lessThan(recipe.indexOf('# --- install A: flutter install')),
    );
    final int backupAt = recipe.indexOf('\n_df_preserve_backup_maybe\n');
    expect(backupAt, greaterThanOrEqualTo(0), reason: 'backup maybe must be present when opt-in');

    // Opt-in ON in setUp → gate defaults to 1.
    expect(recipe, contains(r'${DELETEFIX_PRESERVE_APP_DATA:-1}'));

    final Directory temp = await Directory.systemTemp.createTemp('df-recipe-smoke-');
    try {
      final File f = File('${temp.path}/recipe.sh');
      await f.writeAsString('#!/bin/bash\nset -uo pipefail\n$recipe\n');
      final ProcessResult r = await Process.run('bash', <String>['-n', f.path]);
      expect(
        r.exitCode,
        0,
        reason: 'bash syntax check failed:\nstdout=${r.stdout}\nstderr=${r.stderr}',
      );
    } finally {
      await temp.delete(recursive: true);
    }
  });

  test('preserve toggle OFF bakes the gate default to 0', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'df_preserve_app_data_across_reinstall_v1': false,
    });
    final String recipe = await IosManualTerminalRecipe.build(
      projectRoot: '/tmp/df_fake_project',
      coreDeviceUuid: 'FF688590-6923-5264-8C92-DEA3F99775A5',
      bundleIdentifier: 'com.isle.app.isle.dev.dfbeta22',
    );
    expect(recipe, contains(r'${DELETEFIX_PRESERVE_APP_DATA:-0}'));
    expect(recipe, isNot(contains(r'${DELETEFIX_PRESERVE_APP_DATA:-1}')));
    // Helpers are still present (env var can re-enable at run time).
    expect(recipe, contains('_df_preserve_backup'));
  });
}
