import 'dart:convert';

import 'package:app_delete_assistant/desktop/android_aab_path_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('default path ignores mistaken apk last export for AAB', () async {
    const String root =
        '/Users/test-user/Desktop/appDev/library-content-sns/11Isle_SNS_contorl/isle';
    SharedPreferences.setMockInitialValues(<String, Object>{
      'android_last_export_aab_map_v1': jsonEncode(<String, String>{
        root: '/tmp/wrong_from_old_run.apk',
      }),
    });

    final String path = await AndroidAabPathGate.defaultExportAabPath(root);

    expect(path, endsWith('.aab'));
    expect(path, isNot(contains('wrong_from_old_run.apk')));
  });
}
