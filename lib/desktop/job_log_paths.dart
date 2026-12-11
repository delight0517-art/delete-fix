import 'dart:io';

import 'package:flutter/material.dart';

/// Trims trailing punctuation often glued to paths in console logs.
String trimPathLogJunk(String raw) {
  String s = raw.trim();
  while (s.isNotEmpty &&
      (s.startsWith('"') || s.startsWith("'") || s.startsWith('`'))) {
    s = s.substring(1).trimLeft();
  }
  while (s.isNotEmpty) {
    final String last = s[s.length - 1];
    if (last == ')' ||
        last == ']' ||
        last == ',' ||
        last == ';' ||
        last == "'" ||
        last == '"' ||
        last == '`' ||
        last == '…' ||
        last == '.') {
      s = s.substring(0, s.length - 1).trimRight();
      continue;
    }
    break;
  }
  return s;
}

/// A filesystem path substring inside a single log line (for tappable spans).
class LogPathRange {
  const LogPathRange(this.start, this.end, this.path);
  final int start;
  final int end;
  final String path;
}

(int, int)? _boundsForCapturedGroup(RegExpMatch m, int group) {
  final String? g = m.group(group);
  if (g == null) return null;
  final String all = m.group(0)!;
  final int rel = all.indexOf(g);
  if (rel < 0) return null;
  final int a = m.start + rel;
  return (a, a + g.length);
}

bool _looksLikeIosBundlePath(String lower) {
  return lower.contains('/iphoneos/') ||
      lower.contains('/iphonesimulator/') ||
      (lower.contains('/build/ios/') && lower.contains('.app'));
}

/// True when [path] is a macOS app bundle we can launch on this Mac with `open`.
bool isHostRunnableMacApp(String path) {
  final String lower = path.toLowerCase().trim();
  if (!lower.endsWith('.app')) return false;
  if (_looksLikeIosBundlePath(lower)) return false;
  if (lower.contains('.app/plugins/')) return false;
  return lower.contains('/macos/') ||
      lower.contains('build/macos/') ||
      lower.contains('/products/release/') ||
      lower.contains('/products/debug/') ||
      lower.contains('/products/profile/') ||
      lower.startsWith('/applications/');
}

/// Path to `term_web_*.log` written by [ExternalTerminalWebsiteRunner].
String? inferWebsiteDevTerminalLogFromJob(List<String> log) {
  final RegExp re = RegExp(r'▌ 로그:\s*(\S+)');
  for (int i = log.length - 1; i >= 0; i--) {
    final RegExpMatch? m = re.firstMatch(log[i]);
    if (m == null) continue;
    final String p = trimPathLogJunk(m.group(1)!);
    if (p.contains('term_web_') && p.endsWith('.log')) return p;
  }
  return null;
}

/// Picks the best `.app` path to offer a one-tap **Run** after a successful job.
String? inferHostRunnableMacAppFromLog(List<String> log) {
  final RegExp newBuild = RegExp(r'^\s*✓\s*새\s*빌드:\s*(.+)\s*$');
  final RegExp buildResult = RegExp(r'^\s*▌\s*빌드\s*결과:\s*(.+)\s*$');
  final RegExp openQuoted = RegExp(r'open\s+-W\s+-a\s+"([^"]+\.app)"');

  for (int i = log.length - 1; i >= 0; i--) {
    final String line = log[i];
    for (final RegExp re in <RegExp>[newBuild, buildResult]) {
      final RegExpMatch? m = re.firstMatch(line);
      if (m != null) {
        final String p = trimPathLogJunk(m.group(1)!);
        if (p.isNotEmpty && isHostRunnableMacApp(p)) return p;
      }
    }
    final RegExpMatch? om = openQuoted.firstMatch(line);
    if (om != null) {
      final String p = trimPathLogJunk(om.group(1)!);
      if (p.isNotEmpty && isHostRunnableMacApp(p)) return p;
    }
  }
  return null;
}

/// Last `.app` / `.ipa` / `.xcarchive` path in the log (Finder target).
String? inferLastArtifactPathForFinder(List<String> log) {
  for (int i = log.length - 1; i >= 0; i--) {
    final List<LogPathRange> rs = findPathRangesInLogLine(log[i]);
    for (int j = rs.length - 1; j >= 0; j--) {
      final String lower = rs[j].path.toLowerCase();
      if (lower.endsWith('.app') ||
          lower.endsWith('.ipa') ||
          lower.endsWith('.xcarchive')) {
        return rs[j].path;
      }
    }
  }
  return null;
}

/// Any absolute path parsed from the log (e.g. `(cwd: …)`), last line wins.
String? inferLastAnyAbsolutePathFromLog(List<String> log) {
  for (int i = log.length - 1; i >= 0; i--) {
    final List<LogPathRange> rs = findPathRangesInLogLine(log[i]);
    if (rs.isNotEmpty) return rs.last.path;
  }
  return null;
}

/// Finds non-overlapping clickable path ranges in [line] (Finder / validation).
List<LogPathRange> findPathRangesInLogLine(String line) {
  final List<LogPathRange> raw = <LogPathRange>[];

  void addRawRange(int start, int endExclusive) {
    if (start < 0 || endExclusive > line.length || endExclusive <= start) {
      return;
    }
    final String p = trimPathLogJunk(line.substring(start, endExclusive));
    if (p.isEmpty || !p.startsWith('/')) return;
    raw.add(LogPathRange(start, endExclusive, p));
  }

  // (cwd: /path)
  final RegExp cwd = RegExp(r'\(cwd:\s*([^)]+)\)');
  for (final RegExpMatch m in cwd.allMatches(line)) {
    final (int, int)? b = _boundsForCapturedGroup(m, 1);
    if (b != null) {
      addRawRange(b.$1, b.$2);
    }
  }

  // file:///…
  final RegExp fileUrl = RegExp(r'file://(?:localhost)?(/[^\s)]+)');
  for (final RegExpMatch m in fileUrl.allMatches(line)) {
    final (int, int)? b = _boundsForCapturedGroup(m, 1);
    if (b != null) {
      addRawRange(b.$1, b.$2);
    }
  }

  void addExtensionBundle(String ext) {
    int from = 0;
    while (from < line.length) {
      final int dot = line.indexOf(ext, from);
      if (dot < 0) break;
      final int after = dot + ext.length;
      if (after < line.length) {
        final String ch = line[after];
        if (ch != ' ' &&
            ch != '\t' &&
            ch != ')' &&
            ch != '"' &&
            ch != "'" &&
            ch != '\n' &&
            ch != '/' &&
            ch != '.' &&
            ch != ',') {
          from = after;
          continue;
        }
      }
      final int slash = line.lastIndexOf('/', dot);
      if (slash >= 0) {
        addRawRange(slash, after);
      }
      from = after;
    }
  }

  addExtensionBundle('.app');
  addExtensionBundle('.ipa');
  addExtensionBundle('.xcarchive');

  // Fallback: /Users/… token without spaces (covers many logs).
  final RegExp users = RegExp(r'(?<![\w/])(/Users/[^\s)\]]+)');
  for (final RegExpMatch m in users.allMatches(line)) {
    addRawRange(m.start, m.end);
  }

  // Prefer longer spans so inner `.app` beats parent `(cwd:)` when overlapping.
  raw.sort((LogPathRange a, LogPathRange b) {
    final int la = a.end - a.start;
    final int lb = b.end - b.start;
    if (la != lb) return lb.compareTo(la);
    return a.start.compareTo(b.start);
  });
  final List<LogPathRange> picked = <LogPathRange>[];
  for (final LogPathRange r in raw) {
    final bool overlaps = picked.any(
      (LogPathRange p) => !(r.end <= p.start || r.start >= p.end),
    );
    if (!overlaps) picked.add(r);
  }
  picked.sort((LogPathRange a, LogPathRange b) => a.start.compareTo(b.start));
  return picked;
}

Future<void> revealPathInFinder(String path) async {
  final String p = trimPathLogJunk(path);
  if (p.isEmpty) return;
  try {
    final FileSystemEntityType t = FileSystemEntity.typeSync(p);
    if (t == FileSystemEntityType.notFound) {
      final Directory d = Directory(p);
      if (await d.exists()) {
        await Process.run('open', <String>[p]);
        return;
      }
      return;
    }
    if (t == FileSystemEntityType.directory) {
      await Process.run('open', <String>[p]);
      return;
    }
    await Process.run('open', <String>['-R', p]);
  } catch (_) {
    try {
      await Process.run('open', <String>['-R', p]);
    } catch (_) {/* ignore */}
  }
}

Future<void> launchHostMacApp(String appPath) async {
  final String p = trimPathLogJunk(appPath);
  if (p.isEmpty || !p.endsWith('.app')) return;
  await Process.run('open', <String>[p]);
}

Future<void> showPathActionSnack(
  BuildContext context,
  String message,
) async {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2),
    ),
  );
}
