import 'package:app_delete_assistant/desktop/deploy_track_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('deployVersionLabelsDiffer', () {
    expect(deployVersionLabelsDiffer('1.0.1+24', '1.0.1+4'), isTrue);
    expect(deployVersionLabelsDiffer('1.0.1+24', '1.0.1+24'), isFalse);
  });

  test('DeployBacklogEntry nested display path', () {
    final DeployBacklogEntry e = DeployBacklogEntry(
      projectRoot:
          '/Users/me/Desktop/appDev/Blocker/6VPN_Image_Blocker/mobile',
      folderName: 'mobile',
      productName: 'six_clean_room',
      platform: DeployPlatform.iphone,
      localVersion: '1.0.0+1',
      reasons: const <DeployBacklogReason>[],
    );
    expect(e.backlogPathLabel, '6VPN_Image_Blocker/mobile');
    expect(e.displayTitle, 'six_clean_room · 6VPN_Image_Blocker/mobile');
  });
}
