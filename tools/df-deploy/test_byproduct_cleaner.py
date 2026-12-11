#!/usr/bin/env python3
"""Unit tests for Delete Fix build byproduct cleaner."""
import json
import os
import shutil
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

import byproduct_cleaner


class TestByproductCleaner(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="df-test-byproduct-"))
        self.df_home = self.tmp / ".deletefix"
        self.df_home.mkdir(parents=True)
        self.orig_df_home = byproduct_cleaner.HOME
        self.orig_proj = byproduct_cleaner.PROJECTS_FILE
        self.orig_queue = byproduct_cleaner.QUEUE_FILE
        self.orig_logs = byproduct_cleaner.LOGS_DIR
        self.orig_log = byproduct_cleaner.LOG_FILE
        self.orig_apps = byproduct_cleaner.APPS_DIR
        self.orig_root = byproduct_cleaner.DELETEFIX_ROOT

        byproduct_cleaner.HOME = self.df_home
        byproduct_cleaner.PROJECTS_FILE = self.df_home / "projects.json"
        byproduct_cleaner.QUEUE_FILE = self.df_home / "install-queue.json"
        byproduct_cleaner.LOGS_DIR = self.df_home / "logs"
        byproduct_cleaner.LOG_FILE = self.df_home / "logs/byproduct-cleaner.log"
        byproduct_cleaner.APPS_DIR = self.tmp / "Applications"
        byproduct_cleaner.DELETEFIX_ROOT = self.tmp / "17AppDelete"

    def tearDown(self):
        byproduct_cleaner.HOME = self.orig_df_home
        byproduct_cleaner.PROJECTS_FILE = self.orig_proj
        byproduct_cleaner.QUEUE_FILE = self.orig_queue
        byproduct_cleaner.LOGS_DIR = self.orig_logs
        byproduct_cleaner.LOG_FILE = self.orig_log
        byproduct_cleaner.APPS_DIR = self.orig_apps
        byproduct_cleaner.DELETEFIX_ROOT = self.orig_root
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_is_allowed_byproduct(self):
        self.assertTrue(byproduct_cleaner._is_allowed_byproduct(Path("/a/b/build")))
        self.assertTrue(byproduct_cleaner._is_allowed_byproduct(Path("/a/b/.dart_tool")))
        self.assertTrue(byproduct_cleaner._is_allowed_byproduct(Path("/a/b/DerivedData")))
        self.assertTrue(byproduct_cleaner._is_allowed_byproduct(Path("/a/b/build-safe66")))
        self.assertTrue(byproduct_cleaner._is_allowed_byproduct(Path("/a/b/Delete Fix prior candidate 1.app")))
        self.assertTrue(byproduct_cleaner._is_allowed_byproduct(Path("/a/b/Delete Fix.rollback-1.app")))

        # Disallowed paths (source code, configs, git)
        self.assertFalse(byproduct_cleaner._is_allowed_byproduct(Path("/a/b/lib")))
        self.assertFalse(byproduct_cleaner._is_allowed_byproduct(Path("/a/b/src")))
        self.assertFalse(byproduct_cleaner._is_allowed_byproduct(Path("/a/b/.git")))
        self.assertFalse(byproduct_cleaner._is_allowed_byproduct(Path("/a/b/.env")))
        self.assertFalse(byproduct_cleaner._is_allowed_byproduct(Path("/a/b/pubspec.yaml")))

    def test_clean_stale_byproducts_age_rule(self):
        proj_dir = self.tmp / "test_app"
        proj_dir.mkdir()
        build_dir = proj_dir / "build"
        build_dir.mkdir()
        (build_dir / "output.txt").write_text("rebuildable output")
        dart_tool = proj_dir / ".dart_tool"
        dart_tool.mkdir()
        (dart_tool / "package_config.json").write_text("{}")
        src_file = proj_dir / "lib.dart"
        src_file.write_text("void main() {}")

        byproduct_cleaner.PROJECTS_FILE.write_text(json.dumps({
            "version": 1,
            "projects": {
                "test-app": {
                    "rootPath": str(proj_dir),
                    "bundleId": "com.test.app",
                    "platform": "ios"
                }
            }
        }))

        # 1. Recent project (activity 1 day ago) -> SHOULD NOT clean
        now = time.time()
        one_day_ago = now - 86400.0
        os.utime(build_dir, (one_day_ago, one_day_ago))

        res = byproduct_cleaner.clean_stale_byproducts(max_age_days=3.0)
        self.assertEqual(res["cleaned_count"], 0)
        self.assertTrue(build_dir.exists())
        self.assertTrue(dart_tool.exists())
        self.assertTrue(src_file.exists())

        # 2. Stale project (activity 4 days ago) -> SHOULD clean byproducts
        four_days_ago = now - (4 * 86400.0)
        os.utime(build_dir, (four_days_ago, four_days_ago))
        os.utime(dart_tool, (four_days_ago, four_days_ago))

        res2 = byproduct_cleaner.clean_stale_byproducts(max_age_days=3.0)
        self.assertGreaterEqual(res2["cleaned_count"], 1)
        self.assertFalse(build_dir.exists())
        self.assertFalse(dart_tool.exists())
        # Source code MUST be preserved!
        self.assertTrue(src_file.exists())

    def test_dry_run_preserves_files(self):
        proj_dir = self.tmp / "dry_app"
        proj_dir.mkdir()
        build_dir = proj_dir / "build"
        build_dir.mkdir()
        (build_dir / "foo.o").write_text("data")

        byproduct_cleaner.PROJECTS_FILE.write_text(json.dumps({
            "version": 1,
            "projects": {
                "dry-app": {
                    "rootPath": str(proj_dir),
                    "bundleId": "com.dry.app",
                    "platform": "ios"
                }
            }
        }))

        four_days_ago = time.time() - (4 * 86400.0)
        os.utime(build_dir, (four_days_ago, four_days_ago))

        res = byproduct_cleaner.clean_stale_byproducts(max_age_days=3.0, dry_run=True)
        self.assertGreaterEqual(res["cleaned_count"], 1)
        # In dry run, file must still exist
        self.assertTrue(build_dir.exists())

    def test_pending_install_protection(self):
        proj_dir = self.tmp / "pending_app"
        proj_dir.mkdir()
        build_dir = proj_dir / "build"
        build_dir.mkdir()
        app_bundle = build_dir / "Runner.app"
        app_bundle.mkdir()

        byproduct_cleaner.PROJECTS_FILE.write_text(json.dumps({
            "version": 1,
            "projects": {
                "pending-app": {
                    "rootPath": str(proj_dir),
                    "bundleId": "com.pending.app",
                    "platform": "ios"
                }
            }
        }))
        byproduct_cleaner.QUEUE_FILE.write_text(json.dumps({
            "dev1:com.pending.app": {
                "app": str(app_bundle),
                "bundle": "com.pending.app",
                "state": "pending"
            }
        }))

        four_days_ago = time.time() - (4 * 86400.0)
        os.utime(build_dir, (four_days_ago, four_days_ago))

        # Because it's pending install, it should be protected from deletion
        res = byproduct_cleaner.clean_stale_byproducts(max_age_days=3.0, force=False)
        self.assertEqual(res["cleaned_count"], 0)
        self.assertTrue(build_dir.exists())


if __name__ == "__main__":
    unittest.main()
