import 'package:app_delete_assistant/desktop/ui_lag_overlay_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('pauses app tickers while inactive and resumes them', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: UiLagOverlayHost(child: SizedBox.expand()),
      ),
    );

    final Finder tickerMode = find.byKey(
      const ValueKey<String>('ui-lag-overlay-lifecycle-ticker-mode'),
    );
    expect(tester.widget<TickerMode>(tickerMode).enabled, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(tester.widget<TickerMode>(tickerMode).enabled, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(tester.widget<TickerMode>(tickerMode).enabled, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
