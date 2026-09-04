import 'dart:io';

import 'native_apple_build.dart';

/// Primary SDK the native Xcode project is meant to build for.
enum ApplePrimaryPlatform { ios, macos, both, unknown }

class AppleBuildPlatformReport {
  const AppleBuildPlatformReport({
    required this.primary,
    required this.iosSdkReferences,
    required this.macSdkReferences,
    required this.extensionTargetCount,
  });

  final ApplePrimaryPlatform primary;
  final int iosSdkReferences;
  final int macSdkReferences;
  final int extensionTargetCount;

  /// Building with `-destination platform=macOS` on an iOS-only tree.
  bool get macDestinationLikelyWrong =>
      primary == ApplePrimaryPlatform.ios &&
      macSdkReferences == 0 &&
      iosSdkReferences > 0;

  bool get shouldPreferIosDeviceDestination =>
      primary == ApplePrimaryPlatform.ios ||
      (primary == ApplePrimaryPlatform.unknown &&
          iosSdkReferences > macSdkReferences);

  String koDestinationHint() {
    switch (primary) {
      case ApplePrimaryPlatform.ios:
        return '이 프로젝트는 **iOS 기기**용입니다 (`generic/platform=iOS`).';
      case ApplePrimaryPlatform.macos:
        return '이 프로젝트는 **macOS**용입니다 (`platform=macOS`).';
      case ApplePrimaryPlatform.both:
        return 'iOS·macOS 타깃이 함께 있습니다 — 스킴/타깃에 맞는 destination 을 씁니다.';
      case ApplePrimaryPlatform.unknown:
        return 'SDK 힌트가 부족합니다 — Xcode에서 Cmd+B 로 먼저 확인하세요.';
    }
  }
}

/// Reads `project.pbxproj` under [projectRoot] (skips Pods) to infer iOS vs Mac.
class AppleBuildPlatformProbe {
  AppleBuildPlatformProbe._();

  static const List<String> _skip = <String>[
    '/Pods/',
    '/.git/',
    '/build/DeleteFixNativeDerivedData/',
  ];

  /// Platform flags for one `.xcodeproj` only (Mac-tab layout resolution).
  static Future<AppleBuildPlatformReport> probeSingleXcodeProject(
    String xcodeprojPath,
  ) async {
    final File pbx = File('$xcodeprojPath/project.pbxproj');
    if (!await pbx.exists()) {
      return const AppleBuildPlatformReport(
        primary: ApplePrimaryPlatform.unknown,
        iosSdkReferences: 0,
        macSdkReferences: 0,
        extensionTargetCount: 0,
      );
    }
    try {
      final String text = await pbx.readAsString();
      return _reportFromPbxText(text);
    } catch (_) {
      return const AppleBuildPlatformReport(
        primary: ApplePrimaryPlatform.unknown,
        iosSdkReferences: 0,
        macSdkReferences: 0,
        extensionTargetCount: 0,
      );
    }
  }

  static AppleBuildPlatformReport _reportFromPbxText(String text) {
    int iosRefs = RegExp(r'SDKROOT\s*=\s*iphoneos').allMatches(text).length;
    iosRefs +=
        RegExp(r'SUPPORTED_PLATFORMS\s*=\s*iphoneos').allMatches(text).length;
    int macRefs = RegExp(r'SDKROOT\s*=\s*macosx').allMatches(text).length;
    macRefs +=
        RegExp(r'SUPPORTED_PLATFORMS\s*=\s*macosx').allMatches(text).length;
    int extTargets = 0;
    if (text.contains('com.apple.product-type.app-extension') ||
        text.contains('appex')) {
      extTargets++;
    }
    ApplePrimaryPlatform primary;
    if (iosRefs > 0 && macRefs == 0) {
      primary = ApplePrimaryPlatform.ios;
    } else if (macRefs > 0 && iosRefs == 0) {
      primary = ApplePrimaryPlatform.macos;
    } else if (iosRefs > 0 && macRefs > 0) {
      primary = ApplePrimaryPlatform.both;
    } else {
      primary = ApplePrimaryPlatform.unknown;
    }
    return AppleBuildPlatformReport(
      primary: primary,
      iosSdkReferences: iosRefs,
      macSdkReferences: macRefs,
      extensionTargetCount: extTargets,
    );
  }

  static Future<AppleBuildPlatformReport> probe({
    required String projectRoot,
    NativeXcodeLayout? layout,
  }) async {
    if (layout?.projectPath != null && !layout!.hasWorkspace) {
      return probeSingleXcodeProject(layout.projectPath!);
    }
    int iosRefs = 0;
    int macRefs = 0;
    int extTargets = 0;
    final Directory root = Directory(projectRoot);
    if (await root.exists()) {
      try {
        await for (final FileSystemEntity ent in root.list(
          recursive: true,
          followLinks: false,
        )) {
          if (ent is! File || !ent.path.endsWith('project.pbxproj')) continue;
          if (_skip.any(ent.path.contains)) continue;
          final String text = await ent.readAsString();
          final AppleBuildPlatformReport slice = _reportFromPbxText(text);
          iosRefs += slice.iosSdkReferences;
          macRefs += slice.macSdkReferences;
          extTargets += slice.extensionTargetCount;
        }
      } catch (_) {}
    }

    ApplePrimaryPlatform primary;
    if (iosRefs > 0 && macRefs == 0) {
      primary = ApplePrimaryPlatform.ios;
    } else if (macRefs > 0 && iosRefs == 0) {
      primary = ApplePrimaryPlatform.macos;
    } else if (iosRefs > 0 && macRefs > 0) {
      primary = ApplePrimaryPlatform.both;
    } else {
      primary = ApplePrimaryPlatform.unknown;
    }

    return AppleBuildPlatformReport(
      primary: primary,
      iosSdkReferences: iosRefs,
      macSdkReferences: macRefs,
      extensionTargetCount: extTargets,
    );
  }
}
