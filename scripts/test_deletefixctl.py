#!/usr/bin/env python3
"""Focused safety tests for deletefixctl's bundle handling."""

from __future__ import annotations

import importlib.util
import plistlib
import tempfile
import unittest
from pathlib import Path


SCRIPT = Path(__file__).with_name("deletefixctl.py")
SPEC = importlib.util.spec_from_file_location("deletefixctl", SCRIPT)
assert SPEC is not None and SPEC.loader is not None
deletefixctl = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(deletefixctl)


def make_bundle(path: Path, bundle_id: str = "dev.rogan.deletefix") -> Path:
    info = path / "Contents/Info.plist"
    info.parent.mkdir(parents=True, exist_ok=True)
    with info.open("wb") as stream:
        plistlib.dump(
            {
                "CFBundleIdentifier": bundle_id,
                "CFBundleShortVersionString": "1.2.0",
                "CFBundleVersion": "2611061829",
            },
            stream,
        )
    return path


class DeleteFixCtlTests(unittest.TestCase):
    def test_trash_move_only_moves_verified_bundles_and_preserves_user_data(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-test-") as tmp:
            root = Path(tmp)
            app = make_bundle(root / "Applications/Delete Fix.app")
            rollback = make_bundle(root / "Applications/Delete Fix.rollback-1.2.0+1.app")
            data_dir = root / "Library/Application Support/dev.rogan.deletefix"
            data_dir.mkdir(parents=True)
            user_data = data_dir / "settings.json"
            user_data.write_text('{"kept":true}', encoding="utf-8")

            moved = deletefixctl.move_bundles_to_trash(
                [app, rollback], root / "Trash"
            )

            self.assertEqual(len(moved), 2)
            self.assertTrue(all(path.exists() for path in moved))
            self.assertFalse(app.exists())
            self.assertFalse(rollback.exists())
            self.assertEqual(user_data.read_text(encoding="utf-8"), '{"kept":true}')

    def test_foreign_bundle_is_rejected_without_moving_anything(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-test-") as tmp:
            root = Path(tmp)
            foreign = make_bundle(root / "Applications/Not Delete Fix.app", "com.example.other")
            with self.assertRaises(deletefixctl.DeleteFixCliError):
                deletefixctl.move_bundles_to_trash([foreign], root / "Trash")
            self.assertTrue(foreign.exists())

    def test_status_version_string_handles_missing_values(self) -> None:
        self.assertEqual(deletefixctl.version_string(None), "unknown")
        self.assertEqual(deletefixctl.version_string(12), "12")


if __name__ == "__main__":
    unittest.main(verbosity=2)
