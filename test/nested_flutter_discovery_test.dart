import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/nested_flutter_discovery.dart';

void main() {
  group('NestedFlutterDiscovery.hasDirectChildPubspec', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('delete-fix-scan-');
      addTearDown(() => root.delete(recursive: true));
    });

    test('stops before opening child markers after cancellation', () async {
      final Directory child = Directory('${root.path}/child');
      await child.create();
      await File('${child.path}/pubspec.yaml').writeAsString('name: child');
      var checks = 0;

      final bool found = await NestedFlutterDiscovery.hasDirectChildPubspec(
        root.path,
        shouldCancel: () => ++checks >= 2,
      );

      expect(found, isFalse);
      expect(checks, 2);
    });

    test('preserves child-project detection when not cancelled', () async {
      final Directory child = Directory('${root.path}/child');
      await child.create();
      await File('${child.path}/pubspec.yaml').writeAsString('name: child');

      expect(
        await NestedFlutterDiscovery.hasDirectChildPubspec(root.path),
        isTrue,
      );
    });
  });
}
