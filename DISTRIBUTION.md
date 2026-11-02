# Delete Fix distribution

Delete Fix is distributed under GNU GPL version 3.0 only. There is no trial
timer or paid license gate. See [`LICENSE`](LICENSE) for the complete license.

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
