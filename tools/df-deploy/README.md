# df-deploy

A tiny shell CLI that does what Delete Fix's in-process build pipeline does
— **without** running a Flutter app while Xcode is also running. Made for
16 GB Macs where Delete Fix kept getting jetsam-killed during builds.

Delete Fix's GUI stays as-is for project scanning, diagnostic, and recipe
copying. `df-deploy` takes over the heavy work: building, signing, and
installing.

## Install

```sh
bash tools/df-deploy/install.sh
```

This symlinks `df-deploy` into `~/.local/bin/` (no sudo) and creates
`~/.deletefix/{projects.json,scripts/,logs/}`.

Verify:

```sh
df-deploy doctor
```

## Daily use

```sh
# Add a project once. Auto-detects platform, bundle id, paired iPhone.
df-deploy add /path/to/flutter/project

# List what's registered.
df-deploy ls

# Build + install. Run from anywhere — Delete Fix GUI doesn't need to be open.
df-deploy isle

# Install an already-built app only when it is a strict same-bundle update.
df-deploy install-app --app /path/to/App.app --bundle com.example.app --device DEVICE_UDID
```

The first deploy logs to `~/.deletefix/logs/isle-<utc>.log`. Tail:

```sh
df-deploy logs isle
```

## What lives where

| Path | Purpose |
|---|---|
| `~/.deletefix/projects.json` | Manifest of registered projects (rootPath, platform, bundleId, deviceId) |
| `~/.deletefix/scripts/<name>.sh` | Per-project deploy script (regenerated on `df-deploy add`) |
| `~/.deletefix/logs/<name>-*.log` | Per-run logs (tee'd from script stdout) |

## Each project's `deploy.sh` bakes in every Delete Fix lesson

For Flutter iOS:
- **Path mirroring** when source path has commas/spaces (the `Library,content,sns` case) — rsync to `~/Library/Caches/DeleteFix/flutter_space_safe_paths/<hash>/mirror` and build there.
- Dependency restore is lockfile-only (`flutter pub get --enforce-lockfile`, `pod install --deployment`); deployment fails instead of silently changing dependency versions.
- **RAM diagnostic** — reports `vm_stat` immediately free pages; below 500 MB the generated script warns and waits 30 seconds, then continues. It does not refuse the build, and this value is not macOS's overall memory-pressure state.
- Build the Release app, verify its exact registered bundle ID and signature, then use the same guarded `install-app` path as every other iOS project. The app is never launched by an install script.

For Flutter macOS:
- **Two-step build**: `flutter build macos --release --config-only` then `xcodebuild` so we can pass `-allowProvisioningUpdates` + `-allowProvisioningDeviceRegistration` (the flags Flutter doesn't forward).

For native iOS (raw Xcode projects):
- xcodebuild with the same provisioning flags and an auto-detected scheme; exact bundle, signature, installed-version floor, and device readback use the shared guarded installer.

Use `install-app` when an app artifact is already built and GUI control is unavailable. It refuses unknown device state, a mismatched bundle, an invalid signature, a downgrade, or an equal-version candidate that is not an update. It records install attempts in `~/Library/Logs/Delete Fix/iphone_install_attempts.jsonl`. It does not launch the app; launch and visible UI checks remain separate.

## Update-candidate rules

- A project is eligible only when it is explicitly registered with its source path and exact bundle ID. This manifest is a local build catalog; it is not an App Store inventory and cannot discover updates for arbitrary installed apps.
- Every generated iOS script builds Release from that registered source, checks the produced bundle ID and signature, and delegates installation to `install-app`.
- The installed version must be read from the target iPhone immediately before install. The candidate must compare strictly greater for the same bundle ID; equal, lower, malformed, or unreadable versions stop without installing.
- Re-running `df-deploy add` preserves the original registration timestamp. It regenerates the deploy script, so review local edits before using it on a customized script.

## Why this matters on 16 GB

Delete Fix the Flutter app eats ~300-500 MB. `flutter build ios` + Xcode +
Pods can hit 10 GB. Together with Chrome/Cursor/Claude, jetsam targets the
GUI app (Delete Fix) first. `df-deploy` is a bash script — when it's done
it exits. Nothing to kill mid-build. Cleanest possible RAM footprint.

## Commands

| Command | What it does |
|---|---|
| `df-deploy doctor` | Probe RAM, disk, iPhone (USB + CoreDevice layers), tooling, manifest |
| `df-deploy install-app --app PATH --bundle ID --device UDID` | Guarded install of an existing `.app`, followed by installed-version readback |
| `df-deploy add <path>` | Register a project; generates `~/.deletefix/scripts/<name>.sh` |
| `df-deploy ls` | List registered projects |
| `df-deploy <name>` | Run that project's deploy script |
| `df-deploy edit <name>` | `$EDITOR` opens the generated script (edit freely) |
| `df-deploy logs <name>` | Tail the most recent run log |
| `df-deploy rm <name>` | Remove from manifest |

## Customising a project's script

After `df-deploy add`, the generated script is yours. Edit it:

```sh
df-deploy edit isle
```

Common edits:
- Skip `pod install` on incremental builds (comment that block)
- Add post-install hooks (notifications, devicectl process launch)
- Tweak `xcodebuild` destinations

Running `df-deploy add` for the same name **regenerates** the script and
overwrites your edits. To preserve edits, copy the script aside before
re-adding.

## macOS Shortcuts integration (next step)

You can drive `df-deploy` from macOS Shortcuts:

1. Open **Shortcuts.app** → new shortcut
2. Add **Run Shell Script** action
3. Shell: `/bin/zsh`, Pass input: as arguments
4. Script: `df-deploy "$1"`
5. Name: "Deploy app"
6. Pin to menu bar / assign keyboard shortcut

Now ⌘-deploy from anywhere.

## Falling back to Delete Fix UI

If a project fails to deploy via `df-deploy`, the Delete Fix GUI is still
useful:

- **Mac↔iPhone 연결·보안 진단** menu for low-level connectivity
- **연결 진단 (라이브)** for ioreg + devicectl side-by-side
- **전체 진단 복사** to paste into AI for help

But the actual build path is now `df-deploy`. The two coexist.
