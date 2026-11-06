import 'package:app_delete_assistant/desktop/job_drawer.dart';
import 'package:app_delete_assistant/desktop/job_retry.dart';
import 'package:app_delete_assistant/desktop/jobs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('failed-job retry button dispatches its source-build intent', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    const JobRetrySpec spec = JobRetrySpec(
      kind: JobRetryKind.androidApkExport,
      projectRoot: '/saved/old-checkout',
      bundleId: 'com.test.retry',
    );
    JobRetrySpec? dispatched;
    JobRetryHub.handler = (JobRetrySpec value) async {
      dispatched = value;
    };
    JobController.instance.add(title: 'Android APK 실패', subtitle: 'Retry')
      ..status = JobStatus.failed
      ..setRetrySpec(spec);

    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: JobDrawer(expanded: true, onToggle: () {}),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      final Finder retry = find.widgetWithText(
        FilledButton,
        '선택 프로젝트 최신 코드로 APK 다시 만들기 (카톡용)',
      );
      expect(retry, findsOneWidget);

      await tester.tap(retry);
      await tester.pump();

      expect(dispatched?.kind, JobRetryKind.androidApkExport);
      expect(dispatched?.projectRoot, '/saved/old-checkout');
      expect(dispatched?.bundleId, 'com.test.retry');
    } finally {
      JobRetryHub.handler = null;
      JobController.instance.clearFinished();
    }
  });
}
