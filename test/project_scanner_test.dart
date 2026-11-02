import 'dart:io';

import 'package:app_delete_assistant/desktop/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('scans native and nested Flutter projects in one tree', () async {
    final Directory root = await Directory.systemTemp.createTemp(
      'delete-fix-project-scan-',
    );
    addTearDown(() => root.delete(recursive: true));

    await File('${root.path}/Package.swift').writeAsString(
      '// swift-tools-version: 5.9\nlet package = Package(name: "Root")\n',
    );
    final Directory nested = Directory('${root.path}/apps/mobile');
    await nested.create(recursive: true);
    await File('${nested.path}/pubspec.yaml').writeAsString(
      'name: nested_mobile\n',
    );

    final projects = await ProjectScanner(maxDepth: 4).scan(roots: <Directory>[
      root,
    ]);

    expect(projects.map((project) => project.rootPath), containsAll(<String>[
      root.path,
      nested.path,
    ]));
  });

  test('cancels a scan before processing the next directory', () async {
    final Directory root = await Directory.systemTemp.createTemp(
      'delete-fix-project-scan-cancel-',
    );
    addTearDown(() => root.delete(recursive: true));
    final Directory child = Directory('${root.path}/child')
      ..createSync(recursive: true);
    await File('${child.path}/pubspec.yaml').writeAsString('name: child\n');
    var cancelled = false;

    final projects = await ProjectScanner(maxDepth: 4).scan(
      roots: <Directory>[root],
      shouldCancel: () => cancelled,
      onProgress: (String path, int _) {
        if (path == child.path) cancelled = true;
      },
    );

    expect(projects, isEmpty);
  });
}
