import 'dart:io';

/// Finds the best release `.apk` under Flutter's `build/` tree.
Future<String?> findBuiltReleaseApk(String projectRoot) async {
  final List<String> preferred = <String>[
    '$projectRoot/build/app/outputs/flutter-apk/app-release.apk',
    '$projectRoot/build/app/outputs/apk/release/app-release.apk',
    '$projectRoot/build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk',
    '$projectRoot/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk',
    '$projectRoot/build/app/outputs/flutter-apk/app-x86_64-release.apk',
  ];
  for (final String path in preferred) {
    if (await File(path).exists()) return path;
  }

  final Directory outputs = Directory('$projectRoot/build/app/outputs');
  if (!await outputs.exists()) {
    return _findAnyApkUnder(Directory('$projectRoot/build'));
  }

  String? best;
  int bestScore = -1;
  await for (final FileSystemEntity e in outputs.list(recursive: true)) {
    if (e is! File || !e.path.endsWith('.apk')) continue;
    final String name = e.path.split('/').last.toLowerCase();
    if (name.contains('debug')) continue;
    int score = 0;
    if (name.contains('release')) score += 10;
    if (name.startsWith('app-')) score += 5;
    if (name == 'app-release.apk') score += 20;
    if (RegExp(r'^app-.+-release\.apk$').hasMatch(name)) score += 18;
    if (score > bestScore) {
      bestScore = score;
      best = e.path;
    }
  }
  return best ?? _findAnyApkUnder(Directory('$projectRoot/build'));
}

Future<String?> _findAnyApkUnder(Directory? root) async {
  if (root == null || !await root.exists()) return null;
  try {
    await for (final FileSystemEntity e in root.list(recursive: true)) {
      if (e is File &&
          e.path.endsWith('.apk') &&
          !e.path.toLowerCase().contains('debug')) {
        return e.path;
      }
    }
  } on FileSystemException {
    return null;
  }
  return null;
}
