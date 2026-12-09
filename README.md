# Delete Fix

A Mac app for the indie iOS developer's reinstall loop.
**Drop a folder. Click reinstall. Get a fresh build on your phone.**

Built with Flutter, talks to the iPhone through Apple's `xcrun devicectl`.

Open-source software by GeunHu Kim (김근후), licensed under GPL-3.0-only.
Download the [macOS source installer](https://github.com/delight0517-art/delete-fix/releases/latest)
and run `bash install.command` from the extracted folder. Run
`bash uninstall.command` from the same folder to move the app to Trash and keep
your settings. See the [installation requirements](DISTRIBUTION.md).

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

## Feature modules

Automatic iPhone builds that cannot fit the 15 GiB estimate plus the 20 GiB reserve
are saved in StorageGuard's durable capacity queue. The existing Space Steward hourly
check or a completed cleanup/reservation publishes readiness. Delete Fix receives a
filesystem event, refreshes source and device inventory, and retries the selected update.
The existing background install worker can reopen the verified Mac app for this event.
Builds already attempted are not repeated just because free space increases; only an
explicit capacity refusal becomes a waiting task. Newer installed versions remain protected.

New feature logic can live in an independent Flutter package under `packages/`.
That lets you test or analyze one feature without running the full app checks:

```bash
./scripts/feature_check.sh deletefix_ai_feature verify
```

See [`packages/README.md`](packages/README.md) for the module boundary and
onboarding steps. Feature packages are compiled into Delete Fix; the final Mac
or iPhone install still uses the integrated app build.

### Fast local iteration

For a short edit-and-check session, close Delete Fix, then run
`./scripts/run_hot_reload.sh` from the repo and use `r` in that terminal for Dart
hot reload. It launches an isolated safe Debug app and refuses to run alongside
Release. Run a single feature's tests with
`./scripts/feature_check.sh <feature> verify`. Stop the debug session with `q`
before returning to the installed release app. This is a local development loop;
it does not replace the release build needed to update `/Applications` or an
iPhone.

---

## Build and run

```bash
flutter pub get
flutter run -d macos
```

Create a release build with `flutter build macos --release`. To distribute that
build outside your Mac, sign and notarize it with your own Apple Developer
credentials. See [`DISTRIBUTION.md`](DISTRIBUTION.md). Never commit signing
credentials, provisioning profiles, or private user configuration.

For the project build helper, use `./scripts/build_release.sh --no-install`.
Omit `--no-install` when you intend to replace the installed app. The command
line helper stops if Delete Fix is open; the in-app self-build uses its explicit
restart flow. The helper preserves the previous app bundle as one rollback
copy under `~/Applications`, replacing an older rollback only after the new
bundle passes signature and version readback.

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

Most device operations run locally on your Mac and communicate with your iPhone through Apple's `xcrun devicectl`. AI chat sends the messages and context you submit to the AI provider selected in the app. Google Drive features contact Google only when you connect Drive and choose a file operation. Review the provider's privacy terms before sending sensitive content.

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

Delete Fix is free software under the **GNU General Public License v3.0 only**.
You may use, study, modify, and redistribute it under those terms. When you
distribute modified versions, GPL-3.0 requires you to provide the corresponding
source under the same license. See [`LICENSE`](LICENSE) for the full text.
