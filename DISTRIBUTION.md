# Delete Fix — Distribution Guide

## Licensing status

Launching as a **3-month free trial** (from first public release). No
expiry is enforced in the app yet — this is a promotional framing while we
validate demand. Paid licensing (license-key gating, or a hard trial-expiry
lock) is planned as a follow-up, not part of this release.

## TL;DR

| Target | Verdict | Why |
| --- | --- | --- |
| **Mac App Store** | ❌ Not possible as-is | Requires sandbox ON. We need sandbox OFF to call `xcrun devicectl`. Apple also forbids invoking Xcode internals from a regular app. |
| **iOS App Store** | ❌ Not recommended | iOS sandbox blocks the only useful behavior (listing/deleting other apps). The iPhone app is intentionally just a personal checklist. |
| **Direct distribution (Developer ID)** | ✅ Recommended | Sign with a "Developer ID Application" cert, notarize, ship as `.zip` or `.dmg`. Other Macs run it without warnings. |
| **Personal use / unsigned** | ✅ Easiest | Run `./scripts/build_release.sh` and use it on this Mac only. |

---

## Personal install (this Mac only)

```bash
./scripts/build_release.sh
```

Result:

- `/Applications/Delete Fix.app` — installed app with the proper icon and name.
- `~/Desktop/Delete Fix` — Finder alias for one-click access.

You can re-run this any time to ship a fresh build to yourself.

---

## Direct distribution to other Macs

You'll need a paid **Apple Developer Program** membership (USD 99/yr) and a
**Developer ID Application** certificate (Xcode → Settings → Accounts →
Manage Certificates → +).

```bash
# 1) Generate an app-specific password at https://account.apple.com (Sign-In and Security → App-Specific Passwords).
export APPLE_ID="you@example.com"
export APPLE_TEAM_ID="XXXXXXXXXX"        # 10-char Team ID from Apple Developer portal
export APPLE_[REDACTED]"

# 2) Build, sign, notarize, staple, and emit a distributable zip:
./scripts/build_release.sh \
  --sign "Developer ID Application: Your Name (XXXXXXXXXX)" \
  --notarize \
  --zip
```

The signed + notarized bundle lands at `build/Delete-Fix.zip`. Upload it to
GitHub Releases / your own site. Recipients can drag it into `/Applications`
without "unidentified developer" warnings.

### Verifying notarization

```bash
spctl -a -vv "/Applications/Delete Fix.app"
# expected: accepted, source=Notarized Developer ID
```

---

## Why not the App Store?

1. **`com.apple.security.app-sandbox` is `false`** in `macos/Runner/Release.entitlements`. The App Store hard-requires sandbox ON.
2. The app calls `xcrun devicectl` via `Process.run`. App Store Review Guidelines §2.4.5 forbids requiring Xcode/CLT and §2.5.2 forbids dynamic process launching outside the sandbox.
3. The iOS counterpart only fakes a checklist; real listing/deleting is blocked by iOS sandbox. App Review will reject for "feature does not match description."

If you ever wanted to ship a sanitized App Store version, you'd need to drop
the entire device-control feature and replace it with a guided checklist (the
existing iOS screen). At that point it's a different product.

---

## Bundle identity

| Key | Value |
| --- | --- |
| Display name | `Delete Fix` |
| macOS bundle ID | `dev.rogan.deletefix` |
| iOS bundle ID | `dev.rogan.deletefix` |
| Version | `1.0.0+1` (bump in `pubspec.yaml`) |

Change these centrally in:

- `pubspec.yaml` (version)
- `macos/Runner/Configs/AppInfo.xcconfig` (PRODUCT_NAME, PRODUCT_BUNDLE_IDENTIFIER, PRODUCT_COPYRIGHT)
- `ios/Runner.xcodeproj/project.pbxproj` (PRODUCT_BUNDLE_IDENTIFIER)
- `ios/Runner/Info.plist` (CFBundleDisplayName, CFBundleName)

---

## Regenerating the icon

```bash
python3 tools/make_icon.py tools/icon_master.png
# Then re-run all sips resizes (already wired into the project assets).
```

Edit `tools/make_icon.py` to tweak gradient colors or composition, then rerun
the asset population step from `scripts/build_release.sh` history (or rebuild
from scratch).
