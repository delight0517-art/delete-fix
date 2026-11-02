import 'package:app_delete_assistant/desktop/deploy_track_store.dart';
import 'package:app_delete_assistant/ai/ios_candidate_references.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test(
    'recognizes ordinary phone install requests without scanning Android',
    () {
      expect(
        isPhoneAppInstallRequest('내 핸드폰에 안깔려 있는 앱 있으면 자동으로 좀 깔아줄래?'),
        isTrue,
      );
      expect(isPhoneAppInstallRequest('휴대폰에 없는 앱 설치해줘'), isTrue);
      expect(isPhoneAppInstallRequest('안드로이드폰에 없는 앱 설치해줘'), isFalse);
      expect(
        isPhoneAppInstallRequest('Install apps missing from my phone'),
        isTrue,
      );
      expect(isPhoneAppInstallRequest('2번 설치해줘', hasCandidates: true), isTrue);
    },
  );

  test('maps explicit numbered app exclusions to current project roots', () {
    final List<Map<String, String>> candidates = <Map<String, String>>[
      <String, String>{'projectRoot': '/apps/one'},
      <String, String>{'projectRoot': '/apps/two'},
      <String, String>{'projectRoot': '/apps/three'},
    ];

    expect(
      excludedIosProjectRoots('2, 3은 이제 내 폰에 깔지 말아줘', candidates).toSet(),
      <String>{'/apps/two', '/apps/three'},
    );
    expect(
      excludedIosProjectRoots('iOS 17 앱은 설치하지 말고 앱 1번은 설치해', candidates),
      <String>['/apps/one'],
    );
    expect(excludedIosProjectRoots('앱 8번은 빼줘', candidates), isEmpty);
    expect(excludedIosProjectRoots('1, 3', candidates), <String>[
      '/apps/one',
      '/apps/three',
    ]);
  });

  test('offers only candidates absent from a verified installed-app list', () {
    final candidates = <Map<String, String>>[
      {'bundleId': 'com.example.installed', 'projectRoot': '/apps/old'},
      {'bundleId': 'com.example.missing', 'projectRoot': '/apps/new'},
      {'projectRoot': '/apps/unidentified'},
    ];
    final installed = <Map<String, String>>[
      {'bundleId': 'com.example.installed'},
    ];

    expect(missingIosInstallCandidates(candidates, installed), [candidates[1]]);
    expect(
      iosInstallActions(candidates, installed).single['action'],
      'install',
    );
  });

  test('selects a newer local source for update confirmation', () {
    final Map<String, String> action = iosInstallActions(
      <Map<String, String>>[
        {
          'name': 'App',
          'bundleId': 'com.example.app',
          'projectRoot': '/apps/app',
          'version': '2.0',
        },
      ],
      <Map<String, String>>[
        {'bundleId': 'com.example.app', 'version': '1.0'},
      ],
    ).single;

    expect(action['action'], 'update');
    expect(action['installedVersion'], '1.0');
  });

  test('matches a named app in a persistent installation request', () {
    const String request = '앞으로 RiseSync는 내 폰에 없으면 연결하면 설치해줘';
    final candidates = <Map<String, String>>[
      {'name': 'RiseSync', 'bundleId': 'com.test.rise'},
      {'name': 'Pomodoro', 'bundleId': 'com.test.pomo'},
    ];

    expect(isPersistentIosInstallPreferenceRequest(request), isTrue);
    expect(
      isPersistentIosInstallPreferenceRequest(
        '내 핸드폰에 안 깔려 있는 앱 있으면 자동으로 좀 깔아줄래?',
      ),
      isTrue,
    );
    expect(
      isPersistentIosInstallPreferenceRequest(
        'When my iPhone connects, ask which apps I want if they are missing, and save the preferences for later.',
      ),
      isTrue,
    );
    expect(isNumberedIosInstallSelection('1, 2'), isTrue);
    expect(isIosInstallConfirmation('네'), isTrue);
    expect(isIosInstallConfirmation('아니요'), isFalse);
    expect(namedIosInstallCandidates(request, candidates), [candidates.first]);
    expect(isPersistentIosInstallPreferenceRequest('내 폰에 없는 앱을 설치해줘'), isFalse);
  });

  test(
    'parses multilingual model intent and maps names only to local apps',
    () {
      final intent = parseIosInstallIntent(
        '{"install":true,"persistent":true,"confirm":false,"reject":false,'
        '"all":false,"exclude":false,"iphone":true,"targets":["RiseSync"]}',
      );
      expect(intent?['install'], isTrue);
      expect(intent?['persistent'], isTrue);
      expect(intent?['targets'], <String>['RiseSync']);
      expect(parseIosInstallIntent('not json'), isNull);
      expect(
        parseIosInstallIntent(
          '{"install":true,"persistent":false,"targets":[]}',
        ),
        isNull,
      );

      final apps = <Map<String, String>>[
        {'name': 'RiseSync', 'bundleId': 'com.example.rise'},
        {'name': 'Pomodoro', 'bundleId': 'com.example.pomo'},
      ];
      expect(
        namedIosInstallCandidatesByNames(
          (intent?['targets'] as List<dynamic>).cast<String>(),
          apps,
        ),
        <Map<String, String>>[apps.first],
      );
      expect(
        namedIosInstallCandidatesByNames(<String>['Anything'], apps),
        isEmpty,
      );
    },
  );

  test(
    'iPhone exclusion is saved by the existing deploy preference store',
    () async {
      const String root = '/apps/skip-me';
      await DeployTrackStore.instance.setExcluded(
        projectRoot: root,
        platform: DeployPlatform.iphone,
        excluded: true,
      );

      expect(
        DeployTrackStore.instance
            .getRecord(root, DeployPlatform.iphone)
            ?.excludedFromBacklog,
        isTrue,
      );
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('deletefix_deploy_track_v1'), contains('skip-me'));
    },
  );
}
