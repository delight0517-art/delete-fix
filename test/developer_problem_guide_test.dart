import 'dart:io';

import 'package:app_delete_assistant/desktop/developer_problem_guide.dart';
import 'package:app_delete_assistant/desktop/developer_problem_report.dart';
import 'package:app_delete_assistant/desktop/developer_problem_guide_panel.dart';
import 'package:app_delete_assistant/desktop/failure_hints.dart';
import 'package:app_delete_assistant/desktop/jobs.dart';
import 'package:app_delete_assistant/desktop/terminal_build_log_diagnosis.dart';
import 'package:flutter/material.dart';
import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/ios_entitlement_provisioning_fix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const profileFailure = '''
Error (Xcode): No Accounts: Add a new account in Accounts settings.
Error (Xcode): Provisioning profile "iOS Team Provisioning Profile: com.rogan.memosquare.dfbeta12" doesn't include signing certificate "Apple Development: Created via API (6D2427DA45)".
''';

  test('combined For AI error prioritizes profile mismatch over GUI login', () {
    final report = DeveloperProblemGuide.classify(logText: profileFailure)!;
    expect(report.kind, DeveloperProblemKind.profileCertificateMismatch);
    expect(report.autoHealSteps, isEmpty);
    expect(report.manualSteps, hasLength(2));
    expect(report.summaryKo, contains('Apple 연결 확인'));
    expect(
      diagnoseTerminalBuildLog(profileFailure)!.playbookTag,
      'terminal_profile_certificate_mismatch',
    );
  });

  test(
    'valid existing API offers profile repair without mandatory new login',
    () {
      final report = DeveloperProblemGuide.classify(
        logText: profileFailure,
        appleApiReady: true,
      )!;
      expect(report.summaryKo, contains('API 연결은 정상'));
      expect(report.manualSteps.first.titleKo, '기존 연결로 프로파일 갱신');
      expect(report.manualSteps.first.bodyKo, isNot(contains('로그인하세요')));
      expect(report.autoHealSteps, isEmpty);
    },
  );

  test(
    'API failure leaves the issue unresolved and provides account steps',
    () {
      final report = DeveloperProblemGuide.classify(
        logText: profileFailure,
        appleApiReady: false,
      )!;
      expect(report.summaryKo, contains('성공하지 못했어요'));
      expect(
        report.manualSteps.first.bodyKo,
        contains('Xcode → Settings → Accounts'),
      );
      expect(report.noteAfterKo, contains('미해결'));
      expect(report.autoHealSteps, isEmpty);
    },
  );

  test('does not confuse a missing capability with a certificate mismatch', () {
    const log =
        'Provisioning profile "example" doesn\'t include the App Groups capability.';
    expect(failureLogLooksLikeIosProfileCertificateMismatch(log), isFalse);
    expect(
      failureLogLooksLikeIosProfileCertificateMismatch('swift compile failed'),
      isFalse,
    );
  });

  test('failure job exposes Apple connection and Xcode actions', () {
    final job = Job(id: 'signing-fixture', title: 'Build', subtitle: 'For AI');
    job.log.add(profileFailure);
    DeveloperProblemGuide.attachToJob(job, profileFailure);
    expect(
      job.developerProblemReport!.kind,
      DeveloperProblemKind.profileCertificateMismatch,
    );
    expect(
      job.failureActions.map((action) => action.tag),
      containsAll(['devguide_apple_access', 'devguide_xcode']),
    );
    job.dispose();
  });

  test(
    'failure diagnosis remains attached with recovery windows disabled',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'df_recovery_auto_open_v1': false,
      });
      final job = Job(
        id: 'signing-failure',
        title: 'Build',
        subtitle: 'For AI',
      );
      job.log.add(profileFailure);
      FailureHints.onJobFailed(job);
      await Future<void>.delayed(Duration.zero);
      expect(
        job.developerProblemReport!.kind,
        DeveloperProblemKind.profileCertificateMismatch,
      );
      expect(
        job.failureActions.map((action) => action.tag),
        contains('devguide_apple_access'),
      );
      await Future<void>.delayed(const Duration(seconds: 1));
      job.dispose();
    },
  );

  testWidgets('in-app problem card displays the cause and required steps', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DeveloperProblemGuidePanel(
              report: DeveloperProblemGuide.classify(logText: profileFailure)!,
            ),
          ),
        ),
      ),
    );
    expect(find.text('프로파일과 개발 인증서가 맞지 않아요'), findsOneWidget);
    expect(find.text('개발자가 직접 해야 할 일'), findsOneWidget);
    expect(find.text('서명 검증 후 업데이트 설치'), findsOneWidget);
    expect(find.text('Delete Fix가 자동으로 한 일'), findsNothing);
  });
  test('classifies No Accounts as manual Xcode step', () {
    const String log =
        'Error (Xcode): No Accounts: Add a new account in Accounts settings.';
    final report = DeveloperProblemGuide.classify(logText: log);
    expect(report, isNotNull);
    expect(report!.isCodeBug, isFalse);
    expect(report.manualSteps, isNotEmpty);
  });

  test(
    'proactive strip removes alarmkit from temp entitlements file',
    () async {
      final Directory tmp = await Directory.systemTemp.createTemp(
        'df_alarmkit_',
      );
      final Directory appDir = Directory('${tmp.path}/RiseSync/Resources');
      await appDir.create(recursive: true);
      final File ent = File('${appDir.path}/RiseSync.entitlements');
      await ent.writeAsString('''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>com.apple.developer.alarmkit</key><true/>
</dict></plist>
''');
      final int n =
          await IosEntitlementProvisioningFix.proactiveStripDevBlockers(
            projectRoot: tmp.path,
            log: (_) {},
          );
      expect(n, 1);
      final String after = await ent.readAsString();
      expect(after.contains('com.apple.developer.alarmkit'), isFalse);
      await tmp.delete(recursive: true);
    },
  );
}
