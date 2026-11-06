import 'package:app_delete_assistant/desktop/global_error_debugger.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('uncaught error banner opens the existing recovery flow', (
    WidgetTester tester,
  ) async {
    final ValueNotifier<GlobalErrorReport?> report =
        ValueNotifier<GlobalErrorReport?>(null);
    final GlobalKey<ScaffoldMessengerState> messengerKey =
        GlobalKey<ScaffoldMessengerState>();
    bool openedRecovery = false;

    await tester.pumpWidget(
      MaterialApp(
        scaffoldMessengerKey: messengerKey,
        builder: (BuildContext context, Widget? child) =>
            GlobalErrorDebuggerBanner(
              report: report,
              messengerKey: messengerKey,
              onOpenRecovery: () => openedRecovery = true,
              child: child ?? const SizedBox.shrink(),
            ),
        home: const Scaffold(body: Text('Delete Fix')),
      ),
    );

    report.value = const GlobalErrorReport(
      id: 'uncaught-1',
      title: 'Delete Fix 내부 오류가 기록됐어요',
      message: '실패·오류 기록에서 정확한 로그와 복구 안내를 확인하세요.',
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text('Delete Fix 내부 오류가 기록됐어요'), findsOneWidget);
    expect(find.text('복구 화면 열기'), findsOneWidget);
    await tester.tap(find.text('복구 화면 열기'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(openedRecovery, isTrue);
    expect(find.text('Delete Fix 내부 오류가 기록됐어요'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    report.dispose();
  });
}
