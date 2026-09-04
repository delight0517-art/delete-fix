import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/onboarding.dart';

void main() {
  testWidgets('Onboarding overlay renders the three steps',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: OnboardingOverlay(onClose: () {})),
      ),
    );
    await tester.pump();

    expect(find.text('Delete Fix가 하는 일'), findsOneWidget);
    expect(find.text('드롭 → 설치 · 실행'), findsOneWidget);
    expect(find.text('재설치 → 다시 빌드 후 깔기'), findsOneWidget);
    expect(find.text('삭제 → 폰에서 지우기'), findsOneWidget);
  });
}
