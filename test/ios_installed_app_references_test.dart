import 'package:flutter_test/flutter_test.dart';
import 'package:app_delete_assistant/ai/ios_installed_app_references.dart';

void main() {
  const apps = <Map<String, String>>[
    {'name': 'Demo One', 'bundleId': 'com.example.one'},
    {'name': 'Demo Two', 'bundleId': 'com.example.two'},
    {'name': 'Demo Three', 'bundleId': 'com.example.three'},
  ];

  test('maps comma-separated app numbers to the current inventory', () {
    expect(selectedIosApps('2, 3번 앱을 백업해줘', apps), [apps[1], apps[2]]);
  });

  test('ignores out-of-range and unnumbered items', () {
    expect(selectedIosApps('1, 9번 백업', apps), [apps.first]);
    expect(selectedIosApps('이 앱을 백업해줘', apps), isEmpty);
  });
}
