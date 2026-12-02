#!/usr/bin/env python3
"""Safe lifecycle CLI for the locally installed Delete Fix macOS app.

`quit` uses Apple Events and waits; it never sends a terminating signal.
`update` quits normally, makes a guarded backup, then uses build_release.sh.
`uninstall` moves only verified Delete Fix bundles to Trash and preserves all
application support, preferences, logs, and project data.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import time
import uuid
from pathlib import Path


APP_ID = "dev.rogan.deletefix"
APP_PATH = Path("/Applications/Delete Fix.app")
APP_EXECUTABLE = APP_PATH / "Contents/MacOS/Delete Fix"
ROLLBACK_DIR = Path.home() / "Applications"
DF_HOME = Path.home() / ".deletefix"
REPO_ROOT = Path(__file__).resolve().parents[1]
BUILD_SCRIPT = REPO_ROOT / "scripts/build_release.sh"
STORAGE_GUARD = Path.home() / "bin/storage-guard"
TRASH = Path.home() / ".Trash"
BUILD_PEAK_GIB = "2"
UPDATE_PEAK_GIB = "2.25"

STATUS_SCHEMA_VERSION = 1
MAX_STATUS_ITEMS = 50
MAX_TIMELINE_ITEMS = 50
MAX_STATE_FILE_BYTES = 2 * 1024 * 1024
MAX_REASON_CHARS = 160
MAX_ID_CHARS = 120
MAX_SHORT_CHARS = 40

_PATH_RE = re.compile(
    r"(?:(?<![A-Za-z0-9_])~|/(?:Users|home|private|var|tmp|Volumes|Applications|Library|System|opt))(?:/[^\s'\",;)}\]]*)+"
)
_UUID_RE = re.compile(
    r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b"
)
_APPLE_UDID_RE = re.compile(r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{16}\b")
_HEX40_RE = re.compile(r"\b[0-9a-fA-F]{40}\b")
_KV_SECRET_RE = re.compile(
    r"(?i)\b(api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|passwd|authorization|credential)\b(\s*[:=]\s*)(\S+)"
)
_BEARER_RE = re.compile(r"(?i)\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{6,}")
_TOKEN_PREFIX_RE = re.compile(
    r"\b(?:sk-[A-Za-z0-9_-]{8,}|gh[pousr]_[A-Za-z0-9]{8,}|AIza[0-9A-Za-z_-]{16,}|xox[baprs]-[A-Za-z0-9-]{8,})\b"
)
_PEM_RE = re.compile(r"-----BEGIN [A-Z0-9 ]+-----.*", re.DOTALL)
_FULL_SHA_RE = re.compile(r"^[0-9a-fA-F]{40}$")
_SHA_RE = re.compile(r"^[0-9a-fA-F]{7,64}$")


class DeleteFixCliError(RuntimeError):
    pass


def bundle_metadata(bundle_path: Path) -> dict[str, object]:
    info = bundle_path / "Contents/Info.plist"
    try:
        with info.open("rb") as stream:
            value = plistlib.load(stream)
    except (OSError, plistlib.InvalidFileException) as exc:
        raise DeleteFixCliError(f"Cannot read app metadata: {bundle_path}: {exc}") from exc
    if not isinstance(value, dict):
        raise DeleteFixCliError(f"Invalid app metadata: {bundle_path}")
    return value


def version_string(value: object) -> str:
    return str(value) if value is not None else "unknown"


def running_pids() -> list[int]:
    result = subprocess.run(
        ["/bin/ps", "-axo", "pid=,command="],
        check=True,
        capture_output=True,
        text=True,
    )
    executable = str(APP_EXECUTABLE)
    pids: list[int] = []
    for line in result.stdout.splitlines():
        fields = line.strip().split(maxsplit=1)
        if len(fields) != 2:
            continue
        command = fields[1]
        if command == executable or command.startswith(executable + " "):
            try:
                pids.append(int(fields[0]))
            except ValueError:
                continue
    return pids


def quit_app(timeout_seconds: float) -> None:
    pids = running_pids()
    if not pids:
        print("Delete Fix is already closed.")
        return

    result = subprocess.run(
        [
            "/usr/bin/osascript",
            "-e",
            f'tell application id "{APP_ID}" to quit',
        ],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise DeleteFixCliError(
            "Could not request a normal app quit. Check macOS Automation access; "
            f"the process was left untouched. {detail}"
        )

    deadline = time.monotonic() + timeout_seconds
    while time.monotonic() < deadline:
        if not running_pids():
            print("Delete Fix quit normally.")
            return
        time.sleep(0.25)
    raise DeleteFixCliError(
        f"Delete Fix did not exit within {timeout_seconds:g}s; no force-termination was attempted."
    )


def require_storage_guard() -> None:
    if not STORAGE_GUARD.is_file():
        raise DeleteFixCliError(f"Required guarded build command is missing: {STORAGE_GUARD}")
    if not BUILD_SCRIPT.is_file():
        raise DeleteFixCliError(f"Delete Fix build script is missing: {BUILD_SCRIPT}")


def run_guarded_build(*script_args: str, task: str) -> None:
    require_storage_guard()
    command = [
        str(STORAGE_GUARD),
        "run",
        "--task",
        task,
        "--peak-gib",
        BUILD_PEAK_GIB,
        "--target",
        str(REPO_ROOT),
        "--",
        str(BUILD_SCRIPT),
        *script_args,
    ]
    result = subprocess.run(command, cwd=REPO_ROOT)
    if result.returncode != 0:
        raise DeleteFixCliError(f"Guarded Delete Fix build failed with exit {result.returncode}.")


def make_update_backup() -> None:
    require_storage_guard()
    if not APP_PATH.exists():
        raise DeleteFixCliError(f"Installed Delete Fix app not found: {APP_PATH}")
    metadata = bundle_metadata(APP_PATH)
    if metadata.get("CFBundleIdentifier") != APP_ID:
        raise DeleteFixCliError("Installed app bundle ID does not match Delete Fix; update stopped.")
    result = subprocess.run(
        [
            str(STORAGE_GUARD),
            "app-backup-create",
            str(APP_PATH),
            "--app-id",
            APP_ID,
            "--owner",
            "deletefixctl-update",
            "--target",
            "/System/Volumes/Data",
        ]
    )
    if result.returncode != 0:
        raise DeleteFixCliError("Verified pre-update backup failed; update was not started.")


def ensure_update_capacity() -> None:
    """Preflight before touching the running app; reclaim eligible outputs once."""
    require_storage_guard()
    command = [
        str(STORAGE_GUARD),
        "preflight",
        "--peak-gib",
        UPDATE_PEAK_GIB,
        "--target",
        str(REPO_ROOT),
    ]
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode == 0:
        return
    detail = (result.stderr or result.stdout).strip()
    print(f"Storage preflight failed before app quit: {detail}", file=sys.stderr)

    cleaner = REPO_ROOT / "tools/df-deploy/byproduct_cleaner.py"
    if not cleaner.is_file():
        raise DeleteFixCliError("Storage is insufficient and the safe byproduct cleaner is unavailable.")
    cleanup = subprocess.run(
        [sys.executable, str(cleaner), "--days", "0.5", "--json"],
        capture_output=True,
        text=True,
        timeout=180,
    )
    try:
        payload = json.loads(cleanup.stdout) if cleanup.returncode == 0 else {}
        freed_bytes = int(payload.get("freed_bytes", 0)) if isinstance(payload, dict) else 0
    except (ValueError, TypeError):
        freed_bytes = 0
    if freed_bytes <= 0:
        raise DeleteFixCliError(
            "Storage is insufficient; no inactive, age-qualified build output was safe to reclaim."
        )
    print(f"Reclaimed {freed_bytes} bytes of inactive build output; retrying preflight once.")
    retry = subprocess.run(command, capture_output=True, text=True)
    if retry.returncode != 0:
        detail = (retry.stderr or retry.stdout).strip()
        raise DeleteFixCliError(f"Storage remains insufficient after one cleanup: {detail}")


def update_app(timeout_seconds: float) -> None:
    before = bundle_metadata(APP_PATH) if APP_PATH.exists() else None
    if before is None or before.get("CFBundleIdentifier") != APP_ID:
        raise DeleteFixCliError("A verified installed Delete Fix app is required for update.")
    ensure_update_capacity()
    make_update_backup()
    quit_app(timeout_seconds)
    run_guarded_build(
        "--fast",
        "--no-open",
        "--no-notarize",
        task="deletefixctl-update",
    )
    after = bundle_metadata(APP_PATH)
    if after.get("CFBundleIdentifier") != APP_ID:
        raise DeleteFixCliError("Installed bundle identity changed unexpectedly after update.")
    old_build = str(before.get("CFBundleVersion", ""))
    new_build = str(after.get("CFBundleVersion", ""))
    if not new_build or new_build <= old_build:
        raise DeleteFixCliError(
            f"Installed version did not advance ({old_build} -> {new_build}); inspect the retained rollback."
        )
    signature = subprocess.run(
        ["/usr/bin/codesign", "--verify", "--deep", "--strict", str(APP_PATH)],
        capture_output=True,
        text=True,
    )
    if signature.returncode != 0:
        raise DeleteFixCliError("Updated app signature verification failed; retain rollback and inspect it.")
    print(f"Updated Delete Fix: {old_build} -> {new_build}; signed app verified; launch deferred.")


def matching_app_bundles() -> list[Path]:
    bundles: list[Path] = []
    if APP_PATH.exists():
        bundles.append(APP_PATH)
    rollback_dir = Path.home() / "Applications"
    if rollback_dir.is_dir():
        bundles.extend(sorted(rollback_dir.glob("Delete Fix.rollback-*.app")))
    verified: list[Path] = []
    for bundle in bundles:
        if bundle.is_symlink() or not bundle.is_dir():
            raise DeleteFixCliError(f"Refusing to move non-bundle path: {bundle}")
        if bundle_metadata(bundle).get("CFBundleIdentifier") != APP_ID:
            raise DeleteFixCliError(f"Refusing to move bundle with a different identity: {bundle}")
        verified.append(bundle)
    return verified


def confirm_uninstall(yes: bool) -> None:
    if yes:
        return
    if not sys.stdin.isatty():
        raise DeleteFixCliError("Uninstall needs an interactive confirmation or the explicit --yes flag.")
    answer = input("Move only Delete Fix app bundles to Trash? Type DELETE FIX to continue: ")
    if answer != "DELETE FIX":
        raise DeleteFixCliError("Uninstall cancelled; no files were moved.")


def move_bundles_to_trash(bundles: list[Path], trash_dir: Path = TRASH) -> list[Path]:
    trash_dir.mkdir(parents=True, exist_ok=True)
    if not bundles:
        return []
    if any(os.stat(bundle).st_dev != os.stat(trash_dir).st_dev for bundle in bundles):
        raise DeleteFixCliError("App and Trash are on different volumes; refusing a copy-based move.")
    for bundle in bundles:
        if bundle_metadata(bundle).get("CFBundleIdentifier") != APP_ID:
            raise DeleteFixCliError(f"Refusing to move bundle with a different identity: {bundle}")

    moves: list[tuple[Path, Path]] = []
    stamp = time.strftime("%Y%m%d-%H%M%S")
    for bundle in bundles:
        destination = trash_dir / bundle.name
        if destination.exists():
            stem = bundle.name[:-4] if bundle.name.endswith(".app") else bundle.name
            destination = trash_dir / f"{stem} ({stamp}-{uuid.uuid4().hex[:6]}).app"
        moves.append((bundle, destination))

    completed: list[tuple[Path, Path]] = []
    try:
        for source, destination in moves:
            os.rename(source, destination)
            completed.append((source, destination))
    except OSError as exc:
        rollback_errors: list[str] = []
        for source, destination in reversed(completed):
            try:
                os.rename(destination, source)
            except OSError as rollback_exc:
                rollback_errors.append(f"{destination} -> {source}: {rollback_exc}")
        suffix = " Rollback errors: " + "; ".join(rollback_errors) if rollback_errors else ""
        raise DeleteFixCliError(f"Trash move failed; rollback attempted: {exc}.{suffix}") from exc
    return [destination for _, destination in completed]


def uninstall_app(timeout_seconds: float, yes: bool) -> None:
    bundles = matching_app_bundles()
    if not bundles:
        print("No installed Delete Fix app or rollback bundle found.")
        return
    confirm_uninstall(yes)
    quit_app(timeout_seconds)
    # Recheck identity and process state immediately before moving app bundles.
    if running_pids():
        raise DeleteFixCliError("Delete Fix is still running; no app bundle was moved.")
    moved = move_bundles_to_trash(matching_app_bundles())
    print("Moved verified app bundle(s) to Trash:")
    for path in moved:
        print(f"  {path}")
    print("Application Support, preferences, logs, projects, and registered backups were preserved.")


def prune_build_candidates(yes: bool) -> None:
    build_dir = REPO_ROOT / "build"
    if not build_dir.is_dir():
        print("No generated build directory found.")
        return
    candidates = sorted(build_dir.glob("Delete Fix prior candidate *.app"))
    if not candidates:
        print("No old Delete Fix build candidates found.")
        return

    for candidate in candidates:
        if candidate.is_symlink() or candidate.resolve().parent != build_dir.resolve():
            raise DeleteFixCliError(f"Refusing candidate outside the exact build directory: {candidate}")
        if bundle_metadata(candidate).get("CFBundleIdentifier") != APP_ID:
            raise DeleteFixCliError(f"Refusing candidate with a different bundle ID: {candidate}")
        signature = subprocess.run(
            ["/usr/bin/codesign", "--verify", "--deep", "--strict", str(candidate)],
            capture_output=True,
            text=True,
        )
        if signature.returncode != 0:
            raise DeleteFixCliError(f"Refusing an unverifiable candidate bundle: {candidate}")
        open_files = subprocess.run(
            ["/usr/sbin/lsof", "-t", "+D", str(candidate)],
            capture_output=True,
            text=True,
        )
        if open_files.returncode not in (0, 1):
            raise DeleteFixCliError(f"Could not check open-file references for {candidate}")
        if open_files.stdout.strip():
            raise DeleteFixCliError(
                f"Candidate is in use by process(es) {open_files.stdout.strip()}: {candidate}"
            )

    if not yes:
        if not sys.stdin.isatty():
            raise DeleteFixCliError(
                "Candidate cleanup needs interactive confirmation or the explicit --yes flag."
            )
        print("Old generated candidate(s):")
        for candidate in candidates:
            print(f"  {candidate}")
        answer = input("Move these app bundles to Trash? Type DELETE FIX: ")
        if answer != "DELETE FIX":
            raise DeleteFixCliError("Candidate cleanup cancelled; no files were moved.")

    moved = move_bundles_to_trash(candidates)
    print("Moved verified old build candidate(s) to Trash:")
    for path in moved:
        print(f"  {path}")
    print("Trash still uses disk space until you empty it.")


def _sanitize_text(
    value: object,
    *,
    max_len: int = MAX_REASON_CHARS,
    redact_hex40: bool = True,
) -> str:
    if not isinstance(value, str):
        return ""
    text = value.replace("\r", " ").replace("\n", " ").replace("\t", " ")
    text = _PEM_RE.sub("<redacted-secret>", text)
    text = _KV_SECRET_RE.sub(r"\1\2<redacted>", text)
    text = _BEARER_RE.sub(r"\1 <redacted>", text)
    text = _TOKEN_PREFIX_RE.sub("<redacted-token>", text)
    text = _PATH_RE.sub("<redacted-path>", text)
    text = _UUID_RE.sub("<redacted-id>", text)
    text = _APPLE_UDID_RE.sub("<redacted-id>", text)
    if redact_hex40:
        text = _HEX40_RE.sub("<redacted-id>", text)
    text = " ".join(text.split())
    if len(text) > max_len:
        if max_len <= 3:
            return text[:max_len]
        return text[: max_len - 3].rstrip() + "..."
    return text


def _safe_str(value: object, max_len: int = MAX_ID_CHARS) -> str | None:
    if isinstance(value, bool) or value is None:
        return None
    if isinstance(value, int):
        text = str(value)
    elif isinstance(value, str):
        text = _sanitize_text(value, max_len=max_len, redact_hex40=True)
    else:
        return None
    return text or None


def _short_sha(value: object) -> str | None:
    if not isinstance(value, str):
        return None
    cleaned = value.strip().lower()
    if _SHA_RE.fullmatch(cleaned):
        return cleaned[:12]
    return None


def _optional_int(value: object) -> int | None:
    if isinstance(value, bool):
        return None
    if isinstance(value, int):
        return value
    if isinstance(value, float) and math.isfinite(value):
        return int(value)
    return None


def _optional_timestamp(value: object) -> int | None:
    parsed = _optional_int(value)
    if parsed is not None:
        return parsed
    if isinstance(value, str) and value.strip():
        try:
            from datetime import datetime

            return int(datetime.fromisoformat(value.strip().replace("Z", "+00:00")).timestamp())
        except (ValueError, OverflowError):
            return None
    return None


def _fingerprint_id(value: object) -> str | None:
    if not isinstance(value, str):
        return None
    cleaned = value.strip()
    if not cleaned:
        return None
    return hashlib.sha256(cleaned.encode("utf-8")).hexdigest()[:8]


def _read_json_object(path: Path) -> tuple[dict[str, object] | None, str, str]:
    """Safely read a regular JSON object file with size cap and no symlink follow."""
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return None, "missing", "file_not_found"
    except OSError:
        return None, "error", "read_error"

    if not stat.S_ISREG(st.st_mode):
        return None, "error", "non_regular_file"
    if st.st_size > MAX_STATE_FILE_BYTES:
        return None, "error", "file_too_large"

    try:
        raw = path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError):
        return None, "error", "read_error"

    try:
        data = json.loads(raw)
    except ValueError:
        return None, "malformed", "invalid_json"

    if not isinstance(data, dict):
        return None, "malformed", "invalid_root_type"
    return data, "ok", "loaded"


def _collect_app_status(
    app_path: Path,
    rollback_dir: Path,
) -> dict[str, object]:
    app_status = "ok"
    app_reason = "installed"
    installed = False
    bundle_id: str | None = None
    short_version: str | None = None
    build_version: str | None = None
    version: str | None = None

    if not app_path.exists():
        app_status = "missing"
        app_reason = "not_installed"
    elif app_path.is_symlink() or not app_path.is_dir():
        app_status = "malformed"
        app_reason = "invalid_bundle"
    else:
        try:
            metadata = bundle_metadata(app_path)
        except DeleteFixCliError:
            app_status = "malformed"
            app_reason = "invalid_metadata"
        else:
            raw_bundle_id = metadata.get("CFBundleIdentifier")
            bundle_id = _safe_str(raw_bundle_id, MAX_ID_CHARS)
            if raw_bundle_id != APP_ID:
                app_status = "malformed"
                app_reason = "unexpected_bundle_id"
            else:
                installed = True
                short_version = _safe_str(
                    metadata.get("CFBundleShortVersionString"), MAX_SHORT_CHARS
                ) or "unknown"
                build_version = _safe_str(
                    metadata.get("CFBundleVersion"), MAX_SHORT_CHARS
                ) or "unknown"
                version = f"{short_version}+{build_version}"

    running: bool | None = None
    pids: list[int] = []
    try:
        raw_pids = running_pids()
    except (DeleteFixCliError, OSError, subprocess.SubprocessError):
        if app_status == "ok":
            app_status = "error"
            app_reason = "process_check_failed"
    else:
        pids = sorted({int(pid) for pid in raw_pids if isinstance(pid, int) and not isinstance(pid, bool)})[
            :MAX_STATUS_ITEMS
        ]
        running = bool(pids)

    rollback_count = 0
    rollback_malformed_count = 0
    try:
        if rollback_dir.is_dir():
            for bundle in sorted(rollback_dir.glob("Delete Fix.rollback-*.app")):
                if bundle.is_symlink() or not bundle.is_dir():
                    rollback_malformed_count += 1
                    continue
                try:
                    meta = bundle_metadata(bundle)
                except DeleteFixCliError:
                    rollback_malformed_count += 1
                    continue
                if meta.get("CFBundleIdentifier") != APP_ID:
                    rollback_malformed_count += 1
                    continue
                rollback_count += 1
    except OSError:
        if app_status == "ok":
            app_status = "error"
            app_reason = "rollback_check_failed"
    else:
        if rollback_malformed_count > 0 and app_status == "ok":
            app_status = "malformed"
            app_reason = "malformed_rollback_bundle"

    return {
        "status": app_status,
        "reason": app_reason,
        "installed": installed,
        "bundleId": bundle_id,
        "version": version,
        "shortVersion": short_version,
        "buildVersion": build_version,
        "running": running,
        "runningPids": pids,
        "rollbackCount": rollback_count,
        "rollbackMalformedCount": rollback_malformed_count,
        "userData": "preserved",
    }


def _summarize_auto_update(df_home: Path) -> dict[str, object]:
    data, status, reason = _read_json_object(df_home / "auto-update.json")
    if data is None:
        return {
            "status": status,
            "reason": reason,
            "totalCount": 0,
            "returnedCount": 0,
            "malformedCount": 0,
            "truncated": False,
            "statusCounts": {},
            "projects": [],
        }

    valid_projects: list[dict[str, object]] = []
    status_counts: dict[str, int] = {}
    malformed_count = 0

    for raw_name, entry in sorted(data.items(), key=lambda pair: str(pair[0])):
        project_name = _safe_str(raw_name, MAX_ID_CHARS)
        if not project_name or not isinstance(entry, dict):
            malformed_count += 1
            continue
        proj_status = _safe_str(entry.get("status"), MAX_SHORT_CHARS) or "unknown"
        raw_reason = entry.get("reason")
        if isinstance(raw_reason, str) and _FULL_SHA_RE.fullmatch(raw_reason.strip()):
            proj_reason = f"commit {raw_reason.strip().lower()[:12]}"
        else:
            proj_reason = _sanitize_text(raw_reason, max_len=MAX_REASON_CHARS, redact_hex40=True)
        if not proj_reason:
            proj_reason = proj_status
        status_counts[proj_status] = status_counts.get(proj_status, 0) + 1
        transient = _optional_int(entry.get("transient"))
        valid_projects.append(
            {
                "project": project_name,
                "status": proj_status,
                "reason": proj_reason,
                "checkedAt": _optional_int(entry.get("checkedAt")),
                "builtHead": _short_sha(entry.get("built_head")),
                "failedHead": _short_sha(entry.get("failed_head")),
                "transientRetries": transient if transient is not None and transient >= 0 else 0,
            }
        )

    bounded = valid_projects[:MAX_STATUS_ITEMS]
    section_status = "malformed" if malformed_count > 0 else "ok"
    section_reason = "malformed_entries_skipped" if malformed_count > 0 else "loaded"
    return {
        "status": section_status,
        "reason": section_reason,
        "totalCount": len(valid_projects) + malformed_count,
        "returnedCount": len(bounded),
        "malformedCount": malformed_count,
        "truncated": len(valid_projects) > MAX_STATUS_ITEMS,
        "statusCounts": dict(sorted(status_counts.items())),
        "projects": bounded,
    }


def _summarize_install_queue(df_home: Path) -> dict[str, object]:
    data, status, reason = _read_json_object(df_home / "install-queue.json")
    if data is None:
        return {
            "status": status,
            "reason": reason,
            "counts": {
                "total": 0,
                "pending": 0,
                "installed": 0,
                "blocked": 0,
                "other": 0,
                "malformed": 0,
            },
            "returnedCount": 0,
            "truncated": False,
            "items": [],
        }

    counts = {
        "total": 0,
        "pending": 0,
        "installed": 0,
        "blocked": 0,
        "other": 0,
        "malformed": 0,
    }
    valid_items: list[dict[str, object]] = []

    for raw_key, row in data.items():
        if not isinstance(row, dict):
            counts["malformed"] += 1
            continue
        key_device: str | None = None
        key_bundle: str | None = None
        if isinstance(raw_key, str) and ":" in raw_key:
            left, right = raw_key.rsplit(":", 1)
            key_device = left or None
            key_bundle = right or None

        bundle = _safe_str(row.get("bundle"), MAX_ID_CHARS) or _safe_str(key_bundle, MAX_ID_CHARS)
        if not bundle:
            counts["malformed"] += 1
            continue
        state = _safe_str(row.get("state"), MAX_SHORT_CHARS) or "unknown"
        if state in ("pending", "installed", "blocked"):
            counts[state] += 1
        else:
            counts["other"] += 1

        detail = _sanitize_text(row.get("detail"), max_len=MAX_REASON_CHARS, redact_hex40=True)
        if not detail:
            detail = "queued" if state == "pending" else state

        device_source = row.get("device") if isinstance(row.get("device"), str) else key_device
        revision_raw = row.get("revision")
        revision = (
            revision_raw.strip().lower()[:8]
            if isinstance(revision_raw, str) and re.fullmatch(r"[0-9a-fA-F]{8,64}", revision_raw.strip())
            else None
        )

        valid_items.append(
            {
                "bundle": bundle,
                "version": _safe_str(row.get("version"), MAX_SHORT_CHARS) or "unknown",
                "build": _safe_str(row.get("build"), MAX_SHORT_CHARS) or "unknown",
                "state": state,
                "reason": detail,
                "deviceFingerprint": _fingerprint_id(device_source),
                "revision": revision,
            }
        )

    counts["total"] = (
        counts["pending"]
        + counts["installed"]
        + counts["blocked"]
        + counts["other"]
        + counts["malformed"]
    )

    state_priority = {"pending": 0, "blocked": 1, "other": 2, "installed": 3}
    valid_items.sort(
        key=lambda item: (
            state_priority.get(str(item["state"]), 2),
            str(item["bundle"]),
            str(item["deviceFingerprint"] or ""),
        )
    )
    bounded = valid_items[:MAX_STATUS_ITEMS]
    section_status = "malformed" if counts["malformed"] > 0 else "ok"
    section_reason = "malformed_entries_skipped" if counts["malformed"] > 0 else "loaded"
    return {
        "status": section_status,
        "reason": section_reason,
        "counts": counts,
        "returnedCount": len(bounded),
        "truncated": len(valid_items) > MAX_STATUS_ITEMS,
        "items": bounded,
    }


def _summarize_repair_requests(df_home: Path) -> dict[str, object]:
    repair_dir = df_home / "repair-requests"
    try:
        st = os.lstat(repair_dir)
    except FileNotFoundError:
        return {
            "status": "missing",
            "reason": "directory_not_found",
            "pendingCount": 0,
            "handledCount": 0,
            "malformedCount": 0,
            "returnedCount": 0,
            "truncated": False,
            "items": [],
        }
    except OSError:
        return {
            "status": "error",
            "reason": "read_error",
            "pendingCount": 0,
            "handledCount": 0,
            "malformedCount": 0,
            "returnedCount": 0,
            "truncated": False,
            "items": [],
        }

    if not stat.S_ISDIR(st.st_mode):
        return {
            "status": "malformed",
            "reason": "not_a_directory",
            "pendingCount": 0,
            "handledCount": 0,
            "malformedCount": 0,
            "returnedCount": 0,
            "truncated": False,
            "items": [],
        }

    pending_count = 0
    handled_count = 0
    malformed_count = 0
    items: list[dict[str, object]] = []

    try:
        with os.scandir(repair_dir) as scan:
            entries = list(scan)
    except OSError:
        return {
            "status": "error",
            "reason": "read_error",
            "pendingCount": 0,
            "handledCount": 0,
            "malformedCount": 0,
            "returnedCount": 0,
            "truncated": False,
            "items": [],
        }

    for entry in entries:
        name = entry.name
        if not name.endswith(".json"):
            continue
        if name.endswith(".handled.json"):
            handled_count += 1
            continue

        pending_count += 1
        req_id = _safe_str(name[:-5], MAX_ID_CHARS) or "unnamed"
        raw, file_status, file_reason = _read_json_object(Path(entry.path))
        if raw is None:
            malformed_count += 1
            items.append(
                {
                    "id": req_id,
                    "status": "malformed",
                    "reason": file_reason if file_status != "ok" else "invalid_json",
                    "project": None,
                    "bundleId": None,
                    "head": None,
                    "engine": None,
                    "nativeIos": None,
                    "createdAt": None,
                    "deviceFingerprint": None,
                }
            )
            continue

        items.append(
            {
                "id": req_id,
                "status": "pending",
                "reason": "pending_repair",
                "project": _safe_str(raw.get("project"), MAX_ID_CHARS),
                "bundleId": _safe_str(raw.get("bundleId"), MAX_ID_CHARS),
                "head": _short_sha(raw.get("head")),
                "engine": _safe_str(raw.get("engine"), MAX_SHORT_CHARS),
                "nativeIos": raw.get("nativeIos") if isinstance(raw.get("nativeIos"), bool) else None,
                "createdAt": _optional_int(raw.get("createdAt")),
                "deviceFingerprint": _fingerprint_id(raw.get("deviceId")),
            }
        )

    items.sort(
        key=lambda item: (
            0 if item["status"] == "pending" else 1,
            -(item["createdAt"] if isinstance(item["createdAt"], int) else 0),
            str(item["id"]),
        )
    )
    bounded = items[:MAX_STATUS_ITEMS]
    section_status = "malformed" if malformed_count > 0 else "ok"
    section_reason = "malformed_request_files" if malformed_count > 0 else "loaded"
    return {
        "status": section_status,
        "reason": section_reason,
        "pendingCount": pending_count,
        "handledCount": handled_count,
        "malformedCount": malformed_count,
        "returnedCount": len(bounded),
        "truncated": len(items) > MAX_STATUS_ITEMS,
        "items": bounded,
    }


def _collect_recent_actions(
    df_home: Path,
    limit: int = MAX_TIMELINE_ITEMS,
    attempts_path: Path | None = None,
) -> list[dict[str, object]]:
    """Safely build a read-only, sanitized chronological timeline of local lifecycle actions."""
    timeline: list[dict[str, object]] = []

    # 1. auto-update records
    au_data, _, _ = _read_json_object(df_home / "auto-update.json")
    if isinstance(au_data, dict):
        for raw_proj, entry in au_data.items():
            if not isinstance(entry, dict):
                continue
            project = _safe_str(raw_proj, MAX_ID_CHARS) or "unknown"
            raw_ts = entry.get("checkedAt")
            if raw_ts is None:
                raw_ts = entry.get("timestamp")
            timestamp = _optional_timestamp(raw_ts)
            state = _safe_str(entry.get("status"), MAX_SHORT_CHARS) or "unknown"

            raw_reason = entry.get("reason")
            if isinstance(raw_reason, str) and _FULL_SHA_RE.fullmatch(raw_reason.strip()):
                detail = f"commit {raw_reason.strip().lower()[:12]}"
            else:
                detail = _sanitize_text(raw_reason, max_len=MAX_REASON_CHARS, redact_hex40=True)
            if not detail:
                detail = state

            timeline.append(
                {
                    "source": "auto_update",
                    "action": "check",
                    "status": state,
                    "target": project,
                    "timestamp": timestamp,
                    "detail": detail,
                    "commit": _short_sha(entry.get("built_head") or entry.get("failed_head")),
                    "deviceFingerprint": None,
                }
            )

    # 2. install-queue records
    iq_data, _, _ = _read_json_object(df_home / "install-queue.json")
    if isinstance(iq_data, dict):
        for raw_key, row in iq_data.items():
            if not isinstance(row, dict):
                continue
            key_device: str | None = None
            key_bundle: str | None = None
            if isinstance(raw_key, str) and ":" in raw_key:
                left, right = raw_key.rsplit(":", 1)
                key_device = left or None
                key_bundle = right or None

            bundle = _safe_str(row.get("bundle"), MAX_ID_CHARS) or _safe_str(key_bundle, MAX_ID_CHARS) or "unknown"
            raw_ts = (
                row.get("updatedAt")
                or row.get("installedAt")
                or row.get("attemptedAt")
                or row.get("timestamp")
                or row.get("createdAt")
            )
            timestamp = _optional_timestamp(raw_ts)
            state = _safe_str(row.get("state"), MAX_SHORT_CHARS) or "unknown"

            raw_detail = row.get("detail") or row.get("reason") or row.get("message")
            detail = _sanitize_text(raw_detail, max_len=MAX_REASON_CHARS, redact_hex40=True)
            if not detail:
                detail = "queued" if state == "pending" else state

            device_source = row.get("device") if isinstance(row.get("device"), str) else key_device
            revision_raw = row.get("revision")
            revision = (
                revision_raw.strip().lower()[:8]
                if isinstance(revision_raw, str) and re.fullmatch(r"[0-9a-fA-F]{8,64}", revision_raw.strip())
                else None
            )
            queue_timestamp = _optional_timestamp(
                row.get("updatedAt")
                or row.get("installedAt")
                or row.get("attemptedAt")
                or row.get("timestamp")
                or row.get("createdAt")
            )

            timeline.append(
                {
                    "source": "install_queue",
                    "action": "install",
                    "status": state,
                    "target": bundle,
                    "timestamp": timestamp,
                    "detail": detail,
                    "commit": revision,
                    "deviceFingerprint": _fingerprint_id(device_source),
                    "timestamp": queue_timestamp,
                }
            )

    # 3. repair-requests records (pending and handled)
    repair_dir = df_home / "repair-requests"
    try:
        st = os.lstat(repair_dir)
        is_dir = stat.S_ISDIR(st.st_mode)
    except OSError:
        is_dir = False

    if is_dir:
        try:
            with os.scandir(repair_dir) as scan:
                entries = list(scan)
        except OSError:
            entries = []

        for entry in entries:
            name = entry.name
            if not name.endswith(".json"):
                continue
            is_handled = name.endswith(".handled.json")
            req_id = _safe_str(name[:-13] if is_handled else name[:-5], MAX_ID_CHARS) or "unnamed"

            raw, file_status, file_reason = _read_json_object(Path(entry.path))
            if raw is None or not isinstance(raw, dict):
                # Malformed file record safely captured with file reason
                timeline.append(
                    {
                        "source": "repair_requests",
                        "action": "repair_handoff",
                        "status": "malformed",
                        "target": req_id,
                        "timestamp": None,
                        "detail": file_reason if file_status != "ok" else "invalid_json",
                        "commit": None,
                        "deviceFingerprint": None,
                    }
                )
                continue

            target_val = (
                _safe_str(raw.get("project"), MAX_ID_CHARS)
                or _safe_str(raw.get("bundleId"), MAX_ID_CHARS)
                or req_id
            )
            raw_ts = (
                raw.get("handledAt")
                or raw.get("createdAt")
                or raw.get("timestamp")
                or raw.get("updatedAt")
            )
            timestamp = _optional_timestamp(raw_ts)
            state = "handled" if is_handled else "pending"

            raw_detail = raw.get("reason") or raw.get("detail") or raw.get("status")
            detail = _sanitize_text(raw_detail, max_len=MAX_REASON_CHARS, redact_hex40=True)
            if not detail:
                detail = "repair_handled" if is_handled else "pending_repair"

            timeline.append(
                {
                    "source": "repair_requests",
                    "action": "repair_handoff",
                    "status": state,
                    "target": target_val,
                    "timestamp": timestamp,
                    "detail": detail,
                    "commit": _short_sha(raw.get("head")),
                    "deviceFingerprint": _fingerprint_id(raw.get("deviceId")),
                }
            )

    # 4. Exact installer attempts: keep outcomes and app identity, never paths or UDIDs.
    attempts_path = attempts_path or Path.home() / "Library/Logs/Delete Fix/iphone_install_attempts.jsonl"
    try:
        st = os.lstat(attempts_path)
        if stat.S_ISREG(st.st_mode) and st.st_size <= MAX_STATE_FILE_BYTES:
            raw_lines = attempts_path.read_text(encoding="utf-8").splitlines()[-MAX_TIMELINE_ITEMS:]
        else:
            raw_lines = []
    except (OSError, UnicodeDecodeError):
        raw_lines = []
    for line in raw_lines:
        try:
            raw = json.loads(line)
        except ValueError:
            continue
        if not isinstance(raw, dict):
            continue
        event = _safe_str(raw.get("event"), MAX_SHORT_CHARS)
        outcome = _sanitize_text(raw.get("outcome"), max_len=MAX_REASON_CHARS, redact_hex40=True)
        target = _safe_str(raw.get("bundleId"), MAX_ID_CHARS) or _safe_str(raw.get("app"), MAX_ID_CHARS)
        if not event or not target:
            continue
        timeline.append(
            {
                "source": "install_attempt",
                "action": event,
                "status": outcome or "unknown",
                "target": target,
                "timestamp": _optional_timestamp(raw.get("timestamp")),
                "detail": _sanitize_text(raw.get("route"), max_len=MAX_REASON_CHARS),
                "commit": None,
                "deviceFingerprint": _fingerprint_id(raw.get("targetDeviceUdid")),
            }
        )

    max_count = max(0, limit)
    priority = {"install_attempt": 0, "repair_requests": 1, "install_queue": 2, "auto_update": 3}
    timeline.sort(
        key=lambda item: (
            1 if item["timestamp"] is None else 0,
            -(item["timestamp"] if isinstance(item["timestamp"], int) else 0),
            priority.get(str(item["source"]), 4),
            str(item["target"]),
        )
    )
    if max_count == 0:
        return []
    install_events = [item for item in timeline if item["source"] == "install_attempt"]
    other_events = [item for item in timeline if item["source"] != "install_attempt"]
    selected_installs = install_events[: max(1, max_count // 2)]
    remaining = max_count - len(selected_installs)
    selected_others = other_events[:remaining]
    return sorted(
        selected_installs + selected_others,
        key=lambda item: (
            1 if item["timestamp"] is None else 0,
            -(item["timestamp"] if isinstance(item["timestamp"], int) else 0),
            priority.get(str(item["source"]), 4),
            str(item["target"]),
        ),
    )


def collect_status(
    *,
    app_path: Path | None = None,
    rollback_dir: Path | None = None,
    df_home: Path | None = None,
    now: int | None = None,
) -> dict[str, object]:
    target_app = APP_PATH if app_path is None else app_path
    target_rollbacks = ROLLBACK_DIR if rollback_dir is None else rollback_dir
    target_df_home = DF_HOME if df_home is None else df_home

    app_info = _collect_app_status(target_app, target_rollbacks)
    auto_update_info = _summarize_auto_update(target_df_home)
    install_queue_info = _summarize_install_queue(target_df_home)
    repair_requests_info = _summarize_repair_requests(target_df_home)
    recent_actions = _collect_recent_actions(
        target_df_home,
    )

    issues: list[str] = []
    if app_info["status"] == "missing":
        issues.append("app_not_installed")
    elif app_info["status"] in ("malformed", "error"):
        issues.append(f"app_{app_info['reason']}")

    if auto_update_info["status"] in ("malformed", "error"):
        issues.append(f"auto_update_{auto_update_info['reason']}")
    if install_queue_info["status"] in ("malformed", "error"):
        issues.append(f"install_queue_{install_queue_info['reason']}")
    if repair_requests_info["status"] in ("malformed", "error"):
        issues.append(f"repair_requests_{repair_requests_info['reason']}")

    if not issues:
        overall_status = "ok"
        overall_reason = "ok"
    elif len(issues) == 1:
        overall_status = "degraded"
        overall_reason = issues[0]
    else:
        overall_status = "degraded"
        overall_reason = "multiple_issues"

    return {
        "schemaVersion": STATUS_SCHEMA_VERSION,
        "status": overall_status,
        "reason": overall_reason,
        "issues": issues,
        "generatedAt": int(time.time()) if now is None else int(now),
        "readOnly": True,
        "app": app_info,
        "autoUpdate": auto_update_info,
        "installQueue": install_queue_info,
        "repairRequests": repair_requests_info,
        "recentActions": recent_actions,
    }


def show_status_json() -> None:
    print(json.dumps(collect_status(), indent=2, ensure_ascii=False))


def show_status() -> None:
    if not APP_PATH.exists():
        print(f"installed=false path={APP_PATH}")
    else:
        metadata = bundle_metadata(APP_PATH)
        if metadata.get("CFBundleIdentifier") != APP_ID:
            raise DeleteFixCliError("The app at the installed path has an unexpected bundle ID.")
        print(
            "installed=true "
            f"version={version_string(metadata.get('CFBundleShortVersionString'))}+"
            f"{version_string(metadata.get('CFBundleVersion'))} path={APP_PATH}"
        )
    pids = running_pids()
    print(f"running={'true' if pids else 'false'} pids={','.join(map(str, pids)) or '-'}")
    rollback_bundles = [bundle for bundle in matching_app_bundles() if bundle != APP_PATH]
    print(f"rollback_bundles={len(rollback_bundles)} user_data=preserved")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="deletefixctl",
        description="Safely quit, rebuild, update, inspect, or uninstall Delete Fix on macOS.",
    )
    subparsers = parser.add_subparsers(dest="command", required=True)
    status_parser = subparsers.add_parser(
        "status",
        help="Read installed version, running state, rollback count, and optional JSON API summary",
    )
    status_parser.add_argument(
        "--json",
        action="store_true",
        dest="as_json",
        help="Emit read-only machine-readable JSON status (schema v1)",
    )

    quit_parser = subparsers.add_parser("quit", help="Request a normal quit and wait; never force-kills")
    quit_parser.add_argument("--timeout", type=float, default=30.0, help="Quit wait in seconds (default: 30)")

    subparsers.add_parser("rebuild", help="Build and sign a candidate without installing or opening it")

    update_parser = subparsers.add_parser("update", help="Gracefully quit, back up, rebuild, and install")
    update_parser.add_argument("--timeout", type=float, default=30.0, help="Quit wait in seconds (default: 30)")

    uninstall_parser = subparsers.add_parser("uninstall", help="Move verified app/rollback bundles to Trash")
    uninstall_parser.add_argument("--timeout", type=float, default=30.0, help="Quit wait in seconds (default: 30)")
    uninstall_parser.add_argument("--yes", action="store_true", help="Confirm moving app bundles to Trash")
    prune_parser = subparsers.add_parser(
        "prune-build-candidates",
        help="Move inactive, signed old generated candidate bundles to Trash",
    )
    prune_parser.add_argument("--yes", action="store_true", help="Confirm moving candidates to Trash")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        if args.command == "status":
            if args.as_json:
                show_status_json()
            else:
                show_status()
        elif args.command == "quit":
            quit_app(args.timeout)
        elif args.command == "rebuild":
            run_guarded_build(
                "--fast",
                "--no-install",
                "--no-open",
                "--no-notarize",
                task="deletefixctl-rebuild",
            )
        elif args.command == "update":
            update_app(args.timeout)
        elif args.command == "uninstall":
            uninstall_app(args.timeout, args.yes)
        elif args.command == "prune-build-candidates":
            prune_build_candidates(args.yes)
        return 0
    except (DeleteFixCliError, OSError, subprocess.SubprocessError) as exc:
        print(f"deletefixctl: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
