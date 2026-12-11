# Delete Fix distribution

Delete Fix is distributed under GNU GPL version 3.0 only. There is no trial
timer or paid license gate. See [`LICENSE`](LICENSE) for the complete license.

## Public Mac installer and uninstaller

Download and extract the macOS source ZIP from
[GitHub Releases](https://github.com/delight0517-art/delete-fix/releases/latest).
You can verify it with `shasum -a 256 -c SHA256SUMS.txt` in the download folder.
Install macOS 13+, Xcode, Flutter 3.44.8, and CocoaPods first. Then open
Terminal in the extracted folder and run:

```sh
bash install.command
```

The installer builds and verifies the app locally, then puts it in
`~/Applications/Delete Fix.app`. Updates move the prior app bundle to
Trash after placing the new app. Quit Delete Fix before installing an update.
Downloading, building, and installing the Mac app require no GitHub login,
personal access token, or Apple Developer credentials. The Xcode signing
requirements for a developer app you install on an iPhone still apply to that app.

To remove the public installation, quit it and run:

```sh
bash uninstall.command
```

It moves only the matching app bundle in `~/Applications` to Trash. It keeps
preferences, caches, development projects, and any installed iPhone apps. To
preview the path, pass `--dry-run`.

## Publish a source release

On the reviewed release commit, push a tag matching `pubspec.yaml`. For
example, version `1.2.0+19` uses tag `v1.2.0-build19`. The GitHub Actions
workflow checks the tag, performs a Mac build, then publishes the tagged source
ZIP and checksum. It uses GitHub's temporary workflow identity and requires no
personal access token or repository signing secret. Pushing the tag uses the
maintainer's existing GitHub access. If a tag event does not start a run, select
**Publish Delete Fix for macOS → Run workflow** in GitHub Actions and provide
the existing tag.

## Build locally

Requirements: macOS 13+, Xcode 15+, Flutter, and a trusted iPhone for device
installation features.

```sh
flutter pub get
flutter build macos --release
```

Or use the repository helper to build the release bundle without installing it:

```sh
./scripts/build_release.sh --no-install
```

The helper can install the build when run without `--no-install`. The command
line helper stops if Delete Fix is open; the in-app self-build uses its explicit
restart flow. It keeps one prior app bundle as a rollback under `~/Applications`
and retires an older rollback only after the candidate passes signature and
version readback.

The app bundle is written to `build/macos/Build/Products/Release/`. A local
build can be run on the Mac used to build it. For distribution to other Macs,
sign and notarize it with your own Apple Developer credentials. Keep credentials
and signing assets outside the public repository.

## iPhone features

Delete Fix is a macOS app. It uses Apple's `xcrun devicectl` to manage
developer-installed apps on a connected iPhone. iOS does not let third-party
apps enumerate or remove other apps, so App Store apps are outside its scope.

## Identity

The macOS bundle identifier is `dev.rogan.deletefix`. Version and build number
are set in `pubspec.yaml`.
