# Blueprint — iPhone ↔ Mac (CoreDevice) stability

**Goal:** Users rarely hit “Delete Fix can’t see the phone / `devicectl` timeouts / unclean exit during 재설치” without **in-app** recovery text and a single place to read the full story.

## What actually went wrong (field evidence, 2026-05-16)

1. **Xcode Devices** showed the phone under **Disconnected** with **“Browsing on the local area network for …”** — CoreDevice was trying **wireless discovery**, not a stable **USB-backed** tunnel. `devicectl` from Delete Fix then competes with a flaky path and hits **50–95s timeouts** (`devicectl_apps_list_stall`, `ios_auto_recovery_apps_deep_heal_fail`).

2. **Concurrent `devicectl`** — `pgrep -lf devicectl` listed multiple commands (apps, processes, uninstall, details). **Xcode “Preparing …”** or other tools monopolize the same device; timeouts are **contention**, not always “broken cable”.

3. **Low free RAM at crash** (`root_cause_diagnostic :: low_free_ram_at_crash`, ~60–86 MB) — macOS pressure makes GUI apps and `devicectl` **more likely to hang or get SIGKILL**; 재설치 logs show `previous_run_unclean_exit` during `ios_rebuild`.

4. **Restart helped** — clears stuck `devicectl`, resets CoreDevice pairing state, frees RAM. It is a **valid** recovery step, not a failure of Delete Fix alone.

## Product rules (do not regress)

- **USB-first for reliability:** In user-facing copy, always rank **직통 USB · 잠금 해제 · “이 컴퓨터 신뢰”** above “same Wi‑Fi”.
- **Xcode state is user-visible:** Call out **Preparing …** and **Browsing on the local network …** explicitly (Korean + English phrase) so screenshots match the doc.
- **One heavy CoreDevice consumer at a time:** Delete Fix already serializes app list refresh and pauses PhoneDiagnostics during inventory; keep extending that pattern (no parallel `device info apps` storms).
- **Bounded waits:** Keep hard timeouts on `devicectl` so the UI never spins forever; surface **playbook** lines after failure, not only Terminal instructions.
- **Build identity on diagnostics:** Pasted reports must include **앱 빌드** line (`MacIphoneLinkContextReport.copyPlaintext`) so support knows if guidance is stale.

## Code map (where this lives)

| Area | File(s) |
|------|---------|
| App list + heal + gates | `lib/desktop_home.dart` |
| Deep heal after failures | `lib/desktop/ios_auto_recovery.dart` |
| Bounded `devicectl` | `lib/desktop/devicectl_cli.dart` |
| Connection probe + `pgrep` interpretation | `lib/desktop/mac_iphone_link_context_probe.dart` |
| Sheet UI | `lib/desktop/mac_iphone_link_context_sheet.dart` |
| Job log recipes | `lib/desktop/failure_playbook.dart`, matchers `lib/desktop/failure_patterns.dart` |
| Auto-diagnostic bundle | `lib/desktop/diagnostic_classifier.dart` |
| Unclean exit report | `lib/desktop/crash_session_tracker.dart`, `crash_recovery_sheet.dart` |
| Silent trail | `~/Library/Logs/Delete Fix/errors.log` |

## User checklist (canonical order)

1. **Physical:** USB **직결** (허브 지양), 다른 포트/케이블, iPhone **잠금 해제**, **이 Mac 신뢰**.
2. **Xcode → Window → Devices and Simulators:** If **Disconnected** + **Browsing on the local network…** → prefer **USB** and/or turn off **Connect via network** for that device until stable.
3. **Wait or quit Xcode** if yellow **Preparing …** is shown; then **only Delete Fix** 새로 고침.
4. **One 재설치 at a time**; 다른 Xcode 빌드·다른 설치 작업 종료.
5. **RAM:** 활동 모니터에서 여유 메모리 확보 (수십 MB대에서는 `devicectl` 타임아웃 빈번).
6. **Delete Fix:** USB 아이콘 → **Mac↔iPhone 연결 환경 진단** (전체 복사) → iPhone 탭 **새로 고침** 한 번.
7. **Last resort:** Mac **재시작** (stuck `devicectl` 정리) — 정상 복구 수단으로 안내.

## When to change this blueprint

- Apple changes `devicectl` CLI or Xcode Devices strings.
- New Delete Fix features add **parallel** CoreDevice calls (must update contention section).
- New crash signatures in `errors.log` that contradict USB-first (e.g. pure software bug).

## Revert

Remove or trim this file and revert edits to `failure_playbook.dart` / `diagnostic_classifier.dart` that reference it; behavior falls back to older copy only.
