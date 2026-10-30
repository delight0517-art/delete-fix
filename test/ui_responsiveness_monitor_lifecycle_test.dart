import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/ui_responsiveness_monitor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('monitor ignores frames until the app resumes', () {
    final UiResponsivenessMonitor monitor = UiResponsivenessMonitor.instance;

    monitor.didChangeAppLifecycleState(AppLifecycleState.inactive);
    expect(monitor.debugIsAppResumed, isFalse);

    monitor.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(monitor.debugIsAppResumed, isTrue);
  });
}
