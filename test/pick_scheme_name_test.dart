import 'package:app_delete_assistant/desktop/native_apple_build.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('prefers host app scheme over extension proxy', () {
    const List<String> schemes = <String>[
      'VeilDNSProxy',
      'Veli',
      'VeliTests',
    ];
    expect(
      pickSchemeName(schemes, productHint: '4vpnBlocker'),
      'Veli',
    );
    expect(isLikelyExtensionSchemeName('VeilDNSProxy'), isTrue);
    expect(isLikelyExtensionSchemeName('Veli'), isFalse);
  });
}
