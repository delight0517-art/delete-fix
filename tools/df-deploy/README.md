# df-deploy

A tiny shell CLI that does what Delete Fix's in-process build pipeline does
— **without** running a Flutter app while Xcode is also running. Made for
16 GB Macs where Delete Fix kept getting jetsam-killed during builds.

Delete Fix's GUI stays as-is for project scanning, diagnostic, and recipe
copying. `df-deploy` takes over the heavy work: building, signing, and
installing.

## Install

```sh
bash /Users/rogan/Desktop/appDev/devtool/17AppDelete/tools/df-deploy/install.sh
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
df-deploy add /Users/rogan/Desktop/appDev/.../isle

# List what's registered.
df-deploy ls

# Build + install. Run from anywhere — Delete Fix GUI doesn't need to be open.
df-deploy isle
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
- **`pod install`** before `flutter build ios`.
- **RAM gate** — refuses to start if `vm_stat` reports < 500 MB free.
- **devicectl install with 120s timeout**, then **`ios-deploy` fallback** when CoreDevice is broken but Finder works.

For Flutter macOS:
- **Two-step build**: `flutter build macos --release --config-only` then `xcodebuild` so we can pass `-allowProvisioningUpdates` + `-allowProvisioningDeviceRegistration` (the flags Flutter doesn't forward).

For native iOS (raw Xcode projects):
- xcodebuild with the same provisioning flags, scheme auto-detected from `xcodebuild -list`, install + ios-deploy fallback.

## Why this matters on 16 GB

Delete Fix the Flutter app eats ~300-500 MB. `flutter build ios` + Xcode +
Pods can hit 10 GB. Together with Chrome/Cursor/Claude, jetsam targets the
GUI app (Delete Fix) first. `df-deploy` is a bash script — when it's done
it exits. Nothing to kill mid-build. Cleanest possible RAM footprint.

## Commands

| Command | What it does |
|---|---|
| `df-deploy doctor` | Probe RAM, disk, iPhone (USB + CoreDevice layers), tooling, manifest |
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
