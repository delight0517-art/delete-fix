import 'dart:io';

import 'package:app_delete_assistant/desktop/deploy_track_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('deployVersionLabelsDiffer', () {
    expect(deployVersionLabelsDiffer('1.0.1+24', '1.0.1+4'), isTrue);
    expect(deployVersionLabelsDiffer('1.0.1+24', '1.0.1+24'), isFalse);
  });

  test('deploy version ordering includes prerelease and iOS build numbers', () {
    expect(compareDeployVersions('1.0.10+1', '1.0.9+99'), greaterThan(0));
    expect(compareDeployVersions('1.2.3+24', '1.2.3+4'), greaterThan(0));
    expect(compareDeployVersions('1.2.3', '1.2.3-rc.1'), greaterThan(0));
    expect(
      compareDeployVersions('1.2.3-alpha.2', '1.2.3-alpha.10'),
      lessThan(0),
    );
  });

  test(
    'automatic iPhone updates require installed app and never downgrade',
    () {
      DeployBacklogEntry entry({
        required String local,
        String? device,
        required List<DeployBacklogReason> reasons,
      }) => DeployBacklogEntry(
        projectRoot: '/tmp/app',
        folderName: 'app',
        productName: 'app',
        platform: DeployPlatform.iphone,
        localVersion: local,
        deviceVersion: device,
        reasons: reasons,
      );

      expect(
        entry(
          local: '2.0.0+1',
          reasons: const <DeployBacklogReason>[DeployBacklogReason.gitChanged],
        ).shouldAutoUpdateInstalledIphone,
        isFalse,
      );
      expect(
        entry(
          local: '1.0.0+1',
          device: '2.0.0+1',
          reasons: const <DeployBacklogReason>[DeployBacklogReason.gitChanged],
        ).shouldAutoUpdateInstalledIphone,
        isFalse,
      );
      final DeployBacklogEntry behind = entry(
        local: '0.2.4+113',
        device: '0.2.4+114',
        reasons: const <DeployBacklogReason>[
          DeployBacklogReason.versionMismatch,
          DeployBacklogReason.sourceBehindDevice,
          DeployBacklogReason.gitChanged,
        ],
      );
      expect(behind.sourceVersionBehindDevice, isTrue);
      expect(behind.shouldAutoUpdateInstalledIphone, isFalse);
      expect(behind.changeBadgeKo, '소스 낮음 · 업데이트 차단');
      expect(behind.reasonsKo, contains('소스 0.2.4+113 < 기기 0.2.4+114'));

      final DeployBacklogEntry ahead = entry(
        local: '0.2.4+115',
        device: '0.2.4+114',
        reasons: const <DeployBacklogReason>[
          DeployBacklogReason.versionMismatch,
        ],
      );
      expect(ahead.sourceVersionBehindDevice, isFalse);
      expect(ahead.shouldAutoUpdateInstalledIphone, isTrue);
      expect(
        entry(
          local: '1.0.0+2',
          device: '1.0.0+1',
          reasons: const <DeployBacklogReason>[
            DeployBacklogReason.versionMismatch,
          ],
        ).shouldAutoUpdateInstalledIphone,
        isTrue,
      );
      expect(
        entry(
          local: 'bad-version',
          device: '1.0.0+1',
          reasons: const <DeployBacklogReason>[DeployBacklogReason.gitChanged],
        ).shouldAutoUpdateInstalledIphone,
        isFalse,
      );
    },
  );

  test('DeployBacklogEntry nested display path', () {
    final DeployBacklogEntry e = DeployBacklogEntry(
      projectRoot: '/Users/me/Desktop/appDev/Blocker/6VPN_Image_Blocker/mobile',
      folderName: 'mobile',
      productName: 'six_clean_room',
      platform: DeployPlatform.iphone,
      localVersion: '1.0.0+1',
      reasons: const <DeployBacklogReason>[],
    );
    expect(e.backlogPathLabel, '6VPN_Image_Blocker/mobile');
    expect(e.displayTitle, 'six_clean_room · 6VPN_Image_Blocker/mobile');
  });

  test(
    'native Apple project version reads release manifest and XcodeGen',
    () async {
      final Directory temp = await Directory.systemTemp.createTemp(
        'df-native-ver-',
      );
      try {
        await File(
          '${temp.path}/version.json',
        ).writeAsString('{"version":"0.2.4","build":113}');
        expect(await deployLocalVersionLabel(temp.path), '0.2.4+113');
        await File('${temp.path}/version.json').delete();
        await File('${temp.path}/project.yml').writeAsString(
          'settings:\n  base:\n    MARKETING_VERSION: "0.2.4"\n'
          '    CURRENT_PROJECT_VERSION: "113"\n',
        );
        expect(await deployLocalVersionLabel(temp.path), '0.2.4+113');
      } finally {
        await temp.delete(recursive: true);
      }
    },
  );

  test('native Xcode project version reads pbxproj build settings', () async {
    final Directory temp = await Directory.systemTemp.createTemp(
      'df-native-pbx-',
    );
    try {
      final Directory xcodeproj = await Directory(
        '${temp.path}/RiseSync.xcodeproj',
      ).create();
      await File('${xcodeproj.path}/project.pbxproj').writeAsString(
        'MARKETING_VERSION = 0.2.4;\nCURRENT_PROJECT_VERSION = 113;\n',
      );
      expect(await deployLocalVersionLabel(temp.path), '0.2.4+113');
    } finally {
      await temp.delete(recursive: true);
    }
  });
}
