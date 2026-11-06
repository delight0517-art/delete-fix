#!/usr/bin/env python3
"""Safe lifecycle CLI for the locally installed Delete Fix macOS app.

`quit` uses Apple Events and waits; it never sends a terminating signal.
`update` quits normally, makes a guarded backup, then uses build_release.sh.
`uninstall` moves only verified Delete Fix bundles to Trash and preserves all
application support, preferences, logs, and project data.
"""

from __future__ import annotations

import argparse
import os
import plistlib
import shutil
import subprocess
import sys
import time
import uuid
from pathlib import Path


APP_ID = "dev.rogan.deletefix"
APP_PATH = Path("/Applications/Delete Fix.app")
APP_EXECUTABLE = APP_PATH / "Contents/MacOS/Delete Fix"
REPO_ROOT = Path(__file__).resolve().parents[1]
BUILD_SCRIPT = REPO_ROOT / "scripts/build_release.sh"
STORAGE_GUARD = Path.home() / "bin/storage-guard"
TRASH = Path.home() / ".Trash"
BUILD_PEAK_GIB = "4"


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


def update_app(timeout_seconds: float) -> None:
    before = bundle_metadata(APP_PATH) if APP_PATH.exists() else None
    if before is None or before.get("CFBundleIdentifier") != APP_ID:
        raise DeleteFixCliError("A verified installed Delete Fix app is required for update.")
    quit_app(timeout_seconds)
    make_update_backup()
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
    subparsers.add_parser("status", help="Read installed version, running state, and rollback count")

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
