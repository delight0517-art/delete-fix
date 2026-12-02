#!/usr/bin/env python3
"""Automated cleanup of build byproducts for Delete Fix projects.

Rule:
  If a built product has had no new download, install, or build activity
  for 3 days (72 hours), its regeneratable build byproducts (e.g. `build/`,
  `.dart_tool/`, intermediate object files, and temporary DerivedData)
  are automatically deleted to keep disk capacity healthy.

Source code, `.git`, config, and active in-flight installs are strictly protected.
"""
from __future__ import annotations

import argparse
import json
import logging
import os
import shutil
import subprocess
import time
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

HOME = Path(os.environ.get("DF_HOME", str(Path.home() / ".deletefix")))
PROJECTS_FILE = HOME / "projects.json"
QUEUE_FILE = HOME / "install-queue.json"
LOGS_DIR = HOME / "logs"
LOG_FILE = HOME / "logs/byproduct-cleaner.log"
APPS_DIR = Path.home() / "Applications"
DELETEFIX_ROOT = Path(__file__).resolve().parents[2]

ALLOWED_BYPRODUCT_BASENAMES = {
    "build",
    "build_local_release",
    ".dart_tool",
    "DerivedData",
    "DeleteFixNativeDerivedData",
}

SUCCESS_LOG_MARKERS = ("✓ 설치 readback 확인:", "App installed:")


def _log_succeeded(path: Path) -> bool:
    try:
        with path.open("rb") as stream:
            stream.seek(0, os.SEEK_END)
            stream.seek(max(0, stream.tell() - 8192))
            tail = stream.read().decode("utf-8", errors="replace")
    except OSError:
        return False
    return any(marker in tail for marker in SUCCESS_LOG_MARKERS)


def _candidate_activity_time(path: Path) -> float:
    timestamps = []
    for candidate in (path,):
        try:
            timestamps.append(candidate.stat().st_mtime)
        except OSError:
            pass
    if path.name == "build":
        candidates = (
            path / "ios/iphoneos/Runner.app",
            path / "macos/Build/Products/Release",
            path / "app/outputs/flutter-apk",
        )
    elif path.name == "build_local_release":
        candidates = (path / "Build/Products/Release-iphoneos",)
    elif path.name == ".dart_tool":
        candidates = tuple(path / name for name in ("package_config.json", "package_graph.json", "version"))
    else:
        candidates = ()
    for candidate in candidates:
        try:
            timestamps.append(candidate.stat().st_mtime)
        except OSError:
            pass
    return max(timestamps, default=0.0)


def _is_allowed_byproduct(path: Path) -> bool:
    """Ensure path is strictly a regeneratable build byproduct."""
    name = path.name
    if name in ALLOWED_BYPRODUCT_BASENAMES:
        return True
    if name.startswith("build-safe"):
        return True
    if name.startswith("Delete Fix prior candidate") and name.endswith(".app"):
        return True
    if name.startswith("Delete Fix.rollback-") and name.endswith(".app"):
        return True
    return False


def _has_open_files(path: Path) -> bool:
    """Check if any process currently holds files open inside path."""
    try:
        res = subprocess.run(
            ["/usr/sbin/lsof", "-t", "+D", str(path)],
            capture_output=True,
            text=True,
            timeout=5,
        )
        # lsof exits 1 with no stderr when nothing is open. Any diagnostic
        # means the safety check was inconclusive, so preserve the candidate.
        return bool(res.stdout.strip()) or bool(res.stderr.strip())
    except (OSError, subprocess.SubprocessError):
        # On error or timeout, be safe and assume files might be open
        return True


def _dir_size(path: Path) -> int:
    """Calculate directory size in bytes."""
    total = 0
    try:
        for entry in os.scandir(path):
            try:
                if entry.is_symlink():
                    continue
                if entry.is_file():
                    total += entry.stat().st_size
                elif entry.is_dir():
                    total += _dir_size(Path(entry.path))
            except (OSError, PermissionError):
                continue
    except (OSError, PermissionError):
        pass
    return total


def read_projects() -> Dict[str, Any]:
    if not PROJECTS_FILE.is_file():
        return {}
    try:
        data = json.loads(PROJECTS_FILE.read_text(encoding="utf-8"))
        return data.get("projects", {})
    except (OSError, ValueError):
        return {}


def read_queue() -> Dict[str, Any]:
    if not QUEUE_FILE.is_file():
        return {}
    try:
        return json.loads(QUEUE_FILE.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def get_last_activity_time(
    project_name: str,
    project_root: Path,
    bundle_id: str,
    queue_data: Dict[str, Any],
    now: Optional[float] = None,
) -> float:
    """Determine the latest timestamp of download/install/build activity for a project."""
    timestamps: List[float] = []

    # 1. Check build logs in ~/.deletefix/logs/
    if LOGS_DIR.is_dir():
        for log_file in LOGS_DIR.glob(f"{project_name}-*.log"):
            try:
                if _log_succeeded(log_file):
                    timestamps.append(log_file.stat().st_mtime)
            except OSError:
                pass

    # 2. Check install-queue entries
    for row in queue_data.values():
        if not isinstance(row, dict):
            continue
        if row.get("bundle") == bundle_id:
            app_path = row.get("app")
            if app_path:
                p = Path(app_path)
                try:
                    if p.exists():
                        timestamps.append(p.stat().st_mtime)
                except OSError:
                    pass

    # 3. Check modification or access times of built products inside the project
    build_dir = project_root / "build"
    if build_dir.is_dir():
        try:
            timestamps.append(build_dir.stat().st_mtime)
            for cand in [
                build_dir / "ios/iphoneos/Runner.app",
                build_dir / "macos/Build/Products/Release",
                build_dir / "app/outputs/flutter-apk",
            ]:
                if cand.exists():
                    timestamps.append(cand.stat().st_mtime)
        except OSError:
            pass

    return max(timestamps) if timestamps else 0.0


def is_active_pending_install(path: Path, queue_data: Dict[str, Any]) -> bool:
    """Check if the path contains a candidate currently pending installation."""
    try:
        resolved_path = str(path.resolve())
        for row in queue_data.values():
            if not isinstance(row, dict):
                continue
            if row.get("state") == "pending":
                app_path = row.get("app")
                if app_path and isinstance(app_path, str):
                    try:
                        resolved_app = str(Path(app_path).resolve())
                        if resolved_app.startswith(resolved_path):
                            return True
                    except OSError:
                        continue
    except OSError:
        pass
    return False


def clean_stale_byproducts(
    max_age_days: float = 3.0,
    dry_run: bool = False,
    force: bool = False,
    target_project: Optional[str] = None,
) -> Dict[str, Any]:
    """Scan and prune build byproducts older than max_age_days with no download/install activity."""
    now = time.time()
    cutoff_seconds = max_age_days * 86400.0
    projects = read_projects()
    queue_data = read_queue()

    cleaned: List[Dict[str, Any]] = []
    skipped: List[Dict[str, Any]] = []
    total_freed_bytes = 0

    # Ensure Delete Fix repo itself is also considered
    all_projects = dict(projects)
    if "deletefix-app" not in all_projects and DELETEFIX_ROOT.is_dir():
        all_projects["deletefix-app"] = {
            "rootPath": str(DELETEFIX_ROOT),
            "bundleId": "dev.rogan.deletefix",
            "platform": "macos",
        }

    for name, p_data in all_projects.items():
        if target_project and name != target_project:
            continue

        root_path = Path(p_data.get("rootPath", ""))
        if not root_path.is_dir():
            continue

        bundle_id = p_data.get("bundleId", "")
        last_activity = get_last_activity_time(
            name, root_path, bundle_id, queue_data, now=now
        )
        age_seconds = now - last_activity if last_activity > 0 else float("inf")
        age_days = age_seconds / 86400.0

        is_stale = force or (last_activity > 0 and age_seconds >= cutoff_seconds)
        # If no activity recorded ever, but build folder exists and is old
        build_dir = root_path / "build"
        if not is_stale and build_dir.is_dir():
            try:
                b_mtime = build_dir.stat().st_mtime
                if now - b_mtime >= cutoff_seconds:
                    is_stale = True
            except OSError:
                pass

        if not is_stale:
            skipped.append({
                "project": name,
                "reason": f"Active within {max_age_days} days ({age_days:.1f}d ago)",
                "path": str(root_path),
            })
            continue

        # Collect byproduct candidates
        candidates: List[Path] = []
        for sub in ["build", ".dart_tool", "build-safe66"]:
            c = root_path / sub
            if c.is_dir():
                candidates.append(c)
        xcode_build = root_path / "ios/build_local_release"
        if xcode_build.is_dir():
            candidates.append(xcode_build)

        # Check for any extra build-safe* directories
        try:
            for extra in root_path.glob("build-safe*"):
                if extra.is_dir() and extra not in candidates:
                    candidates.append(extra)
        except OSError:
            pass

        for c_path in candidates:
            # 1. Allowlist safety
            if not _is_allowed_byproduct(c_path):
                skipped.append({
                    "project": name,
                    "path": str(c_path),
                    "reason": "Not in byproduct allowlist",
                })
                continue

            candidate_activity = _candidate_activity_time(c_path)
            if not force and (candidate_activity <= 0 or now - candidate_activity < cutoff_seconds):
                skipped.append({
                    "project": name,
                    "path": str(c_path),
                    "reason": f"Byproduct was updated within {max_age_days} days",
                })
                continue

            # 2. In-flight install safety
            if not force and is_active_pending_install(c_path, queue_data):
                skipped.append({
                    "project": name,
                    "path": str(c_path),
                    "reason": "Candidate currently pending installation",
                })
                continue

            # 3. Open file safety
            if _has_open_files(c_path):
                skipped.append({
                    "project": name,
                    "path": str(c_path),
                    "reason": "Directory has open files (in use)",
                })
                continue

            # Size calculation
            size = _dir_size(c_path)
            if dry_run:
                cleaned.append({
                    "project": name,
                    "path": str(c_path),
                    "bytes": size,
                    "dry_run": True,
                })
                total_freed_bytes += size
            else:
                try:
                    shutil.rmtree(c_path)
                    cleaned.append({
                        "project": name,
                        "path": str(c_path),
                        "bytes": size,
                        "dry_run": False,
                    })
                    total_freed_bytes += size
                except Exception as exc:
                    skipped.append({
                        "project": name,
                        "path": str(c_path),
                        "reason": f"Delete error: {exc}",
                    })

    # Also clean stale Delete Fix rollback bundles in APPS_DIR older than 3 days
    if target_project is None and APPS_DIR.is_dir():
        for rollback in APPS_DIR.glob("Delete Fix.rollback-*.app"):
            if not rollback.is_dir():
                continue
            try:
                rb_age = (now - rollback.stat().st_mtime) / 86400.0
                if force or rb_age >= max_age_days:
                    if not _has_open_files(rollback):
                        size = _dir_size(rollback)
                        if dry_run:
                            cleaned.append({
                                "project": "Delete Fix Rollback",
                                "path": str(rollback),
                                "bytes": size,
                                "dry_run": True,
                            })
                            total_freed_bytes += size
                        else:
                            shutil.rmtree(rollback)
                            cleaned.append({
                                "project": "Delete Fix Rollback",
                                "path": str(rollback),
                                "bytes": size,
                                "dry_run": False,
                            })
                            total_freed_bytes += size
            except OSError:
                pass

    result = {
        "cutoff_days": max_age_days,
        "freed_bytes": total_freed_bytes,
        "freed_gb": round(total_freed_bytes / (1024**3), 2),
        "cleaned_count": len(cleaned),
        "cleaned": cleaned,
        "skipped_count": len(skipped),
        "skipped": skipped,
    }

    # Record log
    try:
        LOGS_DIR.mkdir(parents=True, exist_ok=True)
        with LOG_FILE.open("a", encoding="utf-8") as f:
            f.write(
                f"[{time.strftime('%Y-%m-%d %H:%M:%S')}] Byproduct cleanup: "
                f"freed={result['freed_gb']}GB, cleaned={result['cleaned_count']}, "
                f"skipped={result['skipped_count']}, dry_run={dry_run}\n"
            )
    except OSError:
        pass

    return result


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Clean Delete Fix build byproducts inactive for >= 3 days."
    )
    parser.add_argument(
        "--days",
        type=float,
        default=3.0,
        help="Age threshold in days without download/install activity (default: 3.0)",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Preview directories to delete without removing them",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="Clean all eligible byproducts regardless of age",
    )
    parser.add_argument(
        "--project",
        type=str,
        default=None,
        help="Target a specific project name",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Output raw JSON result",
    )

    args = parser.parse_args()
    res = clean_stale_byproducts(
        max_age_days=args.days,
        dry_run=args.dry_run,
        force=args.force,
        target_project=args.project,
    )

    if args.json:
        print(json.dumps(res, indent=2, ensure_ascii=False))
    else:
        mode_str = " (DRY-RUN)" if args.dry_run else ""
        print(f"=== Delete Fix Build Byproduct Cleaner{mode_str} ===")
        print(f"Policy: Age >= {args.days} days without download/install activity")
        print(f"Freed Space: {res['freed_gb']} GB ({res['freed_bytes']:,} bytes)")
        print(f"Cleaned Directories: {res['cleaned_count']}")
        for item in res["cleaned"]:
            sz_mb = item["bytes"] / (1024 * 1024)
            print(f"  ✓ [{item['project']}] {item['path']} ({sz_mb:.1f} MB)")
        if res["skipped"]:
            print(f"Skipped / Protected ({res['skipped_count']}):")
            for item in res["skipped"][:10]:
                print(f"  · [{item['project']}] {item['reason']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
