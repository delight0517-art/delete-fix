import 'dart:io';

/// Finds the best release `.aab` under Flutter's `build/` tree.
Future<String?> findBuiltReleaseAab(String projectRoot) async {
  final List<String> preferred = <String>[
    '$projectRoot/build/app/outputs/bundle/release/app-release.aab',
    '$projectRoot/build/app/outputs/bundle/release/app.aab',
  ];
  for (final String path in preferred) {
    if (await File(path).exists()) return path;
  }

  final Directory bundleDir =
      Directory('$projectRoot/build/app/outputs/bundle');
  if (!await bundleDir.exists()) {
    return _findAnyAabUnder(Directory('$projectRoot/build'));
  }

  String? best;
  int bestScore = -1;
  await for (final FileSystemEntity e in bundleDir.list(recursive: true)) {
    if (e is! File || !e.path.endsWith('.aab')) continue;
    final String name = e.path.split('/').last.toLowerCase();
    if (name.contains('debug')) continue;
    int score = 0;
    if (name.contains('release')) score += 10;
    if (name.startsWith('app-')) score += 5;
    if (name == 'app-release.aab') score += 20;
    if (RegExp(r'^app-.+-release\.aab$').hasMatch(name)) score += 18;
    if (score > bestScore) {
      bestScore = score;
      best = e.path;
    }
  }
  return best ?? _findAnyAabUnder(Directory('$projectRoot/build'));
}

Future<String?> _findAnyAabUnder(Directory? root) async {
  if (root == null || !await root.exists()) return null;
  try {
    await for (final FileSystemEntity e in root.list(recursive: true)) {
      if (e is File &&
          e.path.endsWith('.aab') &&
          !e.path.toLowerCase().contains('debug')) {
        return e.path;
      }
    }
  } on FileSystemException {
    return null;
  }
  return null;
}
