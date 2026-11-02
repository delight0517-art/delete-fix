# Delete Fix feature packages

Features are split into compile-time Dart/Flutter packages under `packages/`.
The macOS app depends on them through its workspace, and `lib/` keeps small
facades where older imports need a stable path.

## Add a feature

1. Create `packages/<feature>/pubspec.yaml` with `resolution: workspace`.
2. Add the package path to the root `workspace` and its dependency to the app.
   Run `flutter pub get` once to resolve the updated workspace graph.
3. Keep that feature's implementation and tests inside the package. Depend on
   shared packages in one direction; feature packages must not import the app's
   `lib/desktop` layer.
4. Run only that package's checks through the Melos package filter:

   ```sh
   ./scripts/feature_check.sh <feature> test
   ./scripts/feature_check.sh <feature> analyze
   ```

5. Run the app's full release build only when verifying the integrated app or
   producing a deployable app.

`deletefix_ai_feature` is the first extracted module. The AI screens stay in the
host app; API, model, storage, and diagnostic logic live in that package.

`deletefix_ios_device_feature` owns CoreDevice list parsing, bounded
`devicectl` execution, and physical-device UUID selection. The existing
`lib/desktop/` import paths remain as compatibility facades for host callers.

These are compile-time feature modules, not dynamically loaded bundles. A
feature package can be tested independently, but installing a changed feature
on a Mac or iPhone still requires the normal integrated app build and install.
For faster iteration, close Delete Fix and run `scripts/run_hot_reload.sh`, then
press `r` in its terminal. The Debug app has a separate bundle ID and safe
session flag; the launcher refuses to start while Release is running. Dart
changes reload in process; native, plugin, entitlement, and signing changes
still need a restart or rebuild.

## Keeping live work coherent

- Keep one canonical checkout for integrated app work. Claim the exact shared
  source paths with `agent-coord` before editing; use a separate feature package
  only when the change already has a real boundary. Review and integrate each
  accepted slice against the current checkout before building.
- These leases coordinate cooperating Codex tasks; they cannot stop arbitrary
  Git clients from editing or creating branches. Check the live worktree and
  owner before merging. Never treat an uncommitted branch as an integrated app.
- Flutter hot reload updates Dart code in a running debug app when the change
  supports reload. Native/plugin/entitlement changes and some stateful changes
  need a restart. Release installs still need an integrated build.
- App-wide colors, typography sizes and the platform-default font are in
  `lib/desktop/delete_fix_design_tokens.dart`; `delete_fix_ui_theme.dart`
  applies them. Diagnostic/code text may keep its own monospaced font.
