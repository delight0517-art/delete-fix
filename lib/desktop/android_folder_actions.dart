import 'dart:io';

import 'android_apk_export.dart';
import 'build_artifact_paths.dart';
import 'services.dart';

/// Open Android-related folders in Finder (macOS).
abstract final class AndroidFolderActions {
  /// Gradle / Flutter APK output inside the project (`build/app/outputs` or `build/`).
  static Future<void> openProjectBuildOutputs(String projectRoot) async {
    final Directory outputs = Directory(
      BuildArtifactPaths.androidGradleBuildDir(projectRoot),
    );
    final Directory build = Directory(
      BuildArtifactPaths.flutterProjectBuildDir(projectRoot),
    );
    if (await outputs.exists()) {
      await Process.run('open', <String>[outputs.path]);
      return;
    }
    if (await build.exists()) {
      await Process.run('open', <String>[build.path]);
      return;
    }
    await Process.run('open', <String>[projectRoot]);
  }

  /// Desktop folder where the 카톡용 APK copy is saved.
  static Future<void> openKakaoExportFolder() async {
    final String dir = await androidKakaoExportDirectory();
    final Directory d = Directory(dir);
    if (!await d.exists()) {
      await d.create(recursive: true);
    }
    await Process.run('open', <String>[dir]);
  }

  /// Highlight a finished `.apk` in Finder.
  static Future<void> revealApk(String apkPath) =>
      revealInFinder(apkPath);

  /// Desktop folder where Play Store `.aab` copies are saved.
  static Future<void> openPlayStoreExportFolder() async {
    final String dir = await BuildArtifactPaths.androidPlayStoreExportDirectory();
    final Directory d = Directory(dir);
    if (!await d.exists()) {
      await d.create(recursive: true);
    }
    await Process.run('open', <String>[dir]);
  }

  /// Highlight a finished `.aab` in Finder.
  static Future<void> revealAab(String aabPath) => revealInFinder(aabPath);
}
