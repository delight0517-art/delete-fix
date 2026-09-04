# Delete Fix

A Mac app for the indie iOS developer's reinstall loop.
**Drop a folder. Click reinstall. Get a fresh build on your phone.**

Built with Flutter, talks to the iPhone through Apple's `xcrun devicectl`.

> Inspired by a daily problem: stuck Flutter test apps that won't uninstall from the home screen, and the painful round-trip between editor → terminal → phone whenever you want to retry a build.

---

## What it actually does

It exposes only **3 visible actions** per app on your phone:

| Action | What it does |
| --- | --- |
| 📥 **Drop** anything onto the window | `.app` → install on phone. `.ipa` → unzip + install. Flutter project folder → `flutter build ios --release` → install → launch. **`.command` / `.sh`** → runs inside Delete Fix (log in drawer; no Terminal spam). |
| 🔄 **Reinstall** (big blue button) | Rebuilds the matched source folder, installs over the existing app, and launches it. The exact source folder is shown right under the button so you always know what's being built. |
| 🗑️ **Delete** (big red button) | Removes the app from your phone, including the kind that gets stuck on the home screen. |

Everything else (crash logs, browsing the app's container files, manual source mapping, pinning) is one tap away inside the row's `⋯` menu.

---

## Requirements

- **macOS** 13 or later
- **Xcode** 15 or later (we shell out to `xcrun devicectl`)
- **Flutter** in your `PATH` (Homebrew at `/opt/homebrew/bin/flutter` or `/usr/local/bin/flutter` is auto-detected)
- An **iPhone** connected by cable + "Trust this computer" tapped on the device
- For *Reinstall* to work, your Flutter project's iOS target must be set up with **automatic code signing** (Xcode → Runner → Signing & Capabilities → "Automatically manage signing"). Otherwise build will succeed but install will fail.

---

## Install

### Option A — personal use (one command)

```bash
./scripts/build_release.sh
```

Result:
- **`/Applications/Delete Fix.app`** is installed (this path is the single “latest build”; every rebuild replaces it, so you never open an old copy by mistake).
- A **Desktop shortcut** is created with a timestamped name: **`v1.DeleteFix.YY.MM.DD.HH.MM`** (example: `v1.DeleteFix.26.05.07.22.30`). It is just an alias to the same app in Applications — always the newest build.
- The Dock / Launchpad name stays short: **Delete Fix** (so nothing gets truncated).

### Daily launch (avoid Terminal)

Do **not** use `flutter run -d macos` for everyday use: that debug session is tied to Terminal, and closing Terminal can quit the app. Instead:

- Double-click **Delete Fix** in `/Applications`, or  
- Double-click the Desktop **`v1.DeleteFix.…`** shortcut, or  
- Run once from Terminal without attaching a session:  
  `open -a "/Applications/Delete Fix.app"`

### Option B — share with other Macs (signed + notarized)

You need an Apple Developer Program membership and a "Developer ID Application" certificate.

```bash
export APPLE_ID="you@example.com"
export APPLE_TEAM_ID="XXXXXXXXXX"
export APPLE_[REDACTED]"   # app-specific [REDACTED] \
  --sign "Developer ID Application: Your Name (XXXXXXXXXX)" \
  --notarize --zip
```

Output: `build/Delete-Fix.zip` — drop into a GitHub Release and other Macs can run it without "unidentified developer" warnings.

See [`DISTRIBUTION.md`](./DISTRIBUTION.md) for the full distribution / signing / notarization guide and an honest explanation of why this app cannot be on the Mac App Store.

---

## How a typical session looks

1. Plug in iPhone, open **Delete Fix** from `/Applications`.
2. The app finds your phone and lists every developer-built (Flutter / Xcode) app on it.
3. The first time, an overlay walks you through the 3 actions. (Help icon in the toolbar reopens it.)
4. Behind the scenes, **Delete Fix** scans `~/Desktop`, `~/Documents`, `~/Projects`, `~/Developer`, `~/dev`, `~/workspace`, `~/Code`, `~/repos` for `pubspec.yaml` files and matches each on its iOS bundle ID.
5. Click 🔄 **재설치 / Reinstall** on any matched app — the bottom drawer pops open with live `flutter build ios --release` output and finishes by installing + launching on the phone.
6. To delete an app that won't uninstall on the phone, click 🗑️ **삭제 / Delete**. Done.
7. To inspect deeper (crash logs, app sandbox files), tap `⋯` on the row.

---

## Project layout

```
lib/
  main.dart                  – tiny app entry
  desktop_home.dart          – the 3-action home screen
  desktop/
    services.dart            – wrappers around `xcrun devicectl` + project scanner
    jobs.dart                – streaming Process.start jobs (build, install, launch)
    job_drawer.dart          – live log drawer at the bottom of the screen
    inspector_sheet.dart     – advanced views: crash logs, app container browser
    onboarding.dart          – first-run overlay
    pinned.dart              – pinned-apps persistence
    models.dart              – data classes shared across the desktop layer

macos/                       – Flutter macOS shell (sandbox disabled so we can shell out)
scripts/build_release.sh     – local build / install / sign / notarize
tools/make_icon.py              – master 1024×1024 artwork (Pillow)
tools/generate_macos_app_icons.sh – exports all sizes into AppIcon.appiconset
```

There is no longer an iOS Flutter target. The whole point of the app is to *operate on* iPhones from a Mac, not run on them.

---

## Privacy

Delete Fix runs entirely on your Mac. It only contacts your iPhone over the USB tunnel that `xcrun devicectl` opens. Nothing is uploaded anywhere.

Crash logs and app container files that you choose to download are cached at:

```
~/Library/Caches/dev.rogan.deletefix/
```

You can wipe this folder at any time.

---

## Honest limitations

- **iOS sandbox** prevents listing or deleting App Store apps from a third-party tool. Delete Fix only deletes apps installed via Xcode/Flutter (developer-signed). For App Store apps, just use the home screen.
- **iPhone source code is not on the iPhone.** It's on your Mac. Delete Fix matches each phone app to its source folder by bundle ID — if your project lives in an unusual place (outside `~/Desktop` etc.), it won't be auto-found. We'll add manual mapping in a future release.
- **First reinstall is slow** (60–90 s) because `flutter build ios --release` runs from scratch. The drawer streams the live log so you know it's not frozen.

---

## License

Free to use for 3 months from first launch. This is a launch trial period —
paid licensing after the trial is planned but not yet enforced in the app.
Use at your own risk; we're not liable if it nukes the wrong app.
