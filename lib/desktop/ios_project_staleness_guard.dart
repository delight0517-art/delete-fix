import 'dart:io';

/// Catches the "stale duplicate project folder" failure class before a
/// Terminal build wastes 15–100s discovering it mid-Xcode-build.
///
/// Real incident (2026-07-20): an old, abandoned copy of the moa (isle)
/// project — "11Isle_SNS_contorl 2", last touched 2026-07-06 — shared the
/// exact same iOS bundle id as the actively-developed folder. Nothing in the
/// resolve path re-validated that the picked folder was actually complete,
/// so the build ran all the way to `flutter build ios` before failing with
/// "unable to find directory entry in pubspec.yaml: .../assets/branding/" —
/// an asset folder that only ever existed in the newer, correct copy.
///
/// This does a cheap, dependency-free sanity check: parse the `assets:`
/// list under `flutter:` in pubspec.yaml (same manual line-scan style
/// already used elsewhere in this codebase — no `package:yaml` dependency)
/// and confirm every declared path actually exists under [projectRoot].
abstract final class IosProjectStalenessGuard {
  IosProjectStalenessGuard._();

  /// Returns a human-readable Korean error if [projectRoot] looks stale
  /// (missing assets its own pubspec.yaml declares), or null if it's fine.
  static Future<String?> checkMissingAssets(String projectRoot) async {
    final String root = projectRoot.trim();
    final File pubspec = File('$root/pubspec.yaml');
    if (!await pubspec.exists()) return null; // not a Flutter project — not our concern

    List<String> lines;
    try {
      lines = await pubspec.readAsLines();
    } catch (_) {
      return null; // unreadable — don't block on something we can't diagnose
    }

    final List<String> declaredAssets = <String>[];
    bool inFlutterBlock = false;
    bool inAssetsList = false;
    int flutterIndent = -1;
    int assetsIndent = -1;

    int indentOf(String line) => line.length - line.trimLeft().length;

    for (final String raw in lines) {
      if (raw.trim().isEmpty || raw.trim().startsWith('#')) continue;
      final int indent = indentOf(raw);
      final String trimmed = raw.trim();

      if (!inFlutterBlock) {
        if (trimmed == 'flutter:') {
          inFlutterBlock = true;
          flutterIndent = indent;
        }
        continue;
      }
      // Left the `flutter:` block entirely (dedented back to root or less).
      if (indent <= flutterIndent && trimmed != 'flutter:') {
        break;
      }
      if (!inAssetsList) {
        if (trimmed == 'assets:') {
          inAssetsList = true;
          assetsIndent = indent;
        }
        continue;
      }
      // Left the `assets:` list (dedented back to `flutter:`-level or less).
      if (indent <= assetsIndent) {
        inAssetsList = false;
        if (trimmed == 'assets:') {
          // Shouldn't normally happen twice, but stay safe.
          assetsIndent = indent;
          inAssetsList = true;
        }
        continue;
      }
      if (trimmed.startsWith('- ')) {
        final String path = trimmed.substring(2).trim();
        if (path.isNotEmpty) declaredAssets.add(path);
      }
    }

    if (declaredAssets.isEmpty) return null;

    final List<String> missing = <String>[];
    for (final String asset in declaredAssets) {
      final String full = '$root/$asset';
      final bool isDir = asset.endsWith('/');
      final bool exists = isDir
          ? await Directory(full).exists()
          : (await File(full).exists() || await Directory(full).exists());
      if (!exists) missing.add(asset);
    }

    if (missing.isEmpty) return null;

    final String parent = root.contains('/')
        ? root.substring(0, root.lastIndexOf('/'))
        : root;
    final String folderName = root.split('/').last;
    String siblingHint = '';
    try {
      final List<String> siblings = await Directory(parent)
          .list()
          .where((e) => e is Directory)
          .map((e) => e.path.split('/').last)
          .where((name) =>
              name != folderName &&
              (name.startsWith(folderName) || folderName.startsWith(name)))
          .toList();
      if (siblings.isNotEmpty) {
        siblingHint =
            '\n비슷한 이름의 다른 폴더도 있어요 — 그중 하나가 최신 폴더일 수 있어요: '
            '${siblings.join(", ")}';
      }
    } catch (_) {/* best-effort hint only */}

    return '이 프로젝트 폴더가 오래되거나 불완전해 보여요 (pubspec.yaml에 선언된 '
        '에셋 ${missing.length}개가 실제로 없음):\n'
        '${missing.take(5).join("\n")}'
        '${missing.length > 5 ? "\n...외 ${missing.length - 5}개" : ""}\n'
        '경로: $root$siblingHint\n'
        '방치된 옛 복사본을 잘못 골랐을 가능성이 커요 — 실제 작업 중인 폴더가 맞는지 확인해 주세요.';
  }
}
