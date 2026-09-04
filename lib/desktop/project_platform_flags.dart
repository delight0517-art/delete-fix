import 'dart:io';

/// Whether a scanned project tree has Flutter `ios/` or `android/` hosts.
class ProjectPlatformFlags {
  const ProjectPlatformFlags({
    required this.hasIos,
    required this.hasAndroid,
  });

  final bool hasIos;
  final bool hasAndroid;

  static Future<ProjectPlatformFlags> probe(String projectRoot) async {
    final bool ios = await Directory('$projectRoot/ios').exists();
    final bool android = await Directory('$projectRoot/android').exists();
    return ProjectPlatformFlags(hasIos: ios, hasAndroid: android);
  }
}
