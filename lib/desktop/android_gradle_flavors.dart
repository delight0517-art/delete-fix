import 'dart:io';

/// Reads `productFlavors` from Gradle to pass `flutter build apk --flavor …`.
abstract final class AndroidGradleFlavorProbe {
  AndroidGradleFlavorProbe._();

  static const List<String> _gradlePaths = <String>[
    'android/app/build.gradle',
    'android/app/build.gradle.kts',
  ];

  static const Set<String> _gradleKeywords = <String>{
    'productFlavors',
    'flavorDimensions',
    'dimension',
    'create',
    'signingConfig',
    'buildTypes',
    'namespace',
    'applicationId',
  };

  /// Parses flavor names from `productFlavors { … }` (Groovy + Kotlin DSL).
  static Future<List<String>> listProductFlavors(String projectRoot) async {
    for (final String rel in _gradlePaths) {
      final File f = File('$projectRoot/$rel');
      if (!await f.exists()) continue;
      String text;
      try {
        text = await f.readAsString();
      } catch (_) {
        continue;
      }
      final List<String> parsed = _parseFlavors(text);
      if (parsed.isNotEmpty) return parsed;
    }
    return const <String>[];
  }

  static List<String> _parseFlavors(String text) {
    final int start = text.indexOf('productFlavors');
    if (start < 0) return const <String>[];
    final String slice = text.substring(
      start,
      start + 6000 > text.length ? text.length : start + 6000,
    );
    final Set<String> names = <String>{};
    for (final RegExpMatch m
        in RegExp(r'''create\s*\(\s*["'](\w+)["']\s*\)''').allMatches(slice)) {
      names.add(m.group(1)!);
    }
    for (final RegExpMatch m
        in RegExp(r'^\s+(\w+)\s*\{', multiLine: true).allMatches(slice)) {
      final String name = m.group(1)!;
      if (_gradleKeywords.contains(name)) continue;
      names.add(name);
    }
    return names.toList();
  }

  /// Extra args for `flutter build apk --release` (empty if no flavors).
  static Future<List<String>> flutterBuildApkExtraArgs(String projectRoot) async {
    final List<String> flavors = await listProductFlavors(projectRoot);
    if (flavors.isEmpty) return const <String>[];
    if (flavors.length == 1) {
      return <String>['--flavor', flavors.first];
    }
    // Prefer common primary flavor names, else first declared.
    for (final String prefer in <String>[
      'full',
      'editor',
      'main',
      'app',
      'production',
    ]) {
      if (flavors.contains(prefer)) {
        return <String>['--flavor', prefer];
      }
    }
    return <String>['--flavor', flavors.first];
  }

  static String koFlavorHint(List<String> flavors, List<String> extraArgs) {
    if (flavors.isEmpty) {
      return '표준 APK (app-release.apk)';
    }
    final String picked = extraArgs.length >= 2 ? extraArgs[1] : flavors.first;
    if (flavors.length == 1) {
      return 'Gradle flavor `$picked` → `app-$picked-release.apk`';
    }
    return 'Gradle flavors ${flavors.join(', ')} — 이번 빌드: `$picked`';
  }

  /// Extra args for `flutter build appbundle --release` (same flavor rules as APK).
  static Future<List<String>> flutterBuildAppbundleExtraArgs(
    String projectRoot,
  ) =>
      flutterBuildApkExtraArgs(projectRoot);
}
