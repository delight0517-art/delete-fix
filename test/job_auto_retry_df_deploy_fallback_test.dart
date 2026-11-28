import 'dart:convert';
import 'dart:io';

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
                  '/Users/rogan/appDev/library-content-sns/11Isle_SNS_contorl/isle',
              'platform': 'ios',
            },
            'risesync': <String, dynamic>{
              'rootPath': '/Users/rogan/appDev/schedule/45Auto_Alarm/',
              'platform': 'native_ios',
            },
          },
        }),
      );

      expect(
        findDfDeployProjectNameForRoot(
          '/Users/rogan/appDev/library-content-sns/11Isle_SNS_contorl/isle/',
          manifestPath: manifest.path,
        ),
        'detox',
      );
      expect(
        findDfDeployProjectNameForRoot(
          '/Users/rogan/appDev/schedule/45Auto_Alarm',
          manifestPath: manifest.path,
        ),
        'risesync',
      );
      expect(
        findDfDeployProjectNameForRoot(
          '/Users/rogan/appDev/unregistered/app',
          manifestPath: manifest.path,
        ),
        isNull,
      );
    });
  });
}
