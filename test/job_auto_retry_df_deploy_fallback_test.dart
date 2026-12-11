import 'dart:convert';
import 'dart:io';

import 'package:app_delete_assistant/desktop/iphone_storage_probe.dart';
import 'package:app_delete_assistant/desktop/job_auto_retry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('findDfDeployProjectNameForRoot', () {
    test('matches registered project root with or without trailing slash', () {
      final Directory tempDir =
          Directory.systemTemp.createTempSync('df_deploy_manifest_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final File manifest = File('${tempDir.path}/projects.json');
      manifest.writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'version': 1,
          'projects': <String, dynamic>{
            'detox': <String, dynamic>{
              'rootPath':
                  '/Users/test-user/appDev/library-content-sns/11Isle_SNS_contorl/isle',
              'platform': 'ios',
            },
            'risesync': <String, dynamic>{
              'rootPath': '/Users/test-user/appDev/schedule/45Auto_Alarm/',
              'platform': 'native_ios',
            },
          },
        }),
      );

      expect(
        findDfDeployProjectNameForRoot(
          '/Users/test-user/appDev/library-content-sns/11Isle_SNS_contorl/isle/',
          manifestPath: manifest.path,
        ),
        'detox',
      );
      expect(
        findDfDeployProjectNameForRoot(
          '/Users/test-user/appDev/schedule/45Auto_Alarm',
          manifestPath: manifest.path,
        ),
        'risesync',
      );
      expect(
        findDfDeployProjectNameForRoot(
          '/Users/test-user/appDev/unregistered/app',
          manifestPath: manifest.path,
        ),
        isNull,
      );
    });
  });

  group('inferDeviceIdFromJobLogLines', () {
    test('parses both CoreDevice UUID and 25-char hardware UDID markers', () {
      expect(
        inferDeviceIdFromJobLogLines(<String>[
          '▶ detox · iOS deploy · 14:00:38',
          '▌ 기기: 00008120-000C0DA902D8C01E',
        ]),
        '00008120-000C0DA902D8C01E',
      );
      expect(
        inferDeviceIdFromJobLogLines(<String>[
          'xcrun devicectl device install app --device FF688590-6923-5264-8C92-DEA3F99775A5 Runner.app',
        ]),
        'FF688590-6923-5264-8C92-DEA3F99775A5',
      );
    });
  });
}
