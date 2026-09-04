import 'dart:io';

import 'package:app_delete_assistant/desktop/dart_go_router_context_autofix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('failureLogLooksLikeDartGoRouterContextExtension', () {
    const String log = '''
lib/shared/widgets/foo.dart:130:42: Error: The method 'push' isn't defined for the type 'BuildContext'.
''';
    expect(DartGoRouterContextAutofix.isEligible(log), isTrue);
  });

  test('patchLineToNavWrapper rewrites context.push', () {
    const String line =
        "onPressed: () => context.push('/settings/iphone-blocking'),";
    final String? patched =
        DartGoRouterContextAutofix.patchLineToNavWrapper(line, 'IsleNavigation');
    expect(
      patched,
      "onPressed: () => IsleNavigation.push('/settings/iphone-blocking', from: context),",
    );
  });

  test('attempt adds go_router import when no nav wrapper', () async {
    final Directory root = await Directory.systemTemp.createTemp('df_gr_test_');
    final Directory lib = Directory('${root.path}/lib');
    await lib.create(recursive: true);
    await File('${root.path}/pubspec.yaml').writeAsString('''
name: t
dependencies:
  flutter:
    sdk: flutter
  go_router: ^14.0.0
''');
    await File('${lib.path}/foo.dart').writeAsString('''
import 'package:flutter/material.dart';

class W extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return TextButton(onPressed: () => context.push('/x'), child: const Text(''));
  }
}
''');
    const String log = '''
lib/foo.dart:6:42: Error: The method 'push' isn't defined for the type 'BuildContext'.
''';
    final List<String> lines = <String>[];
    final bool ok = await DartGoRouterContextAutofix.attempt(
      projectRoot: root.path,
      logText: log,
      log: lines.add,
    );
    expect(ok, isTrue);
    final String out = await File('${lib.path}/foo.dart').readAsString();
    expect(out, contains("package:go_router/go_router.dart"));
    await root.delete(recursive: true);
  });
}
