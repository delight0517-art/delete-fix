#!/usr/bin/env python3
"""Focused safety tests for deletefixctl's bundle handling."""

from __future__ import annotations

import contextlib
import importlib.util
import io
import json
import os
import plistlib
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock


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

    def test_status_text_output_unchanged_without_json_flag(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-text-") as tmp:
            root = Path(tmp)
            app = make_bundle(root / "Applications/Delete Fix.app")
            rollback = make_bundle(root / "Applications/Delete Fix.rollback-1.2.0+1.app")
            buf = io.StringIO()
            with (
                mock.patch.object(deletefixctl, "APP_PATH", app),
                mock.patch.object(deletefixctl, "running_pids", return_value=[4321, 5678]),
                mock.patch.object(deletefixctl, "matching_app_bundles", return_value=[app, rollback]),
                contextlib.redirect_stdout(buf),
            ):
                rc = deletefixctl.main(["status"])

            self.assertEqual(rc, 0)
            self.assertEqual(
                buf.getvalue().splitlines(),
                [
                    f"installed=true version=1.2.0+2611061829 path={app}",
                    "running=true pids=4321,5678",
                    "rollback_bundles=1 user_data=preserved",
                ],
            )

    def test_status_json_healthy_summary_and_redaction(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-json-") as tmp:
            root = Path(tmp)
            app = make_bundle(root / "Applications/Delete Fix.app")
            rollback_dir = root / "UserApps"
            make_bundle(rollback_dir / "Delete Fix.rollback-1.1.0+100.app")

            df_home = root / ".deletefix"
            repair_dir = df_home / "repair-requests"
            repair_dir.mkdir(parents=True)

            raw_udid = "00008120-001234567890001E"
            raw_core_uuid = "A1B2C3D4-E5F6-4789-ABCD-0123456789EF"
            raw_project_path = "/Users/test-user/appDev/secret/onlychat"
            raw_app_path = "/Users/test-user/appDev/secret/onlychat/build/ios/iphoneos/Runner.app"
            raw_log_path = "/Users/test-user/.deletefix/logs/onlychat-20261120.log"
            raw_secret = "sk-" + "test-fixture"
            raw_log_line = "RAW_BUILD_LOG_PRIVATE_LINE_DO_NOT_EXPOSE"
            commit_sha = "abcdef1234567890abcdef1234567890abcdef12"

            (df_home / "auto-update.json").write_text(
                json.dumps(
                    {
                        "onlychat": {
                            "status": "waiting",
                            "reason": (
                                f"blocked at {raw_project_path} for {raw_udid} "
                                f"token={raw_secret}"
                            ),
                            "checkedAt": 1763630100,
                            "built_head": commit_sha,
                            "transient": 2,
                        },
                        "deletefix": {
                            "status": "built",
                            "reason": commit_sha,
                            "checkedAt": 1763630200,
                            "built_head": commit_sha,
                        },
                        "brokenapp": {
                            "status": "failed-known",
                            "reason": "already failed for this commit; waiting for a new commit",
                            "checkedAt": 1763630300,
                            "failed_head": "1234567890abcdef1234567890abcdef12345678",
                        },
                    }
                ),
                encoding="utf-8",
            )

            (df_home / "install-queue.json").write_text(
                json.dumps(
                    {
                        f"{raw_udid}:dev.rogan.installed": {
                            "app": raw_app_path,
                            "bundle": "dev.rogan.installed",
                            "version": "1.0.0",
                            "build": "10",
                            "device": raw_udid,
                            "revision": "1111222233334444",
                            "state": "installed",
                            "detail": "guarded installer exit 0",
                        },
                        f"{raw_core_uuid}:dev.rogan.onlychat": {
                            "app": raw_app_path,
                            "bundle": "dev.rogan.onlychat",
                            "version": "2.1.0",
                            "build": "42",
                            "device": raw_core_uuid,
                            "revision": "aaaabbbbccccdddd",
                            "state": "pending",
                        },
                        f"{raw_udid}:dev.rogan.blocked": {
                            "app": raw_app_path,
                            "bundle": "dev.rogan.blocked",
                            "version": "1.5.0",
                            "build": "9",
                            "device": raw_udid,
                            "revision": "eeeeffff00001111",
                            "state": "blocked",
                            "detail": f"failed reading {raw_app_path} on {raw_core_uuid} Bearer {raw_secret}",
                        },
                    }
                ),
                encoding="utf-8",
            )

            (repair_dir / "onlychat-abcdef12.json").write_text(
                json.dumps(
                    {
                        "project": "onlychat",
                        "projectRoot": raw_project_path,
                        "head": commit_sha,
                        "log": raw_log_path,
                        "engine": "onlychat",
                        "createdAt": 1763630400,
                        "bundleId": "dev.rogan.onlychat",
                        "deviceId": raw_udid,
                        "nativeIos": False,
                        "initialPrompt": f"Build failed.\n{raw_log_line}\nAuthorization: Bearer {raw_secret}",
                    }
                ),
                encoding="utf-8",
            )
            (repair_dir / "old-11111111.handled.json").write_text(
                json.dumps({"project": "old", "initialPrompt": raw_log_line}),
                encoding="utf-8",
            )

            buf = io.StringIO()
            with (
                mock.patch.object(deletefixctl, "APP_PATH", app),
                mock.patch.object(deletefixctl, "ROLLBACK_DIR", rollback_dir),
                mock.patch.object(deletefixctl, "DF_HOME", df_home),
                mock.patch.object(deletefixctl, "running_pids", return_value=[9002, 9001, 9001]),
                contextlib.redirect_stdout(buf),
            ):
                rc = deletefixctl.main(["status", "--json"])

            self.assertEqual(rc, 0)
            raw_out = buf.getvalue()
            for forbidden in (
                raw_udid,
                raw_core_uuid,
                raw_project_path,
                raw_app_path,
                raw_log_path,
                raw_secret,
                raw_log_line,
            ):
                self.assertNotIn(forbidden, raw_out)

            payload = json.loads(raw_out)
            self.assertEqual(payload["schemaVersion"], 1)
            self.assertEqual(payload["status"], "ok")
            self.assertEqual(payload["reason"], "ok")
            self.assertEqual(payload["issues"], [])
            self.assertTrue(payload["readOnly"])

            self.assertEqual(payload["app"]["status"], "ok")
            self.assertEqual(payload["app"]["reason"], "installed")
            self.assertTrue(payload["app"]["installed"])
            self.assertEqual(payload["app"]["version"], "1.2.0+2611061829")
            self.assertTrue(payload["app"]["running"])
            self.assertEqual(payload["app"]["runningPids"], [9001, 9002])
            self.assertEqual(payload["app"]["rollbackCount"], 1)
            self.assertEqual(payload["app"]["rollbackMalformedCount"], 0)

            au = payload["autoUpdate"]
            self.assertEqual(au["status"], "ok")
            self.assertEqual(au["reason"], "loaded")
            self.assertEqual(au["totalCount"], 3)
            self.assertEqual(au["returnedCount"], 3)
            self.assertFalse(au["truncated"])
            self.assertEqual(au["statusCounts"], {"built": 1, "failed-known": 1, "waiting": 1})
            by_proj = {item["project"]: item for item in au["projects"]}
            self.assertEqual(by_proj["deletefix"]["reason"], "commit abcdef123456")
            self.assertEqual(by_proj["deletefix"]["builtHead"], "abcdef123456")
            self.assertEqual(by_proj["brokenapp"]["failedHead"], "1234567890ab")
            self.assertEqual(by_proj["onlychat"]["transientRetries"], 2)
            self.assertIn("<redacted-path>", by_proj["onlychat"]["reason"])
            self.assertIn("<redacted-id>", by_proj["onlychat"]["reason"])
            self.assertIn("<redacted>", by_proj["onlychat"]["reason"])

            iq = payload["installQueue"]
            self.assertEqual(iq["status"], "ok")
            self.assertEqual(
                iq["counts"],
                {"total": 3, "pending": 1, "installed": 1, "blocked": 1, "other": 0, "malformed": 0},
            )
            self.assertEqual([item["state"] for item in iq["items"]], ["pending", "blocked", "installed"])
            self.assertEqual(iq["items"][0]["reason"], "queued")
            self.assertEqual(len(iq["items"][0]["deviceFingerprint"]), 8)
            self.assertIn("<redacted-path>", iq["items"][1]["reason"])

            rr = payload["repairRequests"]
            self.assertEqual(rr["status"], "ok")
            self.assertEqual(rr["pendingCount"], 1)
            self.assertEqual(rr["handledCount"], 1)
            self.assertEqual(rr["malformedCount"], 0)
            self.assertEqual(len(rr["items"]), 1)
            req = rr["items"][0]
            self.assertEqual(req["id"], "onlychat-abcdef12")
            self.assertEqual(req["status"], "pending")
            self.assertEqual(req["project"], "onlychat")
            self.assertEqual(req["bundleId"], "dev.rogan.onlychat")
            self.assertEqual(req["head"], "abcdef123456")
            self.assertEqual(req["engine"], "onlychat")
            self.assertFalse(req["nativeIos"])
            self.assertEqual(len(req["deviceFingerprint"]), 8)
            self.assertNotIn("initialPrompt", req)
            self.assertNotIn("projectRoot", req)
            self.assertNotIn("log", req)

            timeline = payload.get("recentActions")
            self.assertIsInstance(timeline, list)
            self.assertGreaterEqual(len(timeline), 1)
            # Order: newest timestamp first
            timestamps = [item["timestamp"] for item in timeline if item["timestamp"] is not None]
            self.assertEqual(timestamps, sorted(timestamps, reverse=True))
            for item in timeline:
                self.assertIn("source", item)
                self.assertIn("action", item)
                self.assertIn("status", item)
                self.assertIn("target", item)
                self.assertIn("detail", item)

    def test_status_json_missing_files_and_app_not_installed(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-missing-") as tmp:
            root = Path(tmp)
            with mock.patch.object(deletefixctl, "running_pids", return_value=[]):
                payload = deletefixctl.collect_status(
                    app_path=root / "Applications/Delete Fix.app",
                    rollback_dir=root / "UserApps",
                    df_home=root / ".deletefix",
                    now=1763630000,
                )

            self.assertEqual(payload["status"], "degraded")
            self.assertEqual(payload["reason"], "app_not_installed")
            self.assertEqual(payload["app"]["status"], "missing")
            self.assertEqual(payload["app"]["reason"], "not_installed")
            self.assertFalse(payload["app"]["installed"])
            self.assertFalse(payload["app"]["running"])
            self.assertEqual(payload["autoUpdate"]["status"], "missing")
            self.assertEqual(payload["autoUpdate"]["reason"], "file_not_found")
            self.assertEqual(payload["installQueue"]["status"], "missing")
            self.assertEqual(payload["installQueue"]["reason"], "file_not_found")
            self.assertEqual(payload["repairRequests"]["status"], "missing")
            self.assertEqual(payload["repairRequests"]["reason"], "directory_not_found")

    def test_status_json_malformed_files_fail_safely(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-malformed-") as tmp:
            root = Path(tmp)
            app = make_bundle(root / "Applications/Delete Fix.app", bundle_id="com.example.foreign")
            rollback_dir = root / "UserApps"
            bad_rb = rollback_dir / "Delete Fix.rollback-1.0.app/Contents"
            bad_rb.mkdir(parents=True)
            (bad_rb / "Info.plist").write_text("not a plist", encoding="utf-8")

            df_home = root / ".deletefix"
            repair_dir = df_home / "repair-requests"
            repair_dir.mkdir(parents=True)
            (df_home / "auto-update.json").write_text("{broken json", encoding="utf-8")
            (df_home / "install-queue.json").write_text('["not", "an", "object"]', encoding="utf-8")

            (repair_dir / "valid-12345678.json").write_text(
                json.dumps({"project": "onlychat", "head": "abcdef1234567890", "createdAt": 100}),
                encoding="utf-8",
            )
            (repair_dir / "corrupt-00000000.json").write_text("{corrupt", encoding="utf-8")
            (repair_dir / "list-00000001.json").write_text("[]", encoding="utf-8")
            outside = root / "outside.json"
            outside.write_text('{"project": "escaped"}', encoding="utf-8")
            os.symlink(outside, repair_dir / "symlink-00000002.json")

            with mock.patch.object(deletefixctl, "running_pids", return_value=[]):
                payload = deletefixctl.collect_status(
                    app_path=app,
                    rollback_dir=rollback_dir,
                    df_home=df_home,
                    now=1763630000,
                )

            self.assertEqual(payload["status"], "degraded")
            self.assertEqual(payload["reason"], "multiple_issues")
            self.assertEqual(payload["app"]["status"], "malformed")
            self.assertEqual(payload["app"]["reason"], "unexpected_bundle_id")
            self.assertEqual(payload["app"]["rollbackMalformedCount"], 1)
            self.assertEqual(payload["autoUpdate"]["status"], "malformed")
            self.assertEqual(payload["autoUpdate"]["reason"], "invalid_json")
            self.assertEqual(payload["installQueue"]["status"], "malformed")
            self.assertEqual(payload["installQueue"]["reason"], "invalid_root_type")

            rr = payload["repairRequests"]
            self.assertEqual(rr["status"], "malformed")
            self.assertEqual(rr["reason"], "malformed_request_files")
            self.assertEqual(rr["pendingCount"], 4)
            self.assertEqual(rr["malformedCount"], 3)
            by_id = {item["id"]: item for item in rr["items"]}
            self.assertEqual(by_id["valid-12345678"]["status"], "pending")
            self.assertEqual(by_id["corrupt-00000000"]["reason"], "invalid_json")
            self.assertEqual(by_id["list-00000001"]["reason"], "invalid_root_type")
            self.assertEqual(by_id["symlink-00000002"]["reason"], "non_regular_file")

    def test_status_json_bounds_and_partial_malformed_entries(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-bounds-") as tmp:
            root = Path(tmp)
            app = make_bundle(root / "Applications/Delete Fix.app")
            df_home = root / ".deletefix"
            repair_dir = df_home / "repair-requests"
            repair_dir.mkdir(parents=True)

            auto_data: dict[str, object] = {
                f"proj-{i:03d}": {"status": "skip", "reason": "up to date", "checkedAt": 1000 + i}
                for i in range(60)
            }
            auto_data["bad-entry"] = "not-a-dict"
            (df_home / "auto-update.json").write_text(json.dumps(auto_data), encoding="utf-8")

            queue_data: dict[str, object] = {
                f"dev1:com.example.app{i:03d}": {
                    "bundle": f"com.example.app{i:03d}",
                    "version": "1.0.0",
                    "build": str(i),
                    "device": "dev1",
                    "state": "installed",
                }
                for i in range(55)
            }
            queue_data["dev1:com.example.pending1"] = {
                "bundle": "com.example.pending1",
                "version": "2.0.0",
                "build": "1",
                "device": "dev1",
                "state": "pending",
            }
            queue_data["dev1:com.example.pending2"] = {
                "bundle": "com.example.pending2",
                "version": "2.0.0",
                "build": "2",
                "device": "dev1",
                "state": "pending",
            }
            queue_data["dev1:bad"] = "not-a-dict"
            (df_home / "install-queue.json").write_text(json.dumps(queue_data), encoding="utf-8")

            for i in range(55):
                (repair_dir / f"proj-{i:03d}.json").write_text(
                    json.dumps({"project": f"proj-{i:03d}", "createdAt": 2000 + i}),
                    encoding="utf-8",
                )

            with mock.patch.object(deletefixctl, "running_pids", return_value=[]):
                payload = deletefixctl.collect_status(
                    app_path=app,
                    rollback_dir=root / "UserApps",
                    df_home=df_home,
                    now=1763630000,
                )

            self.assertTrue(payload["autoUpdate"]["truncated"])
            self.assertEqual(payload["autoUpdate"]["returnedCount"], deletefixctl.MAX_STATUS_ITEMS)
            self.assertEqual(payload["autoUpdate"]["malformedCount"], 1)
            self.assertEqual(payload["autoUpdate"]["status"], "malformed")

            self.assertTrue(payload["installQueue"]["truncated"])
            self.assertEqual(payload["installQueue"]["returnedCount"], deletefixctl.MAX_STATUS_ITEMS)
            self.assertEqual(payload["installQueue"]["counts"]["pending"], 2)
            self.assertEqual(payload["installQueue"]["counts"]["malformed"], 1)
            self.assertEqual(
                [item["state"] for item in payload["installQueue"]["items"][:2]],
                ["pending", "pending"],
            )

            self.assertTrue(payload["repairRequests"]["truncated"])
            self.assertEqual(payload["repairRequests"]["pendingCount"], 55)
            self.assertEqual(payload["repairRequests"]["returnedCount"], deletefixctl.MAX_STATUS_ITEMS)
            # Newest createdAt sorted first.
            self.assertEqual(payload["repairRequests"]["items"][0]["id"], "proj-054")

    def test_status_json_handles_oversized_file_and_ps_failure(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-err-") as tmp:
            root = Path(tmp)
            app = make_bundle(root / "Applications/Delete Fix.app")
            df_home = root / ".deletefix"
            df_home.mkdir(parents=True)
            (df_home / "auto-update.json").write_text("{" + " " * 200 + "}", encoding="utf-8")

            with (
                mock.patch.object(
                    deletefixctl,
                    "running_pids",
                    side_effect=subprocess.SubprocessError("ps failed"),
                ),
                mock.patch.object(deletefixctl, "MAX_STATE_FILE_BYTES", 32),
            ):
                payload = deletefixctl.collect_status(
                    app_path=app,
                    rollback_dir=root / "UserApps",
                    df_home=df_home,
                    now=1763630000,
                )

            self.assertEqual(payload["status"], "degraded")
            self.assertEqual(payload["app"]["status"], "error")
            self.assertEqual(payload["app"]["reason"], "process_check_failed")
            self.assertIsNone(payload["app"]["running"])
            self.assertEqual(payload["autoUpdate"]["status"], "error")
            self.assertEqual(payload["autoUpdate"]["reason"], "file_too_large")

    def test_status_json_never_queries_device_commands(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-nodev-") as tmp:
            root = Path(tmp)
            app = make_bundle(root / "Applications/Delete Fix.app")
            df_home = root / ".deletefix"
            df_home.mkdir(parents=True)
            fake_ps = subprocess.CompletedProcess(
                args=["/bin/ps", "-axo", "pid=,command="],
                returncode=0,
                stdout=f" 1234 {deletefixctl.APP_EXECUTABLE}\n",
                stderr="",
            )
            with mock.patch.object(deletefixctl.subprocess, "run", return_value=fake_ps) as run_mock:
                payload = deletefixctl.collect_status(
                    app_path=app,
                    rollback_dir=root / "UserApps",
                    df_home=df_home,
                    now=1763630000,
                )

            self.assertEqual(payload["app"]["runningPids"], [1234])
            self.assertEqual(run_mock.call_count, 1)
            self.assertEqual(run_mock.call_args[0][0][0], "/bin/ps")

    def test_recent_actions_sorting_and_limit(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-timeline-") as tmp:
            root = Path(tmp)
            df_home = root / ".deletefix"
            repair_dir = df_home / "repair-requests"
            repair_dir.mkdir(parents=True)

            (df_home / "auto-update.json").write_text(
                json.dumps(
                    {
                        "projA": {"status": "built", "checkedAt": 1000},
                        "projB": {"status": "failed", "checkedAt": 3000},
                    }
                ),
                encoding="utf-8",
            )
            (df_home / "install-queue.json").write_text(
                json.dumps(
                    {
                        "dev1:appX": {"bundle": "appX", "state": "installed", "installedAt": 2000},
                        "dev1:appY": {"bundle": "appY", "state": "pending"},
                    }
                ),
                encoding="utf-8",
            )
            (repair_dir / "rep1.json").write_text(
                json.dumps({"project": "projR", "createdAt": 4000}),
                encoding="utf-8",
            )
            (repair_dir / "rep2.handled.json").write_text(
                json.dumps({"project": "projH", "handledAt": 2500}),
                encoding="utf-8",
            )

            actions = deletefixctl._collect_recent_actions(df_home, limit=10, attempts_path=root / "missing.jsonl")
            self.assertEqual(len(actions), 6)
            self.assertEqual(actions[0]["target"], "projR")
            self.assertEqual(actions[0]["timestamp"], 4000)
            self.assertEqual(actions[1]["target"], "projB")
            self.assertEqual(actions[1]["timestamp"], 3000)
            self.assertEqual(actions[2]["target"], "projH")
            self.assertEqual(actions[2]["timestamp"], 2500)
            self.assertEqual(actions[3]["target"], "appX")
            self.assertEqual(actions[3]["timestamp"], 2000)
            self.assertEqual(actions[4]["target"], "projA")
            self.assertEqual(actions[4]["timestamp"], 1000)
            self.assertEqual(actions[5]["target"], "appY")
            self.assertIsNone(actions[5]["timestamp"])

            limited = deletefixctl._collect_recent_actions(df_home, limit=3, attempts_path=root / "missing.jsonl")
            self.assertEqual(len(limited), 3)
            self.assertEqual([item["target"] for item in limited], ["projR", "projB", "projH"])

    def test_recent_actions_include_sanitized_installer_attempts(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-attempts-") as tmp:
            root = Path(tmp)
            df_home = root / ".deletefix"
            attempts = root / "Library/Logs/Delete Fix/iphone_install_attempts.jsonl"
            attempts.parent.mkdir(parents=True)
            raw_udid = "00008120-001234567890001E"
            raw_path = "/Users/test-user/private/Only Chat.app"
            attempts.write_text(
                json.dumps(
                    {
                        "timestamp": "2026-11-20T11:00:00+00:00",
                        "event": "finished",
                        "bundleId": "dev.rogan.onlychat",
                        "targetDeviceUdid": raw_udid,
                        "route": f"guarded install {raw_path}",
                        "outcome": "failed",
                        "artifact": raw_path,
                    }
                ) + "\n",
                encoding="utf-8",
            )

            actions = deletefixctl._collect_recent_actions(df_home, attempts_path=attempts)

            attempt = next(item for item in actions if item["source"] == "install_attempt")
            self.assertEqual(attempt["target"], "dev.rogan.onlychat")
            self.assertEqual(attempt["timestamp"], 1795172400)
            serialized = json.dumps(attempt)
            self.assertNotIn(raw_udid, serialized)
            self.assertNotIn(raw_path, serialized)
            self.assertEqual(len(attempt["deviceFingerprint"]), 8)

    def test_recent_actions_rejects_symlink_installer_log(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-attempt-link-") as tmp:
            root = Path(tmp)
            df_home = root / ".deletefix"
            outside = root / "outside.jsonl"
            outside.write_text(json.dumps({"event": "finished", "bundleId": "bad"}) + "\n")
            attempts = root / "Library/Logs/Delete Fix/iphone_install_attempts.jsonl"
            attempts.parent.mkdir(parents=True)
            attempts.symlink_to(outside)
            actions = deletefixctl._collect_recent_actions(df_home, attempts_path=attempts)
            self.assertFalse(any(item["source"] == "install_attempt" for item in actions))

    def test_recent_actions_masking_secrets_paths_identifiers(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-tl-mask-") as tmp:
            root = Path(tmp)
            df_home = root / ".deletefix"
            repair_dir = df_home / "repair-requests"
            repair_dir.mkdir(parents=True)

            raw_secret = "sk-" + "test-fixture"
            raw_path = "/Users/test-user/secret/project/file.txt"
            raw_udid = "00008120-001234567890001E"
            raw_uuid = "12345678-1234-1234-1234-123456789abc"

            (df_home / "auto-update.json").write_text(
                json.dumps(
                    {
                        "proj1": {
                            "status": "error",
                            "reason": f"failed at {raw_path} token={raw_secret} for {raw_udid}",
                            "checkedAt": 1000,
                        }
                    }
                ),
                encoding="utf-8",
            )
            (df_home / "install-queue.json").write_text(
                json.dumps(
                    {
                        f"{raw_udid}:app1": {
                            "bundle": "app1",
                            "state": "blocked",
                            "detail": f"install to {raw_path} Bearer {raw_secret} on {raw_uuid}",
                            "device": raw_udid,
                            "installedAt": 1001,
                        }
                    }
                ),
                encoding="utf-8",
            )
            (repair_dir / "rep.json").write_text(
                json.dumps(
                    {
                        "project": "repProj",
                        "deviceId": raw_udid,
                        "reason": f"repair path={raw_path} secret={raw_secret}",
                        "createdAt": 1002,
                    }
                ),
                encoding="utf-8",
            )

            actions = deletefixctl._collect_recent_actions(df_home, limit=10, attempts_path=root / "missing.jsonl")
            serialized = json.dumps(actions)
            self.assertNotIn(raw_secret, serialized)
            self.assertNotIn(raw_path, serialized)
            self.assertNotIn(raw_udid, serialized)
            self.assertNotIn(raw_uuid, serialized)
            self.assertIn("<redacted", serialized)

    def test_recent_actions_malformed_and_oversized_resilience(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-tl-malformed-") as tmp:
            root = Path(tmp)
            df_home = root / ".deletefix"
            repair_dir = df_home / "repair-requests"
            repair_dir.mkdir(parents=True)

            (df_home / "auto-update.json").write_text("not valid json", encoding="utf-8")
            (df_home / "install-queue.json").write_text('["list", "not", "dict"]', encoding="utf-8")
            (repair_dir / "bad1.json").write_text("broken json", encoding="utf-8")
            (repair_dir / "bad2.json").write_text("12345", encoding="utf-8")
            (repair_dir / "good.json").write_text(json.dumps({"project": "p1", "createdAt": 100}), encoding="utf-8")

            actions = deletefixctl._collect_recent_actions(df_home, limit=10, attempts_path=root / "missing.jsonl")
            self.assertIsInstance(actions, list)
            self.assertGreaterEqual(len(actions), 1)
            targets = [item["target"] for item in actions]
            self.assertIn("p1", targets)

    def test_recent_actions_never_calls_device_commands(self) -> None:
        with tempfile.TemporaryDirectory(prefix="deletefixctl-tl-nodev-") as tmp:
            root = Path(tmp)
            df_home = root / ".deletefix"
            df_home.mkdir(parents=True)
            (df_home / "auto-update.json").write_text(json.dumps({"p": {"checkedAt": 10}}), encoding="utf-8")

            with mock.patch.object(deletefixctl.subprocess, "run") as run_mock:
                actions = deletefixctl._collect_recent_actions(
                    df_home, limit=10, attempts_path=root / "missing.jsonl"
                )
                self.assertEqual(len(actions), 1)
                run_mock.assert_not_called()


if __name__ == "__main__":
    unittest.main(verbosity=2)
