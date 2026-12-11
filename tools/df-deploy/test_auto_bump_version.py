#!/usr/bin/env python3
"""Unit tests for auto_bump_version.py."""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from auto_bump_version import bump_project_version  # noqa: E402


class AutoBumpVersionTest(unittest.TestCase):
    def test_bumps_flutter_pubspec_and_app_release_info(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'pubspec.yaml').write_text(
                'name: detox\nversion: 1.6.0+515\n',
                encoding='utf-8',
            )
            info_path = root / 'lib' / 'core' / 'constants' / 'app_release_info.dart'
            info_path.parent.mkdir(parents=True)
            info_path.write_text(
                "class AppReleaseInfo {\n  static String buildNumber = '515';\n}\n",
                encoding='utf-8',
            )

            res = bump_project_version(root)
            self.assertTrue(res['bumped'])
            self.assertEqual(res['from'], '515')
            self.assertEqual(res['to'], '516')
            self.assertIn('version: 1.6.0+516', (root / 'pubspec.yaml').read_text(encoding='utf-8'))
            self.assertIn("buildNumber = '516'", info_path.read_text(encoding='utf-8'))

    def test_bumps_xcodegen_project_yml(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'project.yml').write_text(
                'name: RiseSync\nsettings:\n  base:\n    CURRENT_PROJECT_VERSION: "136"\n',
                encoding='utf-8',
            )

            res = bump_project_version(root)
            self.assertTrue(res['bumped'])
            self.assertEqual(res['kind'], 'xcodegen')
            self.assertEqual(res['from'], '136')
            self.assertEqual(res['to'], '137')
            self.assertIn(
                'CURRENT_PROJECT_VERSION: "137"',
                (root / 'project.yml').read_text(encoding='utf-8'),
            )

    def test_returns_false_for_unsupported_directory(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            res = bump_project_version(Path(tmp))
            self.assertFalse(res['bumped'])


if __name__ == '__main__':
    unittest.main()
