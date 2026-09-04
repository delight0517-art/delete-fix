import 'package:app_delete_assistant/desktop/android_usb_install_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('USB install sheet explains copy and adb routes', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) {
            return Scaffold(
              body: TextButton(
                onPressed: () => showAndroidUsbInstallSheet(context),
                child: const Text('open'),
              ),
            );
          },
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Android — USB-C로 삼성폰에 설치'), findsOneWidget);
    expect(find.text('방법 A · 파일 복사 후 설치'), findsOneWidget);
    expect(find.text('방법 B · 개발자용 adb 설치'), findsOneWidget);
    expect(find.text('USB 설치 안내 복사'), findsOneWidget);
  });
}
