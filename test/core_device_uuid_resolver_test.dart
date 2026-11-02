import 'package:app_delete_assistant/desktop/core_device_uuid_resolver.dart';
import 'package:app_delete_assistant/desktop/device_tunnel_json.dart';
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
  test('physical device list excludes CoreDevice reality simulated', () {
    const String json = '''
{
  "result": {"devices": [
    {
      "identifier": "SIMULATOR",
      "deviceProperties": {"name": "CAGE Instagram QA", "bootState": "booted"},
      "hardwareProperties": {"deviceType": "iPhone", "reality": "simulated", "platform": "iOS"},
      "connectionProperties": {"pairingState": "paired", "transportType": "sameMachine", "tunnelState": "connected"}
    },
    {
      "identifier": "IPHONE",
      "deviceProperties": {"name": "Rogan's :) ", "bootState": "booted"},
      "hardwareProperties": {"deviceType": "iPhone", "reality": "physical", "platform": "iOS"},
      "connectionProperties": {"pairingState": "paired", "transportType": "wired", "tunnelState": "unavailable"}
    }
  ]}
}
''';

    final rows = DeviceTunnelJson.parsePhysicalDevices(json);
    expect(rows.map((row) => row.identifier), <String>['IPHONE']);
  });

  test('pickBestFromListJson uses paired USB when tunnel not connected', () {
    final CoreDeviceUuidPick? pick =
        CoreDeviceUuidResolver.pickBestFromListJson(_sampleListJson);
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

  test('pickBestFromListJson honors the selected wireless install target', () {
    const String json = '''
{
  "result": {
    "devices": [
      {
        "identifier": "USB",
        "deviceProperties": { "name": "Cable", "bootState": "booted" },
        "hardwareProperties": { "deviceType": "iPhone", "reality": "physical" },
        "connectionProperties": {
          "pairingState": "paired", "transportType": "wired", "tunnelState": "connected"
        }
      },
      {
        "identifier": "WIFI",
        "deviceProperties": { "name": "Remote", "bootState": "booted" },
        "hardwareProperties": { "deviceType": "iPhone", "reality": "physical" },
        "connectionProperties": {
          "pairingState": "paired", "transportType": "network", "tunnelState": "connected"
        }
      }
    ]
  }
}
''';
    final CoreDeviceUuidPick? pick =
        CoreDeviceUuidResolver.pickBestFromListJson(json, preferId: 'WIFI');
    expect(pick?.identifier, 'WIFI');
    expect(pick?.usbTransport, isFalse);
    expect(pick?.tunnelConnected, isTrue);
  });
}
