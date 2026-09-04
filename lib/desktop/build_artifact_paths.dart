import 'dart:io';

import 'build_output_prefs.dart';

/// Where Delete Fix expects build outputs (shown in job log + settings).
class BuildArtifactPaths {
  BuildArtifactPaths._();

  static const String deleteFixCache = '~/Library/Caches/dev.rogan.deletefix';

  static Future<String> androidKakaoExportDirectory() async {
    final String? custom =
        await BuildOutputPrefs.getCustomAndroidExportDirectory();
    if (custom != null && custom.isNotEmpty) return custom;
    final String home = Platform.environment['HOME'] ?? '';
    return '$home/Desktop/Delete Fix Android (카톡용)';
  }

  static Future<String> androidPlayStoreExportDirectory() async {
    final String? custom =
        await BuildOutputPrefs.getCustomAndroidAabExportDirectory();
    if (custom != null && custom.isNotEmpty) return custom;
    final String home = Platform.environment['HOME'] ?? '';
    return '$home/Desktop/Delete Fix Android (Play 스토어 AAB)';
  }

  static String flutterProjectBuildDir(String projectRoot) =>
      '$projectRoot/build';

  static String androidGradleBuildDir(String projectRoot) =>
      '$projectRoot/build/app/outputs';

  static String androidReleaseApkHint(String projectRoot) =>
      '$projectRoot/build/app/outputs/flutter-apk/app-release.apk';

  static String androidReleaseAabHint(String projectRoot) =>
      '$projectRoot/build/app/outputs/bundle/release/app-release.aab';

  /// Stable export filename stem that avoids overwriting projects with the
  /// same leaf folder, e.g. `.../11Isle/isle` and `.../11-1Isle/isle`.
  static String androidExportFileStem(String projectRoot) {
    final String normalized = projectRoot
        .replaceAll('\\', '/')
        .replaceAll(RegExp(r'/+$'), '');
    final List<String> parts = normalized
        .split('/')
        .where((String p) => p.trim().isNotEmpty)
        .toList();
    final String leaf = _safeFilePart(parts.isNotEmpty ? parts.last : 'app');
    final String parent = parts.length >= 2
        ? _safeFilePart(parts[parts.length - 2])
        : '';
    final String hash = _shortStableHash(normalized);
    if (parent.isEmpty || parent == leaf) {
      return '${leaf}_$hash';
    }
    return '${leaf}_${parent}_$hash';
  }

  static Future<String> androidKakaoExportApkPath(
    String projectRoot, {
    String? versionLabel,
  }) async {
    final String dir = await androidKakaoExportDirectory();
    final String versionPart = versionLabel != null && versionLabel.isNotEmpty
        ? '_${_safeFilePart(versionLabel)}'
        : '';
    return '$dir/${androidExportFileStem(projectRoot)}${versionPart}_카톡용.apk';
  }

  static Future<String> androidPlayStoreExportAabPath(
    String projectRoot, {
    String? localeCode,
    String? versionLabel,
  }) async {
    final String dir = await androidPlayStoreExportDirectory();
    final String versionPart = versionLabel != null && versionLabel.isNotEmpty
        ? '_${_safeFilePart(versionLabel)}'
        : '';
    final String localePart = localeCode != null && localeCode.isNotEmpty
        ? '_${_safeFilePart(localeCode)}'
        : '';
    return '$dir/${androidExportFileStem(projectRoot)}${versionPart}_playstore$localePart.aab';
  }

  static String iosReleaseAppHint(String projectRoot) =>
      '$projectRoot/build/ios/iphoneos/Runner.app';

  static String macReleaseAppHint(String projectRoot, String productName) =>
      '$projectRoot/build/macos/Build/Products/Release/$productName.app';

  static String terminalApkScriptHint(String projectFolderName) =>
      '${deleteFixCache.replaceFirst('~', Platform.environment['HOME'] ?? '')}'
      '/term_apk_$projectFolderName.sh';

  static String terminalApkLogHint(String projectFolderName) =>
      '${deleteFixCache.replaceFirst('~', Platform.environment['HOME'] ?? '')}'
      '/term_apk_$projectFolderName.log';

  static String terminalAabScriptHint(String projectFolderName) =>
      '${deleteFixCache.replaceFirst('~', Platform.environment['HOME'] ?? '')}'
      '/term_aab_$projectFolderName.sh';

  static String terminalAabLogHint(String projectFolderName) =>
      '${deleteFixCache.replaceFirst('~', Platform.environment['HOME'] ?? '')}'
      '/term_aab_$projectFolderName.log';

  static List<String> summaryLines({
    required String projectRoot,
    required String kind,
    String? productName,
    String? exportApkPath,
    String? exportAabPath,
  }) {
    final String scriptStem = androidExportFileStem(projectRoot);
    final List<String> out = <String>[
      '▌ **빌드 출력 위치** ($kind)',
      '▌ 프로젝트: $projectRoot',
      '▌ Flutter build/: ${flutterProjectBuildDir(projectRoot)}',
    ];
    if (kind.contains('Android')) {
      out.add('▌ Gradle APK 후보: ${androidReleaseApkHint(projectRoot)}');
      if (exportApkPath != null) {
        out.add('▌ 카톡용 최종 APK: $exportApkPath');
      }
      if (exportAabPath != null ||
          kind.contains('AAB') ||
          kind.contains('Play')) {
        out.add('▌ Gradle AAB 후보: ${androidReleaseAabHint(projectRoot)}');
        if (exportAabPath != null) {
          out.add('▌ Play Store 최종 AAB: $exportAabPath');
        }
        out.add('▌ Terminal AAB 스크립트: ${terminalAabScriptHint(scriptStem)}');
        out.add('▌ Terminal AAB 로그: ${terminalAabLogHint(scriptStem)}');
      }
      out.add('▌ Terminal APK 스크립트: ${terminalApkScriptHint(scriptStem)}');
      out.add('▌ Terminal APK 로그: ${terminalApkLogHint(scriptStem)}');
    }
    if (kind.contains('iPhone') || kind.contains('iOS')) {
      out.add('▌ iOS .app: ${iosReleaseAppHint(projectRoot)}');
    }
    if (kind.contains('Mac') && productName != null) {
      out.add('▌ Mac .app: ${macReleaseAppHint(projectRoot, productName)}');
    }
    return out;
  }

  static String _safeFilePart(String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) return 'app';
    final String safe = trimmed
        .replaceAll(RegExp(r'[\s/\\:]+'), '_')
        .replaceAll(RegExp(r'[^0-9A-Za-z가-힣._-]'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return safe.isEmpty ? 'app' : safe;
  }

  static String _shortStableHash(String input) {
    var hash = 0x811c9dc5;
    for (final int unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }
}
