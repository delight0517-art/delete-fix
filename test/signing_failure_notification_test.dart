import 'package:flutter_test/flutter_test.dart';
import 'package:app_delete_assistant/desktop/signing_failure_notification.dart';

void main() {
  group('SigningFailureNotification.classify', () {
    test('routes a PLA update to the account holder agreement step', () {
      final notice = SigningFailureNotification.classify('''
Unable to process request - PLA Update available: You currently don't have access to this membership resource. To resolve this issue, agree to the latest Program License Agreement in your developer account.
''');

      expect(notice, isNotNull);
      expect(notice!.title, contains('약관 확인'));
      expect(notice.body, contains('developer.apple.com/account'));
      expect(notice.body, contains('Program License Agreement'));
      expect(notice.body, contains('Account Holder'));
    });

    test('gives exact Xcode Accounts login steps for No Accounts failures', () {
      final notice = SigningFailureNotification.classify(
        'Error (Xcode): No Accounts: Add a new account in Accounts settings.',
      );

      expect(notice, isNotNull);
      expect(notice!.title, contains('Xcode 로그인'));
      expect(notice.body, contains('Xcode → Settings → Accounts'));
      expect(notice.body, contains('Apple ID'));
      expect(notice.body, contains('Team'));
    });

    test('does not tell a missing private key to log in again', () {
      final notice = SigningFailureNotification.classify(
        'No signing certificate "iOS Development" found: No "iOS Development" signing certificate with a private key was found.',
      );

      expect(notice, isNotNull);
      expect(notice!.title, contains('인증서'));
      expect(notice.body, contains('Manage Certificates'));
    });

    test('separates a missing Team selection from a missing account', () {
      final notice = SigningFailureNotification.classify(
        'Signing for "Runner" requires a development team. Select a development team in the Signing & Capabilities editor.',
      );

      expect(notice, isNotNull);
      expect(notice!.title, contains('Team 선택'));
      expect(notice.body, contains('Signing & Capabilities'));
    });

    test('routes provisioning mismatch to target signing settings', () {
      final notice = SigningFailureNotification.classify(
        'Provisioning profile "Team" does not include the App Groups capability.',
      );

      expect(notice, isNotNull);
      expect(notice!.title, contains('프로비저닝'));
      expect(notice.body, contains('Signing & Capabilities'));
    });

    test('ignores unrelated compiler errors', () {
      expect(
        SigningFailureNotification.classify(
          'Swift compiler: cannot find type Foo',
        ),
        isNull,
      );
    });
  });
}
