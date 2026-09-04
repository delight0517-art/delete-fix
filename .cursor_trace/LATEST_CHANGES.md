# Latest changes (Android Isle self-heal + Terminal policy)

## Added
- `android_compile_sdk_align_patch.dart` — compileSdk 35 floor; repair broken KTS blocks
- `android_compile_sdk_bash_guard.dart` — inline bash patch + flavor APK false-negative recovery
- `deploy_tab_guard.dart`, `terminal_only_build_policy.dart`, `android_apk_path_gate.dart`
- Failure patterns/hints for AppCompat, compileSdk KTS errors, flavor APK

## Changed
- `android_manual_terminal_recipe.dart` — `--flavor full` (etc.) in job Terminal scripts
- `android_gradle_flavors.dart` — prefer `full` flavor
- `desktop_home.dart` — Terminal-only builds, tab guards, banners
- Isle `android/build.gradle.kts` — valid compileSdk floor block (user project)

## Revert
- Remove compileSdk floor blocks from a project: delete `// DeleteFix: compileSdk 35 floor` section in `android/build.gradle.kts`
