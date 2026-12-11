import importlib.util
import unittest
from pathlib import Path
from unittest.mock import patch


MODULE_PATH = Path(__file__).with_name("signing_failure_notice.py")
SPEC = importlib.util.spec_from_file_location("signing_failure_notice", MODULE_PATH)
notice = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(notice)


class SigningFailureNoticeTests(unittest.TestCase):
    def test_apple_agreement_requires_account_holder_action(self):
        result = notice.classify("error: PLA Update available. Review the updated agreement.")
        self.assertIsNotNone(result)
        self.assertEqual(result[0], "Apple 개발자 약관 확인 필요")
        self.assertIn("Account Holder", result[1])

    def test_missing_xcode_account_guides_login(self):
        result = notice.classify("error: No Accounts: Add an account in Xcode Settings.")
        self.assertEqual(result[0], "Xcode 로그인 필요")
        self.assertIn("Xcode → Settings → Accounts", result[1])

    def test_app_group_profile_mismatch_guides_entitlements(self):
        result = notice.classify("Provisioning profile doesn't include the com.apple.security.application-groups entitlement: group.com.isle.app")
        self.assertEqual(result[0], "프로비저닝 설정 확인 필요")
        self.assertIn("App Groups", result[1])

    def test_unrecognized_failure_does_not_emit_signing_notice(self):
        self.assertIsNone(notice.classify("Could not resolve package dependencies"))

    @patch.object(notice.subprocess, "run")
    def test_notification_uses_silent_macos_notification_command(self, run):
        run.return_value.returncode = 0
        self.assertTrue(notice.notify("Xcode 로그인 필요", "Xcode 계정을 확인하세요."))
        args = run.call_args.args[0]
        self.assertEqual(args[1], "-e")
        self.assertIn("display notification", args[2])
        self.assertIn("Delete Fix: Xcode 로그인 필요", args[2])


if __name__ == "__main__":
    unittest.main()
