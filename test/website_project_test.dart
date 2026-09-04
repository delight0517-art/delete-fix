import 'dart:io';

import 'package:app_delete_assistant/desktop/website_project.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('websiteProjectFromRoot detects dev script', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_web_');
    addTearDown(() => tmp.delete(recursive: true));

    await File('${tmp.path}/package.json').writeAsString('''
{
  "name": "demo-site",
  "version": "2.1.0",
  "scripts": {
    "dev": "vite"
  }
}
''');

    final WebsiteProject? p = await websiteProjectFromRoot(tmp.path);
    expect(p, isNotNull);
    expect(p!.devCommand, 'npm run dev');
    expect(p.versionLabel, '2.1.0');
    expect(p.displayName, 'demo-site');
  });

  test('websiteProjectFromRoot prefers start when no dev', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_web2_');
    addTearDown(() => tmp.delete(recursive: true));

    await File('${tmp.path}/package.json').writeAsString('''
{
  "scripts": { "start": "node server.js" }
}
''');

    final WebsiteProject? p = await websiteProjectFromRoot(tmp.path);
    expect(p?.devCommand, 'npm run start');
  });
}
