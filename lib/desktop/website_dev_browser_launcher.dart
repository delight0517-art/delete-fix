import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'silent_log.dart';

/// Ranges of `http(s)://…` in a log line for tappable spans.
class WebsiteDevUrlRange {
  const WebsiteDevUrlRange(this.start, this.end, this.url);
  final int start;
  final int end;
  final String url;
}

String _trimUrlJunk(String raw) {
  String s = raw.trim();
  while (s.isNotEmpty) {
    final String last = s[s.length - 1];
    if (last == ')' ||
        last == ']' ||
        last == ',' ||
        last == ';' ||
        last == "'" ||
        last == '"' ||
        last == '.' ||
        last == '…') {
      s = s.substring(0, s.length - 1);
      continue;
    }
    break;
  }
  return s;
}

/// Matches Next/Vite/npm dev server URLs in terminal output.
final RegExp _localhostUrl = RegExp(
  r'https?://(?:localhost|127\.0\.0\.1)(?::\d+)?(?:/[\w./?=&:%#-]*)?',
  caseSensitive: false,
);

final RegExp _lanDevUrl = RegExp(
  r'https?://192\.168\.\d+\.\d+(?::\d+)?(?:/[\w./?=&:%#-]*)?',
  caseSensitive: false,
);

/// Non-overlapping URL spans in [line] (localhost first, then LAN).
List<WebsiteDevUrlRange> findDevServerUrlRangesInLogLine(String line) {
  final List<WebsiteDevUrlRange> raw = <WebsiteDevUrlRange>[];
  for (final RegExp re in <RegExp>[_localhostUrl, _lanDevUrl]) {
    for (final RegExpMatch m in re.allMatches(line)) {
      final String u = _trimUrlJunk(m.group(0)!);
      if (u.isEmpty) continue;
      raw.add(WebsiteDevUrlRange(m.start, m.end, u));
    }
  }
  raw.sort((WebsiteDevUrlRange a, WebsiteDevUrlRange b) {
    if (a.start != b.start) return a.start.compareTo(b.start);
    return b.end.compareTo(a.end);
  });
  final List<WebsiteDevUrlRange> picked = <WebsiteDevUrlRange>[];
  for (final WebsiteDevUrlRange r in raw) {
    final bool overlaps = picked.any(
      (WebsiteDevUrlRange p) => !(r.end <= p.start || r.start >= p.end),
    );
    if (!overlaps) picked.add(r);
  }
  return picked;
}

/// Picks the best URL to open: last `localhost` / `127.0.0.1`, else last LAN.
String? pickBestUrlFromDevServerLog(String content) {
  String? lastLocal;
  for (final RegExpMatch m in _localhostUrl.allMatches(content)) {
    final String u = _trimUrlJunk(m.group(0)!);
    if (u.isNotEmpty) lastLocal = u;
  }
  if (lastLocal != null) return lastLocal;
  String? lastLan;
  for (final RegExpMatch m in _lanDevUrl.allMatches(content)) {
    final String u = _trimUrlJunk(m.group(0)!);
    if (u.isNotEmpty) lastLan = u;
  }
  return lastLan;
}

/// Tries Chrome, Firefox, Brave, Edge, Safari, then system default.
Future<void> openUrlInPreferredBrowser(String url) async {
  final String u = url.trim();
  if (u.isEmpty) return;

  const List<String> appNames = <String>[
    'Google Chrome',
    'Firefox',
    'Brave Browser',
    'Microsoft Edge',
    'Safari',
  ];

  for (final String name in appNames) {
    final String bundle = '/Applications/$name.app';
    if (!await File(bundle).exists()) continue;
    final ProcessResult r = await Process.run(
      'open',
      <String>['-a', bundle, u],
    );
    if (r.exitCode == 0) {
      await SilentLog.info(
        'website_dev_browser',
        'opened url=$u via=$name',
      );
      return;
    }
  }

  final ProcessResult fallback = await Process.run('open', <String>[u]);
  await SilentLog.info(
    'website_dev_browser',
    'opened url=$u via=default exit=${fallback.exitCode}',
  );
}

/// Polls [logPath] until a dev URL appears, then opens the browser once.
Future<void> pollLogAndOpenBrowserOnce({
  required String logPath,
  void Function(String line)? onLogLine,
  Duration pollInterval = const Duration(milliseconds: 700),
  Duration timeout = const Duration(seconds: 120),
}) async {
  final Stopwatch sw = Stopwatch()..start();
  bool opened = false;
  String lastContent = '';

  while (sw.elapsed < timeout && !opened) {
    try {
      final File f = File(logPath);
      if (await f.exists()) {
        final String content = await f.readAsString();
        if (content != lastContent) {
          lastContent = content;
          final String? url = pickBestUrlFromDevServerLog(content);
          if (url != null) {
            opened = true;
            await openUrlInPreferredBrowser(url);
            onLogLine?.call(
              '▌ 브라우저에서 열었어요: $url '
              '(Chrome → Firefox → Safari → 기본 순으로 시도)',
            );
            return;
          }
        }
      }
    } catch (e, st) {
      await SilentLog.info(
        'website_dev_browser',
        'poll_error path=$logPath err=$e',
      );
      debugPrint('pollLogAndOpenBrowserOnce: $e\n$st');
    }
    await Future<void>.delayed(pollInterval);
  }

  if (!opened) {
    onLogLine?.call(
      '▌ ${timeout.inSeconds}초 안에 로그에서 localhost 주소를 찾지 못했어요 — '
      '터미널 창의 URL을 확인하거나 작업 서랍 상단 「브라우저 열기」를 눌러 주세요.',
    );
  }
}
