import 'package:app_delete_assistant/desktop/core_device_uuid_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('CoreDevice list pick works for paired USB without tunnel', () {
    const String json = '''
{
  "result": {
    "devices": [{
      "identifier": "FF688590-6923-5264-8C92-DEA3F99775A5",
      "deviceProperties": { "name": "Phone", "bootState": "booted" },
      "hardwareProperties": { "deviceType": "iPhone", "reality": "physical" },
      "connectionProperties": {
        "pairingState": "paired",
        "transportType": "wired",
        "tunnelState": "unavailable"
      }
    }]
  }
}
''';
    final pick = CoreDeviceUuidResolver.pickBestFromListJson(json);
    expect(pick, isNotNull);
    expect(pick!.identifier, contains('FF688590'));
  });
}
