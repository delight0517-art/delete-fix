import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/ios_cocoapods_auto_repair.dart';

void main() {
  test('patchFlutterIosPodsXcconfig adds Pods include lines', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_pod_xc_');
    addTearDown(() => tmp.delete(recursive: true));
    final Directory flutterDir = Directory('${tmp.path}/ios/Flutter');
    await flutterDir.create(recursive: true);
    await File('${flutterDir.path}/Release.xcconfig')
        .writeAsString('#include "Generated.xcconfig"\n');

    final bool changed = await IosCocoaPodsAutoRepair.patchFlutterIosPodsXcconfig(
      tmp.path,
    );
    expect(changed, isTrue);
    final String out =
        await File('${flutterDir.path}/Release.xcconfig').readAsString();
    expect(out, contains('Pods/Target Support Files/Pods-Runner'));
    expect(out, contains('#include?'));
  });
}
