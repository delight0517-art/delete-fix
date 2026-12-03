#!/usr/bin/env python3
"""Classify common Xcode signing failures and show a silent macOS notice."""

from __future__ import annotations

import argparse
import os
import re
import subprocess
from pathlib import Path


NOTICES = (
    (
        re.compile(r"PLA Update available|License Agreement.*(?:update|accept|required)|agreement.*must be accepted", re.I),
        "Apple 개발자 약관 확인 필요",
        "developer.apple.com/account의 Membership에서 최신 Apple Developer Program License Agreement를 확인하세요. 조직 계정이면 Account Holder가 검토·동의한 뒤 Delete Fix에서 다시 시도하세요.",
    ),
    (
        re.compile(r"No Accounts|Your team has no devices|No signing certificate.*account", re.I),
        "Xcode 로그인 필요",
        "Xcode → Settings → Accounts에서 사용할 Apple ID에 로그인하고 Team을 확인한 뒤 Delete Fix에서 다시 시도하세요.",
    ),
    (
        re.compile(r"requires a development team|Development team.*not selected|No team found", re.I),
        "Xcode Team 선택 필요",
        "Xcode → Settings → Accounts에서 Team을 확인하고 프로젝트의 각 App/Extension 타깃 → Signing & Capabilities에서 해당 Team을 선택한 뒤 다시 시도하세요.",
    ),
    (
        re.compile(r"private key.*not installed|doesn't have.*private key|missing.*private key|No signing certificate.*private key", re.I),
        "서명 인증서 확인 필요",
        "Xcode → Settings → Accounts → Team → Manage Certificates에서 Apple Development 인증서와 개인 키를 확인하세요. 다른 Mac 인증서를 폐기하기 전 영향부터 확인하세요.",
    ),
    (
        re.compile(r"provisioning profile.*(?:doesn't include|does not include|missing|doesn't match)|App Groups|application-identifier entitlement", re.I),
        "프로비저닝 설정 확인 필요",
        "Xcode → 프로젝트 → 각 App/Extension 타깃 → Signing & Capabilities에서 Team과 Automatically manage signing을 확인하세요. App Groups 등 entitlement가 빠졌다면 Apple Developer의 App ID 설정도 확인하세요.",
    ),
)


def classify(log_text: str) -> tuple[str, str] | None:
    for pattern, title, guidance in NOTICES:
        if pattern.search(log_text):
            return title, guidance
    return None


def _as_script_string(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def notify(title: str, body: str) -> bool:
    script = f"display notification {_as_script_string(body)} with title {_as_script_string('Delete Fix: ' + title)}"
    executable = os.environ.get("DELETEFIX_OSASCRIPT", "/usr/bin/osascript")
    try:
        result = subprocess.run([executable, "-e", script], capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.SubprocessError):
        return False
    return result.returncode == 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--log", required=True, type=Path)
    args = parser.parse_args()
    try:
        log_text = args.log.read_text(errors="replace")
    except OSError as error:
        print(f"Delete Fix: 서명 오류 로그를 읽을 수 없습니다: {error}")
        return 1

    notice = classify(log_text)
    if notice is None:
        return 0

    title, guidance = notice
    print(f"▌ Delete Fix 자동 분석: {title}")
    print(f"▌ 해결 안내: {guidance}")
    if notify(title, f"{args.log.stem}: {guidance}"):
        print("▌ macOS 알림을 요청했습니다. 표시되지 않으면 System Settings → Notifications → Script Editor/osascript 알림 설정을 확인하세요.")
    else:
        print("▌ macOS 알림 전달을 확인할 수 없어 안내를 이 작업 로그에 남겼습니다.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
