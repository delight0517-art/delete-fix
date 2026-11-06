import 'dart:io';

import 'models.dart';

/// Result of checking whether a folder can produce an Android APK.
class AndroidProjectCheck {
  const AndroidProjectCheck({
    required this.canBuildApk,
    required this.headlineKo,
    required this.detailKo,
    this.androidFolderPath,
  });

  final bool canBuildApk;
  final String headlineKo;
  final String detailKo;
  final String? androidFolderPath;
}

/// Inspects [projectRoot] for Flutter + `android/` host (Gradle app module).
Future<AndroidProjectCheck> inspectAndroidProject(String projectRoot) async {
  final String root = projectRoot.trim();
  if (root.isEmpty) {
    return const AndroidProjectCheck(
      canBuildApk: false,
      headlineKo: '프로젝트 경로 없음',
      detailKo: '폴더 경로가 비어 있어요.',
    );
  }

  final File pubspec = File('$root/pubspec.yaml');
  if (!await pubspec.exists()) {
    return const AndroidProjectCheck(
      canBuildApk: false,
      headlineKo: 'Flutter 프로젝트 아님',
      detailKo:
          '이 폴더에는 `pubspec.yaml` 이 없어요. '
          'Flutter 앱 루트( pubspec 있는 폴더 )를 선택해 주세요.',
    );
  }

  final Directory androidDir = Directory('$root/android');
  if (!await androidDir.exists()) {
    return AndroidProjectCheck(
      canBuildApk: false,
      headlineKo: 'Android 폴더 없음',
      detailKo:
          '「${root.split('/').last}」에는 **android/** 가 없어요.\n'
          'iPhone·Mac 전용이거나, 터미널에서 프로젝트 루트에 '
          '`flutter create . --platforms=android` 로 추가할 수 있어요.',
    );
  }

  final bool hasGradle = await File('$root/android/app/build.gradle').exists() ||
      await File('$root/android/app/build.gradle.kts').exists() ||
      await File('$root/android/build.gradle').exists() ||
      await File('$root/android/build.gradle.kts').exists();

  if (!hasGradle) {
    return AndroidProjectCheck(
      canBuildApk: false,
      headlineKo: 'Android 설정 불완전',
      detailKo:
          'android/ 폴더는 있지만 `android/app/build.gradle` 이 없어요. '
          'Flutter Android 플랫폼이 제대로 생성되지 않았을 수 있어요.',
      androidFolderPath: androidDir.path,
    );
  }

  return AndroidProjectCheck(
    canBuildApk: true,
    headlineKo: 'Android 준비됨',
    detailKo: 'android/ · Gradle 설정을 찾았어요. APK 빌드할 수 있어요.',
    androidFolderPath: androidDir.path,
  );
}

/// True when this Flutter tree has an `android/` Gradle host.
bool flutterProjectHasAndroidPlatform(String projectRoot) {
  final Directory androidDir = Directory('$projectRoot/android');
  return androidDir.existsSync() && File('$projectRoot/pubspec.yaml').existsSync();
}

/// Flutter projects under [projects] that can produce an APK.
List<FlutterProject> flutterProjectsWithAndroid(
  List<FlutterProject> projects,
) {
  return projects
      .where(
        (FlutterProject p) =>
            p.kind == ProjectKind.flutter &&
            flutterProjectHasAndroidPlatform(p.rootPath),
      )
      .toList()
    ..sort(
      (FlutterProject a, FlutterProject b) =>
          b.lastModified.compareTo(a.lastModified),
    );
}

/// Flutter projects **without** `android/` (show explanatory cards).
List<FlutterProject> flutterProjectsWithoutAndroid(
  List<FlutterProject> projects,
) {
  return projects
      .where(
        (FlutterProject p) =>
            p.kind == ProjectKind.flutter &&
            File('$p.rootPath/pubspec.yaml').existsSync() &&
            !flutterProjectHasAndroidPlatform(p.rootPath),
      )
      .toList()
    ..sort(
      (FlutterProject a, FlutterProject b) =>
          b.lastModified.compareTo(a.lastModified),
    );
}

/// Reads `applicationId` from `android/app/build.gradle(.kts)`.
Future<String?> readAndroidApplicationId(String projectRoot) async {
  final List<String> paths = <String>[
    '$projectRoot/android/app/build.gradle',
    '$projectRoot/android/app/build.gradle.kts',
  ];
  for (final String path in paths) {
    final File f = File(path);
    if (!await f.exists()) continue;
    final String text = await f.readAsString();
    final RegExp re = RegExp(
      r'applicationId(?:\s*[=:]\s*|\s+)["\x27]([^"\x27]+)["\x27]',
    );
    final RegExpMatch? m = re.firstMatch(text);
    if (m != null) return m.group(1)?.trim();
    final RegExp ns = RegExp(
      r'namespace(?:\s*[=:]\s*|\s+)["\x27]([^"\x27]+)["\x27]',
    );
    final RegExpMatch? n = ns.firstMatch(text);
    if (n != null) return n.group(1)?.trim();
  }
  return null;
}

/// Reads `version:` from pubspec for export file names.
Future<String?> readPubspecVersionLabel(String projectRoot) async {
  final File pubspec = File('$projectRoot/pubspec.yaml');
  if (!await pubspec.exists()) return null;
  try {
    final String text = await pubspec.readAsString();
    final RegExpMatch? m = RegExp(
      r'^version:\s*([^\s+#]+)',
      multiLine: true,
    ).firstMatch(text);
    if (m == null) return null;
    return m.group(1)!.replaceAll('+', '_');
  } on FileSystemException {
    return null;
  }
}
