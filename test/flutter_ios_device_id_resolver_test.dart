import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/flutter_ios_device_id_resolver.dart';

void main() {
  test('pickFlutterDeviceId uses lone physical iOS when UDIDs do not match',
      () {
    const String core = 'FF688590-6923-5264-8C92-DEA3F99775A5';
    final List<Map<String, dynamic>> list = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': '00008030-001234567890002E',
        'name': "User's iPhone",
        'targetPlatform': 'ios',
        'emulator': false,
      },
    ];
    expect(
      FlutterIosDeviceIdResolver.pickFlutterDeviceId(
        flutterDevices: list,
        coreDeviceId: core,
      ),
      '00008030-001234567890002E',
    );
  });

  test('pickFlutterDeviceId matches normalized / extended UDID overlap', () {
    const String core = 'FF688590-6923-5264-8C92-DEA3F99775A5';
    final List<Map<String, dynamic>> overlap = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': '${core}LOCAL',
        'name': 'Phone',
        'targetPlatform': 'ios',
        'emulator': false,
      },
    ];
    expect(
      FlutterIosDeviceIdResolver.pickFlutterDeviceId(
        flutterDevices: overlap,
        coreDeviceId: core,
      ),
      '${core}LOCAL',
    );
  });

  test('pickFlutterDeviceId returns null when multiple iOS devices and no match',
      () {
    final List<Map<String, dynamic>> list = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': '00008030-000A2D501234A01E',
        'name': 'Phone A',
        'targetPlatform': 'ios',
        'emulator': false,
      },
      <String, dynamic>{
        'id': '00008030-000B2D501234A01E',
        'name': 'Phone B',
        'targetPlatform': 'ios',
        'emulator': false,
      },
    ];
    expect(
      FlutterIosDeviceIdResolver.pickFlutterDeviceId(
        flutterDevices: list,
        coreDeviceId: 'FF688590-6923-5264-8C92-DEA3F99775A5',
      ),
      null,
    );
  });

  test('pickFlutterDeviceId uses name hint when multiple physical iOS devices',
      () {
    final List<Map<String, dynamic>> list = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'aaaa',
        'name': 'iPad Pro',
        'targetPlatform': 'ios',
        'emulator': false,
      },
      <String, dynamic>{
        'id': 'bbbb',
        'name': "Rogan's iPhone 15",
        'targetPlatform': 'ios',
        'emulator': false,
      },
    ];
    expect(
      FlutterIosDeviceIdResolver.pickFlutterDeviceId(
        flutterDevices: list,
        coreDeviceId: 'deadbeef-cafe-babe-cafe-deadbeeff00d',
        deviceNameHint: "Rogan's",
      ),
      'bbbb',
    );
  });

  test('pickSingleIosPhysicalId returns lone physical iOS device', () {
    final List<Map<String, dynamic>> list = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'solo-id',
        'name': 'Only Phone',
        'targetPlatform': 'ios',
        'emulator': false,
      },
      <String, dynamic>{
        'id': 'sim',
        'name': 'Simulator',
        'targetPlatform': 'ios',
        'emulator': true,
      },
    ];
    expect(
      FlutterIosDeviceIdResolver.pickSingleIosPhysicalId(list),
      'solo-id',
    );
  });

  test('parseMachineJson accepts JSON array stdout', () {
    const String raw =
        '[{"id":"x","name":"n","targetPlatform":"ios","emulator":false}]';
    final List<Map<String, dynamic>> parsed =
        FlutterIosDeviceIdResolver.parseMachineJson(raw);
    expect(parsed.length, 1);
    expect(parsed.first['id'], 'x');
  });
}
