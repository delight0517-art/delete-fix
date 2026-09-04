import 'package:app_delete_assistant/desktop/core_device_uuid_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

const String _sampleListJson = '''
{
  "result": {
    "devices": [
      {
        "identifier": "FF688590-6923-5264-8C92-DEA3F99775A5",
        "deviceProperties": {
          "name": "Rogan",
          "bootState": "booted"
        },
        "hardwareProperties": {
          "deviceType": "iPhone",
          "reality": "physical",
          "platform": "iOS"
        },
        "connectionProperties": {
          "pairingState": "paired",
          "transportType": "wired",
          "tunnelState": "unavailable"
        }
      }
    ]
  }
}
''';

void main() {
  test('pickBestFromListJson uses paired USB when tunnel not connected', () {
    final CoreDeviceUuidPick? pick = CoreDeviceUuidResolver.pickBestFromListJson(
      _sampleListJson,
    );
    expect(pick, isNotNull);
    expect(pick!.identifier, 'FF688590-6923-5264-8C92-DEA3F99775A5');
    expect(pick.tunnelConnected, isFalse);
  });

  test('pickBestFromListJson prefers tunnel connected', () {
    const String json = '''
{
  "result": {
    "devices": [
      {
        "identifier": "AAAA",
        "deviceProperties": { "name": "Cold", "bootState": "booted" },
        "hardwareProperties": { "deviceType": "iPhone", "reality": "physical" },
        "connectionProperties": {
          "pairingState": "paired",
          "transportType": "wired",
          "tunnelState": "unavailable"
        }
      },
      {
        "identifier": "BBBB",
        "deviceProperties": { "name": "Hot", "bootState": "booted" },
        "hardwareProperties": { "deviceType": "iPhone", "reality": "physical" },
        "connectionProperties": {
          "pairingState": "paired",
          "transportType": "wired",
          "tunnelState": "connected"
        }
      }
    ]
  }
}
''';
    final CoreDeviceUuidPick? pick =
        CoreDeviceUuidResolver.pickBestFromListJson(json);
    expect(pick?.identifier, 'BBBB');
    expect(pick?.tunnelConnected, isTrue);
  });
}
