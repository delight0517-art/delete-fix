import 'package:app_delete_assistant/desktop/device_tunnel_json.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DeviceTunnelJson', () {
    test('selectedIdTunnelReady accepts connected tunnelState', () {
      const String json = '''
{
  "result": {
    "devices": [
      {
        "identifier": "ABC-123",
        "hardwareProperties": {
          "reality": "physical",
          "deviceType": "iPhone"
        },
        "connectionProperties": {
          "tunnelState": "connected",
          "transportType": "wired"
        }
      }
    ]
  }
}
''';
      expect(
        DeviceTunnelJson.selectedIdTunnelReady('ABC-123', json),
        isTrue,
      );
    });

    test('selectedIdTunnelReady accepts empty tunnel on USB', () {
      const String json = '''
{
  "result": {
    "devices": [
      {
        "identifier": "ABC-123",
        "hardwareProperties": {
          "reality": "physical",
          "deviceType": "iPhone"
        },
        "connectionProperties": {
          "tunnelState": "",
          "transportType": "usb"
        }
      }
    ]
  }
}
''';
      expect(
        DeviceTunnelJson.selectedIdTunnelReady('ABC-123', json),
        isTrue,
      );
    });

    test('selectedIdTunnelReady false when tunnel unavailable', () {
      const String json = '''
{
  "result": {
    "devices": [
      {
        "identifier": "ABC-123",
        "hardwareProperties": {
          "reality": "physical",
          "deviceType": "iPhone"
        },
        "connectionProperties": {
          "tunnelState": "unavailable",
          "transportType": "wired"
        }
      }
    ]
  }
}
''';
      expect(
        DeviceTunnelJson.selectedIdTunnelReady('ABC-123', json),
        isFalse,
      );
    });
  });
}
