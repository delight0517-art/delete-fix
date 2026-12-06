import 'ios_derived_data_corruption_autofix.dart';
import 'ios_install_route_memory.dart';
import 'ios_installed_build_probe.dart';
import 'ios_profile_dev_fast_path.dart';
import 'ios_pipeline_skip_optimizer.dart';
import 'native_ios_device_blueprint.dart';
import 'project_build_fast_path.dart';
import 'build_route_memory.dart';
import 'project_ios_install_script.dart';
import 'project_rebuild_script.dart';
import 'self_heal_remedy_ledger.dart';
import 'stale_mirror_dart_autofix.dart';
import 'terminal_phase_progress.dart';

/// Single source of truth for Delete Fix self-healing remedies.
///
/// Prevents overlapping fixes (e.g. bundle-id sweep + embed-prefix + cycle
/// patch on the same `project.pbxproj` in one pass) and records which fixes
/// are already baked into generated Terminal scripts by build number.
abstract final class SelfHealCatalog {
  SelfHealCatalog._();

  /// YYMMDDHHMM-style build numbers from `scripts/build_release.sh`.
  /// Bump only when the **generator** (Dart → `.sh`) gains the capability.
  static const int genBundleWidgetTargetFix = 2605291200;
  static const int genBundleExtensionPrefixFix = 2605291200;
  /// Light preflight replaced by Deep Clean (flutter clean + rm build/).
  static const int genNativeAssetsDeepClean = 2605291105;
  static const int genStaleProvisioningStrip = 2605281811;
  static const int genTerminalAutofixSingleWinner = 2605291200;
  static const int genTerminalBuildWatchdog = 2605291130;
  /// Watchdog used `/bin/wait` (not on macOS); fixed to shell builtin `wait`.
  static const int genTerminalWatchdogBinWaitFix = 2605301500;
  /// Native Terminal reuses `DeleteFixNativeDerivedData/active` (not per-run `run_*`).
  static const int genNativeDerivedDataIncremental = 2605291300;
  /// Per-project remedy ledger (skip repeat Deep Clean when postcondition OK).
  static const int genRemedyLedger = 2605291200;

  /// Native Terminal backs up the app data container before install and
  /// restores Documents / UserDefaults / Application Support after, so a
  /// fresh install (deleted app, bumped bundle id, conflict-uninstall) no
  /// longer wipes schedules/settings. See `IosPreserveAppData`.
  static const int genPreserveAppDataAcrossReinstall = 2606011200;

  /// Root `android/build.gradle(.kts)` compileSdk floor for plugin AppCompat linking.
  static const int genAndroidCompileSdkFloor = 2606032320;

  /// KTS repair: LibraryExtension.compileSdk + plugins.withId (no afterEvaluate).
  static const int genAndroidCompileSdkKtsRepair = 2606040100;
  /// compileSdk floor uses plugins.withId when evaluationDependsOn(:app) is set.
  static const int genAndroidCompileSdkAfterEvaluateRepair = 2606272100;
  /// Android USB install SOP in Terminal (devices → busy wait → sync-version → flutter install).
  static const int genAndroidDeviceInstallSop = 2606272130;
  /// Post-install adb alarm permission audit (POST_NOTIFICATIONS / exact alarm / FSI).
  static const int genAndroidAlarmReliabilityProbe = 2606272145;
  static const int genAndroidBuildBusySelfExclude = 2606281225;
  static const int genAndroidAdbForceInstall = 2606272135;
  /// Resign embedded Frameworks + rebuild iphoneos on 0xe8008014 install failure.
  static const int genInstallFrameworkCodesignResign = 2606041200;
  /// External Terminal orchestrator uses the same install self-heal as in-app recipe.
  static const int genExternalTerminalInstallCodesignParity = 2606061400;
  /// External Terminal: mirror + path guard when path has comma/space (RAM mode included).
  static const int genTerminalCommaPathMirror = 2606261315;
  /// Mirror freshness stamp includes `lib/` max mtime; Terminal rsyncs lib on Dart fail.
  static const int genStaleMirrorDartLibSync = 2606271700;
  /// Post-build verify: unquoted DF_TARGET_BUNDLE default + quote-strip self-heal.
  static const int genPostBuildVerifyQuoteStrip = 2606081500;
  /// Entitlement vs provisioning (web-browser strip, extension Team sweep).
  static const int genIosEntitlementProvisioningPreflight = 2606161025;
  /// receive_sharing_intent addApplicationDelegate vs Share Extension guard.
  static const int genReceiveSharingIntentExtensionGuard = 2606161110;
  /// CoreDevice tunnel warmup before devicectl install (1011 self-heal).
  static const int genCoredeviceTunnelWarmupInstall = 2606161135;
  /// Bounded DDI sync + skip warmup when tunnel already connected.
  static const int genCoredeviceWarmupBoundedSkip = 2606242300;
  /// `[HH:MM:SS +NmSSs]` on every Terminal tee line (wall clock + elapsed).
  static const int genTerminalLogTimestamps = 2606242315;
  /// Per-project install route memory (ios-deploy first + stall switch).
  static const int genIosInstallRouteMemory = 2606242345;
  /// Install-route bash always embeds TerminalPhaseProgress (native preserve-off).
  static const int genInstallRouteProgressEmbed = 2606250000;
  /// Preamble runtime ensure + write-time integrity for `_df_progress_emit`.
  static const int genTerminalPhaseProgressRuntimeEnsure = 2606250000;
  /// devicectl 1011 → ios-deploy(lockdownd) install fallback in Terminal.
  static const int genIosDeployTerminalFallback = 2606161135;
  /// Native Xcode Terminal path: tunnel warmup + ios-deploy on devicectl DDI stall.
  static const int genNativeIosDeployInstallFallback = 2606241800;
  /// Pre-build + install-retry: appex targets must not share main bundle id.
  static const int genAppexDuplicateBundleIdFix = 2606161200;
  /// Install succeeded but pipefail/SIGPIPE(141) falsely failed the script.
  static const int genInstallSigpipeRecovery = 2606161205;
  /// Backup container before conflict-uninstall / version-mismatch reinstall.
  static const int genPreserveBeforeForcedUninstall = 2606161250;
  /// Bounded `devicectl device copy` during preserve backup (no infinite hang).
  static const int genPreserveCopyBoundedTimeout = 2606172310;
  /// Terminal `진행 NN% · 약 MM% 남음` + in-app log mirror + upgrade backup skip.
  static const int genTerminalPhaseProgressMirror = 2606172321;
  /// Per-project duration budgets (tier·appex·history) for app watch + watchdog.
  static const int genIosBuildDurationBudget = 2606221200;
  /// `device info apps` human table polluted build probe → false uninstall wipe.
  static const int genInstalledBuildProbeStdoutFix = 2606161527;
  /// Per-project fingerprints — skip pub get / pod / tunnel on retry.
  static const int genProjectBuildFastPath = 2606172146;
  /// Unified pipeline skip planner (embed + Terminal startup report).
  static const int genIosPipelineSkipOptimizer = 2606250000;
  /// Ten-pack build/install speed skips (flutter install-only, profile, …).
  static const int genIosBuildSpeedPack10 = 2606250020;
  /// Verify the cached app bundle ID before install-only; mismatch falls back to Xcode.
  static const int genIosInstallOnlyBundleIdGuard = 2611050000;
  /// Install timeout floor — ignore sub-60s upgrade installs; native build.db retry.
  static const int genIosInstallTimeoutFloorNativeDbRetry = 2606250110;
  /// Native XcodeGen blueprint: xcodegen + generic/platform=iOS + devicectl split.
  static const int genNativeIosDeviceBlueprint = 2606242400;
  /// AlarmKit proactive strip + Developer Problem Guide UI.
  static const int genAlarmKitDevStripAndProblemGuide = 2606221630;
  /// PLA-blocked entitlements (HomeKit · Time Sensitive) auto-stripped from
  /// .entitlements + step-by-step guide card in failure panel.
  static const int genPlaBlockedEntitlementsSelfHeal = 2606250200;
  /// Unified Terminal preamble self-heal hub (single exec, no duplicate patches).
  static const int genTerminalPreambleSelfHeal = 2606172220;
  /// Terminal + in-app: DerivedData `build.db` disk I/O / Mkdtemp corruption autofix.
  static const int genIosDerivedDataCorruptionAutofix = 2606172228;
  /// Prefer project `tool/install_iphone.sh` when present (solution layer).
  static const int genProjectInstallScript = 2606261306;
  /// Native Terminal delegates to `version.json` / self-heal-install.sh.
  static const int genProjectRebuildScriptRoute = 2606252035;
  /// Per-project route learning: verified path first, collect timing, auto-fallback.
  static const int genBuildRouteMemory = 2606252100;
  /// Fix `-parallelizeTargets YES` → Unknown build action YES (exit 65).
  static const int genNativeParallelizeTargetsFix = 2606252035;
  /// Profile + devicectl fast path after release Terminal failure.
  static const int genIosProfileDevFastPath = 2606172254;
  /// PLA update required + HomeKit / Time Sensitive Notifications provisioning
  /// mismatch: strip PLA-blocked entitlements & strip stale prov; includes
  /// native Xcode project entitlements search (non-Flutter project roots).
  static const int genPlaBlockedEntitlementStrip = 2606221200;

  static const List<SelfHealRemedySpec> remedies = <SelfHealRemedySpec>[
    // ── iOS bundle ID (generator-first; job/terminal must not double-patch) ──
    SelfHealRemedySpec(
      id: 'ios_bundle_widget_target',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosBundleId,
      priority: 100,
      generatorCapability: 'bundle_widget_target',
      fixedSinceBuild: genBundleWidgetTargetFix,
      mutatesPbxproj: true,
      registryPatternId: null,
      terminalAutofixId: null,
    ),
    SelfHealRemedySpec(
      id: 'ios_bundle_extension_misalign',
      layer: SelfHealLayer.inAppHints,
      exclusionGroup: SelfHealExclusionGroup.iosBundleId,
      priority: 90,
      registryPatternId: null,
      terminalAutofixId: null,
    ),
    SelfHealRemedySpec(
      id: 'ios_embed_bundle_prefix',
      layer: SelfHealLayer.terminalPython,
      exclusionGroup: SelfHealExclusionGroup.iosBundleId,
      priority: 40,
      terminalAutofixId: 'embedprefix',
      mutatesPbxproj: true,
      supersedesWhenGeneratorAtLeast: genBundleWidgetTargetFix,
    ),
    SelfHealRemedySpec(
      id: 'ios_post_build_verify_quotes',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosBundleId,
      priority: 85,
      generatorCapability: 'post_build_verify_quote_strip',
      fixedSinceBuild: genPostBuildVerifyQuoteStrip,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_appex_duplicate_bundle_id',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosBundleId,
      priority: 95,
      generatorCapability: 'appex_duplicate_bundle_id',
      fixedSinceBuild: genAppexDuplicateBundleIdFix,
      mutatesPbxproj: true,
      terminalAutofixId: 'appexdup',
      registryPatternId: 'ios_appex_duplicate_bundle_id',
      ledgerRemedyId: 'appex_duplicate_bundle_id',
    ),

    // ── iOS signing ──
    SelfHealRemedySpec(
      id: 'ios_stale_provisioning',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosSigning,
      priority: 100,
      generatorCapability: 'stale_provisioning_strip',
      fixedSinceBuild: genStaleProvisioningStrip,
      mutatesPbxproj: true,
    ),
    SelfHealRemedySpec(
      id: 'ios_stale_provisioning_job',
      layer: SelfHealLayer.inAppJob,
      exclusionGroup: SelfHealExclusionGroup.iosSigning,
      priority: 80,
      registryPatternId: 'stale_provisioning_profile_file',
      mutatesPbxproj: true,
      supersedesWhenGeneratorAtLeast: genStaleProvisioningStrip,
    ),
    SelfHealRemedySpec(
      id: 'ios_stale_provisioning_terminal',
      layer: SelfHealLayer.terminalPython,
      exclusionGroup: SelfHealExclusionGroup.iosSigning,
      priority: 70,
      terminalAutofixId: 'prov',
      mutatesPbxproj: true,
      supersedesWhenGeneratorAtLeast: genStaleProvisioningStrip,
    ),
    SelfHealRemedySpec(
      id: 'ios_provisioning_allow_updates',
      layer: SelfHealLayer.inAppHints,
      exclusionGroup: SelfHealExclusionGroup.iosSigning,
      priority: 30,
      registryPatternId: 'provisioning_profile_missing',
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_entitlement_provisioning',
      layer: SelfHealLayer.inAppJob,
      exclusionGroup: SelfHealExclusionGroup.iosSigning,
      priority: 65,
      registryPatternId: 'ios_entitlement_provisioning_mismatch',
      terminalAutofixId: 'entitlementprov',
      mutatesPbxproj: true,
      fixedSinceBuild: genPlaBlockedEntitlementStrip,
      generatorCapability:
          'ios_entitlement_provisioning_preflight+external_terminal_autofix_wrapper',
    ),
    SelfHealRemedySpec(
      id: 'ios_receive_sharing_intent_extension',
      layer: SelfHealLayer.terminalPython,
      exclusionGroup: SelfHealExclusionGroup.iosSwiftCompile,
      priority: 88,
      terminalAutofixId: 'rsishareext',
      registryPatternId: 'receive_sharing_intent_extension_plugin',
      mutatesPbxproj: false,
      fixedSinceBuild: genReceiveSharingIntentExtensionGuard,
      ledgerRemedyId: 'receive_sharing_intent_extension_guard',
    ),

    // ── Native Xcode Terminal (DerivedData / path) ──
    SelfHealRemedySpec(
      id: 'ios_native_derived_data_incremental',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosNativeAssets,
      priority: 95,
      generatorCapability: 'native_derived_data_incremental',
      fixedSinceBuild: genNativeDerivedDataIncremental,
      mutatesPbxproj: false,
    ),

    // ── iOS native assets (cache only) ──
    SelfHealRemedySpec(
      id: 'ios_native_assets_deep_clean',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosNativeAssets,
      priority: 100,
      generatorCapability: 'native_assets_deep_clean',
      fixedSinceBuild: genNativeAssetsDeepClean,
      ledgerRemedyId: SelfHealRemedyLedger.remedyNativeAssetsDeepClean,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_native_assets_job',
      layer: SelfHealLayer.inAppJob,
      exclusionGroup: SelfHealExclusionGroup.iosNativeAssets,
      priority: 80,
      registryPatternId: 'ios_native_assets_objective_c',
      ledgerRemedyId: SelfHealRemedyLedger.remedyNativeAssetsDeepClean,
      mutatesPbxproj: false,
      supersedesWhenGeneratorAtLeast: genNativeAssetsDeepClean,
    ),
    SelfHealRemedySpec(
      id: 'ios_native_assets_terminal',
      layer: SelfHealLayer.terminalPython,
      exclusionGroup: SelfHealExclusionGroup.iosNativeAssets,
      priority: 70,
      terminalAutofixId: 'nativeassets',
      mutatesPbxproj: false,
      supersedesWhenGeneratorAtLeast: genNativeAssetsDeepClean,
    ),

    // ── Xcode project structure (one pbxproj mutator per failure) ──
    SelfHealRemedySpec(
      id: 'ios_runner_cycle',
      layer: SelfHealLayer.terminalPython,
      exclusionGroup: SelfHealExclusionGroup.iosXcodeStructure,
      priority: 90,
      terminalAutofixId: 'cycle',
      registryPatternId: 'xcode_runner_dependency_cycle',
      mutatesPbxproj: true,
    ),
    SelfHealRemedySpec(
      id: 'ios_infoplist_collision',
      layer: SelfHealLayer.terminalPython,
      exclusionGroup: SelfHealExclusionGroup.iosXcodeStructure,
      priority: 80,
      terminalAutofixId: 'infoplist',
      mutatesPbxproj: true,
    ),
    SelfHealRemedySpec(
      id: 'ios_swift_sdk_drift',
      layer: SelfHealLayer.terminalPython,
      exclusionGroup: SelfHealExclusionGroup.iosSwiftCompile,
      priority: 85,
      terminalAutofixId: 'swiftapi',
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_swift_missing_apple_import',
      layer: SelfHealLayer.inAppJob,
      exclusionGroup: SelfHealExclusionGroup.iosSwiftCompile,
      priority: 88,
      registryPatternId: 'swift_missing_apple_framework_import',
      mutatesPbxproj: false,
    ),
    // Source file exists on disk but was never added to the Runner target
    // (`Cannot find 'X' in scope`). Adds the missing PBXFileReference /
    // PBXBuildFile / group / Sources entries, anchored on the referencing file.
    SelfHealRemedySpec(
      id: 'ios_swift_target_membership',
      layer: SelfHealLayer.terminalPython,
      exclusionGroup: SelfHealExclusionGroup.iosSwiftCompile,
      priority: 80,
      terminalAutofixId: 'swifttarget',
      registryPatternId: 'swift_target_membership_missing',
      mutatesPbxproj: true,
    ),

    // ── Install (device / bundle conflict) ──
    SelfHealRemedySpec(
      id: 'ios_install_bundle_conflict',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 90,
      generatorCapability: 'install_bundle_conflict_uninstall',
      fixedSinceBuild: genBundleExtensionPrefixFix,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_coredevice_stale_id',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 80,
      generatorCapability: 'coredevice_install_rescan',
      fixedSinceBuild: 2605281811,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_coredevice_tunnel_warmup_install',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 82,
      generatorCapability: 'coredevice_tunnel_warmup_install',
      fixedSinceBuild: genCoredeviceWarmupBoundedSkip,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_install_sigpipe_recovery',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 83,
      generatorCapability: 'install_sigpipe_recovery',
      fixedSinceBuild: genInstallSigpipeRecovery,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_deploy_terminal_fallback',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 81,
      generatorCapability: 'ios_deploy_terminal_fallback',
      fixedSinceBuild: genIosDeployTerminalFallback,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'native_ios_deploy_install_fallback',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 80,
      generatorCapability: 'native_ios_deploy_install_fallback',
      fixedSinceBuild: genNativeIosDeployInstallFallback,
      mutatesPbxproj: false,
    ),
    // Back up the app data container before install, restore the persistent
    // dirs after — keeps schedules/settings across a fresh reinstall.
    SelfHealRemedySpec(
      id: 'ios_preserve_app_data_across_reinstall',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 70,
      generatorCapability: 'preserve_app_data_across_reinstall',
      fixedSinceBuild: genTerminalPhaseProgressMirror,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_installed_build_probe_stdout',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 72,
      generatorCapability: IosInstalledBuildProbe.capability,
      fixedSinceBuild: genInstalledBuildProbeStdoutFix,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_pipeline_skip_optimizer',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 67,
      generatorCapability: IosPipelineSkipOptimizer.capability,
      fixedSinceBuild: genIosInstallOnlyBundleIdGuard,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'native_ios_device_blueprint',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 69,
      generatorCapability: NativeIosDeviceBlueprint.capability,
      fixedSinceBuild: genNativeIosDeviceBlueprint,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_project_build_fast_path',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 68,
      generatorCapability: ProjectBuildFastPath.capability,
      fixedSinceBuild: genProjectBuildFastPath,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_install_timeout_floor_native_db_retry',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 85,
      generatorCapability: 'ios_install_timeout_floor',
      fixedSinceBuild: genIosInstallTimeoutFloorNativeDbRetry,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_install_route_memory',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 84,
      generatorCapability: IosInstallRouteMemory.capability,
      fixedSinceBuild: genInstallRouteProgressEmbed,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'terminal_phase_progress_runtime_ensure',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 83,
      generatorCapability: TerminalPhaseProgress.capability,
      fixedSinceBuild: genTerminalPhaseProgressRuntimeEnsure,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'terminal_log_timestamps',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 66,
      generatorCapability: 'terminal_log_timestamps',
      fixedSinceBuild: genTerminalLogTimestamps,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'terminal_preamble_self_heal',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 72,
      generatorCapability: 'terminal_preamble_self_heal',
      fixedSinceBuild: genTerminalPreambleSelfHeal,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_derived_data_corruption_autofix',
      layer: SelfHealLayer.terminalPython,
      exclusionGroup: SelfHealExclusionGroup.iosXcodeStructure,
      priority: 96,
      generatorCapability: IosDerivedDataCorruptionAutofix.capability,
      terminalAutofixId: 'deriveddata',
      fixedSinceBuild: genIosDerivedDataCorruptionAutofix,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'build_route_memory',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 100,
      generatorCapability: BuildRouteMemory.capability,
      fixedSinceBuild: genBuildRouteMemory,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_project_rebuild_script_route',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 99,
      generatorCapability: ProjectRebuildScript.capability,
      fixedSinceBuild: genProjectRebuildScriptRoute,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_project_install_script',
      layer: SelfHealLayer.inAppHints,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 98,
      generatorCapability: ProjectIosInstallScript.capability,
      fixedSinceBuild: genProjectInstallScript,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_profile_dev_fast_path',
      layer: SelfHealLayer.inAppHints,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 94,
      generatorCapability: IosProfileDevFastPath.capability,
      fixedSinceBuild: genIosProfileDevFastPath,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_install_framework_codesign_resign',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 85,
      generatorCapability: 'install_framework_codesign_resign',
      fixedSinceBuild: genExternalTerminalInstallCodesignParity,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_comma_path_terminal_mirror',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 95,
      generatorCapability: 'terminal_comma_path_mirror',
      fixedSinceBuild: genTerminalCommaPathMirror,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_stale_mirror_dart_lib_sync',
      layer: SelfHealLayer.terminalPython,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 97,
      terminalAutofixId: 'stalemirror',
      generatorCapability: StaleMirrorDartAutofix.capability,
      fixedSinceBuild: genStaleMirrorDartLibSync,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'ios_install_framework_codesign_terminal',
      layer: SelfHealLayer.terminalPython,
      exclusionGroup: SelfHealExclusionGroup.iosInstall,
      priority: 75,
      terminalAutofixId: 'frameworksign',
      registryPatternId: 'ios_install_framework_signature_invalid',
      mutatesPbxproj: false,
      supersedesWhenGeneratorAtLeast: genInstallFrameworkCodesignResign,
    ),

    // ── Android Gradle / AppCompat resource linking ──
    SelfHealRemedySpec(
      id: 'android_compile_sdk_floor',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.androidGradle,
      priority: 85,
      generatorCapability: 'android_compile_sdk_floor',
      fixedSinceBuild: genAndroidCompileSdkAfterEvaluateRepair,
      mutatesPbxproj: false,
      ledgerRemedyId: 'android_compile_sdk_floor',
    ),
    SelfHealRemedySpec(
      id: 'android_device_install_sop',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.androidGradle,
      priority: 80,
      generatorCapability: 'android_device_install_sop',
      fixedSinceBuild: genAndroidDeviceInstallSop,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'android_alarm_reliability_probe',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.androidGradle,
      priority: 75,
      generatorCapability: 'android_alarm_reliability_probe',
      fixedSinceBuild: genAndroidAlarmReliabilityProbe,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'android_build_busy_self_exclude',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.androidGradle,
      priority: 88,
      generatorCapability: 'android_build_busy_self_exclude',
      fixedSinceBuild: genAndroidBuildBusySelfExclude,
      mutatesPbxproj: false,
    ),
    SelfHealRemedySpec(
      id: 'android_adb_force_install',
      layer: SelfHealLayer.generatorBash,
      exclusionGroup: SelfHealExclusionGroup.androidGradle,
      priority: 78,
      generatorCapability: 'android_adb_force_install',
      fixedSinceBuild: genAndroidAdbForceInstall,
      mutatesPbxproj: false,
    ),

    // ── Android Kotlin compile ──
    // Target-app Kotlin source references a symbol that is never declared
    // (`Unresolved reference 'X'`), failing `compileXxxKotlin`. Delete Fix
    // cannot synthesise the missing declaration, so the remedy is detection +
    // a precise file:line:symbol hint (and the existing "do not install the
    // stale APK" guarantee). Hints-only — no artifact mutation.
    SelfHealRemedySpec(
      id: 'android_kotlin_unresolved_reference',
      layer: SelfHealLayer.inAppHints,
      exclusionGroup: SelfHealExclusionGroup.androidGradle,
      priority: 60,
      mutatesPbxproj: false,
    ),
  ];

  static SelfHealRemedySpec? byRegistryId(String id) {
    for (final SelfHealRemedySpec r in remedies) {
      if (r.registryPatternId == id) return r;
    }
    return null;
  }

  /// Ledger key for a job registry pattern (skips repeat expensive fixes).
  static String? ledgerRemedyIdForRegistryPattern(String registryPatternId) {
    final SelfHealRemedySpec? spec = byRegistryId(registryPatternId);
    return spec?.ledgerRemedyId;
  }

  /// Comma-separated generator capabilities (for Terminal script header).
  static String generatorCapabilitiesCsv() {
    final List<String> caps = remedies
        .where((SelfHealRemedySpec r) =>
            r.layer == SelfHealLayer.generatorBash &&
            r.generatorCapability != null)
        .map((SelfHealRemedySpec r) => r.generatorCapability!)
        .toSet()
        .toList()
      ..sort();
    return caps.join(',');
  }

  static SelfHealRemedySpec? byTerminalId(String id) {
    for (final SelfHealRemedySpec r in remedies) {
      if (r.terminalAutofixId == id) return r;
    }
    return null;
  }

  static List<SelfHealRemedySpec> terminalPythonRemediesOrdered() {
    final List<SelfHealRemedySpec> list = remedies
        .where((SelfHealRemedySpec r) =>
            r.layer == SelfHealLayer.terminalPython &&
            r.terminalAutofixId != null)
        .toList()
      ..sort((SelfHealRemedySpec a, SelfHealRemedySpec b) =>
          b.priority.compareTo(a.priority));
    return list;
  }
}

enum SelfHealLayer {
  generatorBash,
  terminalPython,
  inAppJob,
  inAppHints,
}

/// Only one remediation per group may run per healing pass.
enum SelfHealExclusionGroup {
  iosBundleId,
  iosSigning,
  iosNativeAssets,
  iosXcodeStructure,
  iosSwiftCompile,
  iosInstall,
  androidGradle,
  macSigning,
}

class SelfHealRemedySpec {
  const SelfHealRemedySpec({
    required this.id,
    required this.layer,
    required this.exclusionGroup,
    required this.priority,
    this.generatorCapability,
    this.fixedSinceBuild,
    this.supersedesWhenGeneratorAtLeast,
    this.registryPatternId,
    this.terminalAutofixId,
    this.ledgerRemedyId,
    this.mutatesPbxproj = false,
  });

  final String id;
  final SelfHealLayer layer;
  final SelfHealExclusionGroup exclusionGroup;
  final int priority;

  /// Logical name for generator/bash blocks (see ios_manual_terminal_recipe).
  final String? generatorCapability;

  /// Minimum Delete Fix `version+build` build segment when generator includes fix.
  final int? fixedSinceBuild;

  /// Skip terminal/job layer if script was generated at or above this build.
  final int? supersedesWhenGeneratorAtLeast;

  final String? registryPatternId;
  final String? terminalAutofixId;

  /// Key for [SelfHealRemedyLedger] (skip when postcondition still holds).
  final String? ledgerRemedyId;

  final bool mutatesPbxproj;
}
