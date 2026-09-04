import 'dart:io';

/// Environment for in-app `scripts/build_release.sh` (GUI PATH is often minimal).
class DeleteFixSelfBuildEnv {
  DeleteFixSelfBuildEnv._();

  static const String standardPathHead =
      '/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin';

  /// PATH + UTF-8 so `dirname`, `git`, `pod`, `flutter` work from Delete Fix.app.
  static Future<Map<String, String>> augment(Map<String, String> base) async {
    final Map<String, String> env = Map<String, String>.from(base);
    env['LANG'] = env['LANG']?.trim().isNotEmpty == true
        ? env['LANG']!.trim()
        : 'en_US.UTF-8';
    env['LC_ALL'] = env['LC_ALL']?.trim().isNotEmpty == true
        ? env['LC_ALL']!.trim()
        : 'en_US.UTF-8';
    _prependPathHead(env);
    final String? home = env['HOME'] ?? Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      for (final String rel in <String>[
        'flutter/bin',
        'fvm/default/bin',
        'development/flutter/bin',
      ]) {
        final String bin = '$home/$rel';
        if (await File('$bin/flutter').exists()) {
          _prependDir(env, bin);
        }
      }
    }
    return env;
  }

  static void _prependPathHead(Map<String, String> env) {
    final String current = env['PATH'] ?? '';
    final List<String> headParts = standardPathHead.split(':');
    final List<String> out = <String>[...headParts];
    for (final String p in current.split(Platform.pathSeparator)) {
      if (p.isNotEmpty && !out.contains(p)) out.add(p);
    }
    env['PATH'] = out.join(Platform.pathSeparator);
  }

  static void _prependDir(Map<String, String> env, String dir) {
    String n = dir;
    if (n.endsWith(Platform.pathSeparator)) {
      n = n.substring(0, n.length - 1);
    }
    final List<String> parts = (env['PATH'] ?? '').split(Platform.pathSeparator);
    if (parts.contains(n)) return;
    env['PATH'] = env['PATH'] == null || env['PATH']!.isEmpty
        ? n
        : '$n${Platform.pathSeparator}${env['PATH']}';
  }
}
