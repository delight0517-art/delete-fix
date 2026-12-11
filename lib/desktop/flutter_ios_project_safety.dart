import 'dart:io';

/// Guards `flutter clean` and recursive deletes under [root].
Future<bool> isSafeFlutterProjectRootForDestructiveIosCommands(String root) async {
  final String r = root.trim();
  if (r.isEmpty) return false;
  final String lower = r.toLowerCase();
  if (lower.endsWith('.app')) return false;
  if (lower.contains('.app/')) return false;

  try {
    final String canon = await Directory(r).resolveSymbolicLinks();
    final String cl = canon.toLowerCase();
    if (cl.endsWith('.app') || cl.contains('.app/')) return false;
  } on FileSystemException {
    return false;
  }

  if (!await Directory(r).exists()) return false;
  if (!await File('$r/pubspec.yaml').exists()) return false;
  if (!await Directory('$r/ios').exists()) return false;
  if (!await Directory('$r/ios/Runner.xcodeproj').exists()) return false;
  return true;
}
