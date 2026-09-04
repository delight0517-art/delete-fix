import 'package:app_delete_assistant/desktop/iphone_hardware_udid_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('udidFromListJsonForTest extracts hardware UDID', () {
    const String json = '''
{
  "result": {
    "devices": [
      {
        "identifier": "FF688590-6923-5264-8C92-DEA3F99775A5",
        "hardwareProperties": {
          "udid": "00008120-000C0DA902D8C01E"
        }
      }
    ]
  }
}
''';
    expect(
      IphoneHardwareUdidResolver.udidFromListJsonForTest(
        json,
        'FF688590-6923-5264-8C92-DEA3F99775A5',
      ),
      '00008120-000C0DA902D8C01E',
    );
  });
}
