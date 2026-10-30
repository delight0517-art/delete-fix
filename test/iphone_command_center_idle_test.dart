import 'package:app_delete_assistant/desktop/iphone_command_center.dart';
import 'package:app_delete_assistant/desktop/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('idle iPhone command center does not animate its progress bar', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: IphoneCommandCenter(
            projects: const <FlutterProject>[],
            phoneAppCount: 0,
            scanning: false,
            targetReady: false,
            deviceName: null,
            busyRoots: const <String>{},
            onRescan: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator).first,
      ).value,
      0,
    );
  });
}
