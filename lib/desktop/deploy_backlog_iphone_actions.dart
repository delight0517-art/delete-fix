import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_navigator.dart';
import 'deploy_track_store.dart';
import 'ios_build_route_coordinator.dart';
import 'ios_terminal_recipe_service.dart';
import 'ios_runner_bundle_patch.dart';
import 'jobs.dart' show Job, isFlutterProjectFolder;
import 'ios_deploy_device_resolver.dart';
import 'sibling_install_prefs.dart';

/// Resolved iPhone target for deploy backlog Terminal actions.
class DeployBacklogIphoneTarget {
  const DeployBacklogIphoneTarget({
    required this.deviceId,
    this.deviceName,
    this.usingRemembered = false,
    this.rememberedSummaryKo,
  });

  final String deviceId;
  final String? deviceName;
  final bool usingRemembered;
  final String? rememberedSummaryKo;

  bool get hasDevice => deviceId.trim().isNotEmpty;
}

/// Terminal copy / launch for Update-all-apps backlog (works without live USB
/// probe when [LastKnownIphonePerProject] has a record).
abstract final class DeployBacklogIphoneActions {
  DeployBacklogIphoneActions._();

  static Future<DeployBacklogIphoneTarget?> resolve({
    required String projectRoot,
    String? liveDeviceId,
    String? liveDeviceName,
  }) async {
    final IosDeployDevicePick? pick = await IosDeployDeviceResolver.resolve(
      liveDeviceId: liveDeviceId,
      liveDeviceName: liveDeviceName,
      projectRoot: projectRoot,
    );
    if (pick == null) return null;
    return DeployBacklogIphoneTarget(
      deviceId: pick.deviceId,
      deviceName: pick.deviceName,
      usingRemembered: pick.usingRemembered,
      rememberedSummaryKo: pick.logLineKo(),
    );
  }

  static Future<String?> readBundleId(DeployBacklogEntry entry) async {
    if (entry.bundleId != null && entry.bundleId!.trim().isNotEmpty) {
      return entry.bundleId!.trim();
    }
    if (await isFlutterProjectFolder(entry.projectRoot)) {
      return readFlutterIosRunnerBundleId(entry.projectRoot);
    }
    return null;
  }

  static String effectiveBundleId(
    String baseBundleId,
    DeployBacklogEntry entry,
  ) {
    if (!entry.installAsSeparateApp) return baseBundleId.trim();
    final String? suffix = entry.siblingBundleSuffix?.trim();
    if (suffix == null ||
        suffix.isEmpty ||
        !isValidSiblingBundleSuffix(suffix)) {
      return baseBundleId.trim();
    }
    final String tail = '.$suffix';
    var base = baseBundleId.trim();
    while (base.endsWith(tail)) {
      base = base.substring(0, base.length - tail.length);
    }
    return '$base$tail';
  }

  static Future<String?> buildRecipeText({
    required DeployBacklogEntry entry,
    required DeployBacklogIphoneTarget target,
  }) async {
    final String? base = await readBundleId(entry);
    if (base == null || base.isEmpty) return null;
    final String bundle = effectiveBundleId(base, entry);
    String? siblingNote;
    if (entry.installAsSeparateApp) {
      siblingNote = '별도 앱(덮어쓰기 방지) · PRODUCT_BUNDLE_IDENTIFIER → $bundle';
    }
    final IosTerminalRecipeResult built = await IosTerminalRecipeService.build(
      projectRoot: entry.projectRoot,
      coreDeviceUuid: target.deviceId,
      bundleIdentifier: bundle,
      deviceNameHint: target.deviceName,
      productNameHint: entry.productName,
      siblingSuffixNote: siblingNote,
    );
    return built.recipe;
  }

  static Future<bool> copyRecipeToClipboard({
    required DeployBacklogEntry entry,
    required DeployBacklogIphoneTarget target,
    BuildContext? context,
  }) async {
    final String? text = await buildRecipeText(entry: entry, target: target);
    if (text == null || text.isEmpty) return false;
    await Clipboard.setData(ClipboardData(text: text));
    final BuildContext? ctx =
        context ?? DeleteFixNavigator.rootKey.currentContext;
    if (ctx != null && ctx.mounted) {
      final String extra = target.usingRemembered ? ' (직전 연결 iPhone UUID)' : '';
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
          content: Text(
            '▌ ${entry.folderName} 터미널 명령 복사$extra — Terminal.app에 붙여넣기',
          ),
        ),
      );
    }
    return true;
  }

  static Future<bool> launchTerminalReinstall({
    required DeployBacklogEntry entry,
    required DeployBacklogIphoneTarget target,
    bool deployBatchQueue = false,
    Job? attachJob,
    BuildContext? context,
  }) async {
    final String? base = await readBundleId(entry);
    if (base == null || base.isEmpty) return false;

    String? suffix;
    if (entry.installAsSeparateApp) {
      suffix = entry.siblingBundleSuffix?.trim();
      if (suffix == null || suffix.isEmpty) {
        suffix = await SiblingInstallPrefs.suffixForProject(
          projectRoot: entry.projectRoot,
          baseBundleId: base,
        );
        entry.siblingBundleSuffix = suffix;
      }
    }

    final bool ok = await IosBuildRouteCoordinator.launchTerminalOnly(
      projectRoot: entry.projectRoot,
      bundleId: base,
      deviceId: target.deviceId,
      deviceNameHint: target.deviceName,
      siblingBundleSuffix: suffix,
      productNameHint: entry.productName,
      attachJob: attachJob,
      deployBatchQueue: deployBatchQueue,
    );

    final BuildContext? ctx =
        context ?? DeleteFixNavigator.rootKey.currentContext;
    if (ctx != null && ctx.mounted && target.usingRemembered) {
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 8),
          content: Text(
            ok
                ? '▌ USB 미선택 · **직전 iPhone**으로 Terminal 시작: '
                      '${target.rememberedSummaryKo ?? target.deviceId}'
                : '▌ Terminal 시작 실패 — 「터미널 명령 복사」를 쓰세요.',
          ),
        ),
      );
    }
    return ok;
  }
}
