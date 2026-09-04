import 'package:flutter/material.dart';

import 'deploy_platform_targets.dart';
import 'models.dart';
import 'native_apple_build.dart';
import 'apple_build_platform_probe.dart';

/// Which top-level Delete Fix tab initiated a build.
enum DeployActiveTab {
  mac,
  iphone,
  android,
}

/// Result of [DeployTabGuard.evaluate].
enum DeployTabGuardAction {
  /// Safe to continue (maybe after an in-flow confirm elsewhere).
  proceed,

  /// User cancelled or must not continue on this tab.
  blocked,
}

class DeployTabGuardVerdict {
  const DeployTabGuardVerdict({
    required this.action,
    this.titleKo,
    this.bodyKo,
    this.suggestedTabKo,
  });

  final DeployTabGuardAction action;
  final String? titleKo;
  final String? bodyKo;

  /// e.g. 「Mac 탭」 — shown when user is on the wrong tab.
  final String? suggestedTabKo;

  bool get mayProceed => action == DeployTabGuardAction.proceed;
}

/// Prevents installing a **Mac-only** build on iPhone (and the reverse confusion).
abstract final class DeployTabGuard {
  DeployTabGuard._();

  static Future<DeployTabGuardVerdict> evaluate({
    required DeployActiveTab tab,
    required FlutterProject project,
  }) async {
    final bool hasIos = await DeployPlatformTargets.hasIos(project);
    final bool hasMac = await DeployPlatformTargets.hasMac(project);
    final bool hasAndroid = await DeployPlatformTargets.hasAndroid(project);

    switch (tab) {
      case DeployActiveTab.iphone:
        if (!hasIos) {
          if (hasMac && !hasAndroid) {
            return DeployTabGuardVerdict(
              action: DeployTabGuardAction.blocked,
              titleKo: 'iPhone용 앱이 없어요',
              bodyKo:
                  '「${project.folderName}」에는 **iOS(iPhone) 타깃이 없습니다**.\n\n'
                  'Mac `.app` 은 iPhone에서 실행되지 않습니다. '
                  '같은 폴더에 Mac 전용 Xcode 프로젝트만 있으면 **Mac 탭**에서 '
                  'macOS 버전을 빌드하세요.\n\n'
                  'iPhone에 Mac 빌드를 설치하려는 실수를 막기 위해 '
                  '이 탭에서는 빌드를 시작하지 않습니다.',
              suggestedTabKo: 'Mac 탭',
            );
          }
          return DeployTabGuardVerdict(
            action: DeployTabGuardAction.blocked,
            titleKo: 'iPhone 빌드 불가',
            bodyKo:
                '「${project.folderName}」에 `ios/` 또는 iOS Xcode 타깃이 없습니다.\n'
                'Flutter면 `flutter create .` 로 ios를 추가하거나, '
                '올바른 소스 폴더를 등록했는지 확인하세요.',
          );
        }
        return const DeployTabGuardVerdict(
          action: DeployTabGuardAction.proceed,
        );

      case DeployActiveTab.mac:
        if (!hasMac && hasIos) {
          return DeployTabGuardVerdict(
            action: DeployTabGuardAction.blocked,
            titleKo: 'Mac 빌드 타깃 없음',
            bodyKo:
                '「${project.folderName}」에는 **macOS 타깃만 없고 iOS만** 있습니다.\n\n'
                'Mac 탭이 아니라 **iPhone 탭 → Terminal에서 빌드·설치** 를 사용하세요. '
                'iPhone에 Mac 앱을 넣을 수 없습니다.',
            suggestedTabKo: 'iPhone 탭',
          );
        }
        return const DeployTabGuardVerdict(
          action: DeployTabGuardAction.proceed,
        );

      case DeployActiveTab.android:
        if (!hasAndroid) {
          return DeployTabGuardVerdict(
            action: DeployTabGuardAction.blocked,
            titleKo: 'Android 모듈 없음',
            bodyKo:
                '「${project.folderName}」에 `android/` 폴더가 없습니다.\n'
                'APK는 Flutter Android 호스트가 있는 프로젝트만 빌드할 수 있어요.',
          );
        }
        return const DeployTabGuardVerdict(
          action: DeployTabGuardAction.proceed,
        );
    }
  }

  /// Shows [verdict] when blocked; returns whether the caller may proceed.
  static Future<bool> showIfBlocked(
    BuildContext context,
    DeployTabGuardVerdict verdict,
  ) async {
    if (verdict.mayProceed) return true;
    if (!context.mounted) return false;
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        icon: Icon(Icons.shield_rounded, color: Colors.orange.shade800),
        title: Text(verdict.titleKo ?? '빌드 차단'),
        content: Text(verdict.bodyKo ?? ''),
        actions: <Widget>[
          if (verdict.suggestedTabKo != null)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('${verdict.suggestedTabKo}으로 이동'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('확인'),
          ),
        ],
      ),
    );
    return false;
  }

  /// Native Mac-tab build on iOS-only VPN/NE projects — confirm before iPhone install.
  static Future<bool> confirmMacTabBuildsForIphoneIfNeeded({
    required BuildContext context,
    required FlutterProject project,
  }) async {
    if (!isNativeAppleBuildableKind(project.kind)) return true;
    final NativeXcodeLayout? layout = discoverNativeXcodeLayout(project.rootPath);
    if (layout == null) return true;
    final AppleBuildPlatformReport platform =
        await AppleBuildPlatformProbe.probe(
      projectRoot: project.rootPath,
      layout: layout,
    );
    final bool siblingMac =
        await findMacOnlyNativeXcodeProject(project.rootPath) != null;
    if (!platform.macDestinationLikelyWrong || siblingMac) return true;
    if (!context.mounted) return false;
    final bool? proceed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('Mac 탭 → iPhone 설치'),
        content: const Text(
          '이 프로젝트는 **iOS 전용** (VPN / Network Extension 등) 입니다.\n\n'
          'Mac `.app` 으로는 Mac에서 실행되지 않습니다. '
          '빌드 후 **iPhone에 설치** 됩니다 — Mac 버전을 폰에 넣는 것이 아닙니다.\n\n'
          '계속할까요?',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('iPhone에 설치 (Terminal)'),
          ),
        ],
      ),
    );
    return proceed == true;
  }
}
