import 'dart:io';

import 'failure_patterns.dart';

enum ReceiveSharingIntentExtensionFixOutcome {
  patched,
  alreadyOk,
  noMatch,
  error,
}

class ReceiveSharingIntentExtensionFixResult {
  const ReceiveSharingIntentExtensionFixResult({
    required this.outcome,
    this.patchedPaths = const <String>[],
    this.errorMessage,
  });

  final ReceiveSharingIntentExtensionFixOutcome outcome;
  final List<String> patchedPaths;
  final String? errorMessage;
}

/// `receive_sharing_intent` calls `addApplicationDelegate` which is forbidden
/// when the workspace contains a Share Extension (Isle `IsleShareExtension`).
abstract final class ReceiveSharingIntentExtensionFix {
  ReceiveSharingIntentExtensionFix._();

  static bool matches(String logText) =>
      failureLogLooksLikeReceiveSharingIntentExtensionPlugin(logText);

  static const String _needle = 'registrar.addApplicationDelegate(instance)';
  static const String _guardMarker = '#if !APPLICATION_EXTENSION';

  static const List<String> koreanGuidanceLines = <String>[
    '▌ 🚨 receive_sharing_intent · Share Extension 충돌',
    '▌ 원인: `addApplicationDelegate` 는 **앱 확장(appex)** 에서 쓸 수 없어요.',
    '▌   Share Extension(IsleShareExtension)이 있는 프로젝트에서 플러그인이',
    '▌   함께 컴파일되면 Xcode가 이 줄에서 멈춥니다.',
    '▌ ──────────────────────────────────────────────',
    '▌ ✅ Delete Fix 자동: pub-cache 의 Swift 파일에',
    '▌   `#if !APPLICATION_EXTENSION` 로 감싼 뒤 **한 번 더 빌드**합니다.',
    '▌   (Share Extension 은 RSIShareViewController 만 쓰므로 안전합니다)',
    '▌ ──────────────────────────────────────────────',
    '▌ 💡 반복되면 iPhone 탭 → 「Terminal에서 빌드」로 스크립트 재생성',
    '▌   (우하단 Delete Fix 버전이 최신인지 확인)',
  ];

  static const String bashReportSnippet = r'''
deletefix_report_receive_sharing_extension() {
  if ! /usr/bin/grep -q 'addApplicationDelegate' "$DELETEFIX_LOG" 2>/dev/null \
     || ! /usr/bin/grep -q 'application extensions' "$DELETEFIX_LOG" 2>/dev/null; then
    return 1
  fi
  echo ""
  echo "▌ 🚨 Delete Fix · receive_sharing_intent · Share Extension 충돌"
  echo "▌ 원인: addApplicationDelegate 는 appex 에서 금지 — Share Extension 과 함께 빌드 시 실패"
  echo "▌ 자동: 위에서 entitlementprov 다음 rsishareext 패치가 적용됐다면 재빌드가 이어집니다"
  echo "▌ 수동: iPhone 탭 → 「Terminal에서 빌드」 재생성 (최신 Delete Fix)"
  echo "▌ 로그: $DELETEFIX_LOG"
  return 0
}
''';

  static Future<ReceiveSharingIntentExtensionFixResult> remediate({
    required String projectRoot,
    required String logText,
    void Function(String line)? log,
  }) async {
    final void Function(String line) put = log ?? ((_) {});
    if (!matches(logText)) {
      return const ReceiveSharingIntentExtensionFixResult(
        outcome: ReceiveSharingIntentExtensionFixOutcome.noMatch,
      );
    }

    final List<File> candidates = await _candidateSwiftFiles(
      projectRoot: projectRoot,
      logText: logText,
    );
    if (candidates.isEmpty) {
      put('▌ ⚠ receive_sharing_intent Swift 파일을 찾지 못했어요.');
      return const ReceiveSharingIntentExtensionFixResult(
        outcome: ReceiveSharingIntentExtensionFixOutcome.noMatch,
      );
    }

    final List<String> patched = <String>[];
    for (final File f in candidates) {
      try {
        final String? path = await _patchFile(f, put);
        if (path != null) {
          patched.add(path);
          break;
        }
      } on Object catch (e) {
        return ReceiveSharingIntentExtensionFixResult(
          outcome: ReceiveSharingIntentExtensionFixOutcome.error,
          errorMessage: '$e',
        );
      }
    }

    if (patched.isEmpty) {
      for (final File f in candidates) {
        if (await _alreadyPatched(f)) {
          put('▌ receive_sharing_intent: 이미 APPLICATION_EXTENSION 가드 적용됨');
          return ReceiveSharingIntentExtensionFixResult(
            outcome: ReceiveSharingIntentExtensionFixOutcome.alreadyOk,
            patchedPaths: <String>[f.path],
          );
        }
      }
      return const ReceiveSharingIntentExtensionFixResult(
        outcome: ReceiveSharingIntentExtensionFixOutcome.noMatch,
      );
    }

    put('▌ ✓ receive_sharing_intent APPLICATION_EXTENSION 가드 적용: ${patched.first}');
    return ReceiveSharingIntentExtensionFixResult(
      outcome: ReceiveSharingIntentExtensionFixOutcome.patched,
      patchedPaths: patched,
    );
  }

  static Future<List<File>> _candidateSwiftFiles({
    required String projectRoot,
    required String logText,
  }) async {
    final List<File> out = <File>[];
    final RegExp logPathRe = RegExp(
      r'([^\s]+/SwiftReceiveSharingIntentPlugin\.swift):\d+',
    );
    final RegExpMatch? m = logPathRe.firstMatch(logText);
    if (m != null) {
      final File fromLog = File(m.group(1)!);
      if (await fromLog.exists()) {
        out.add(fromLog);
      }
    }

    final String home = Platform.environment['HOME'] ?? '';
    if (home.isNotEmpty) {
      final Directory pub = Directory('$home/.pub-cache/hosted/pub.dev');
      if (await pub.exists()) {
        await for (final FileSystemEntity e in pub.list()) {
          if (e is! Directory) continue;
          if (!e.path.contains('receive_sharing_intent')) continue;
          final File swift = File(
            '${e.path}/ios/Classes/SwiftReceiveSharingIntentPlugin.swift',
          );
          if (await swift.exists() && !out.any((File f) => f.path == swift.path)) {
            out.add(swift);
          }
        }
      }
    }

    final File symlink = File(
      '$projectRoot/ios/.symlinks/plugins/receive_sharing_intent/ios/'
      'Classes/SwiftReceiveSharingIntentPlugin.swift',
    );
    if (await symlink.exists() && !out.any((File f) => f.path == symlink.path)) {
      out.add(symlink);
    }
    return out;
  }

  static Future<bool> _alreadyPatched(File f) async {
    final String src = await f.readAsString();
    if (!src.contains(_needle)) return true;
    return src.contains(_guardMarker) &&
        RegExp(
          r'#if\s+!APPLICATION_EXTENSION\s*\n\s*registrar\.addApplicationDelegate',
          multiLine: true,
        ).hasMatch(src);
  }

  static Future<String?> _patchFile(
    File f,
    void Function(String line) put,
  ) async {
    final String src = await f.readAsString();
    if (!src.contains(_needle)) return null;
    if (await _alreadyPatched(f)) return null;

    final RegExp lineRe = RegExp(
      r'^(\s*)registrar\.addApplicationDelegate\(instance\)\s*$',
      multiLine: true,
    );
    final RegExpMatch? lm = lineRe.firstMatch(src);
    if (lm == null) return null;

    final String indent = lm.group(1) ?? '        ';
    final String replacement = '${indent}#if !APPLICATION_EXTENSION\n'
        '${indent}registrar.addApplicationDelegate(instance)\n'
        '${indent}#endif';

    final String next = src.replaceFirst(lineRe, replacement);
    if (next == src) return null;

    final int ts = DateTime.now().millisecondsSinceEpoch;
    await File('${f.path}.deletefixbak.$ts').writeAsString(src);
    await f.writeAsString(next);
    put('▌ Delete Fix self-heal: receive_sharing_intent APPLICATION_EXTENSION 가드');
    return f.path;
  }

  /// Visible in tests — patch [src] without touching disk.
  static String? patchSourceForTest(String src) {
    if (!src.contains(_needle)) return null;
    final RegExp lineRe = RegExp(
      r'^(\s*)registrar\.addApplicationDelegate\(instance\)\s*$',
      multiLine: true,
    );
    final RegExpMatch? lm = lineRe.firstMatch(src);
    if (lm == null) return null;
    final String indent = lm.group(1) ?? '        ';
    final String replacement = '${indent}#if !APPLICATION_EXTENSION\n'
        '${indent}registrar.addApplicationDelegate(instance)\n'
        '${indent}#endif';
    return src.replaceFirst(lineRe, replacement);
  }

  static const String pythonAutofixSource = r'''
"""Delete Fix · receive_sharing_intent addApplicationDelegate vs Share Extension."""
import re
import shutil
import sys
import time
from pathlib import Path

NEEDLE = "registrar.addApplicationDelegate(instance)"
GUARD = "#if !APPLICATION_EXTENSION"


def _already_patched(src: str) -> bool:
    if NEEDLE not in src:
        return True
    return bool(
        re.search(
            r"#if\s+!APPLICATION_EXTENSION\s*\n\s*registrar\.addApplicationDelegate",
            src,
        )
    )


def _patch_src(src):
    m = re.search(
        r"^(\s*)registrar\.addApplicationDelegate\(instance\)\s*$",
        src,
        re.MULTILINE,
    )
    if not m:
        return None
    indent = m.group(1) or "        "
    repl = (
        f"{indent}#if !APPLICATION_EXTENSION\n"
        f"{indent}registrar.addApplicationDelegate(instance)\n"
        f"{indent}#endif"
    )
    return re.sub(
        r"^(\s*)registrar\.addApplicationDelegate\(instance\)\s*$",
        repl,
        src,
        count=1,
        flags=re.MULTILINE,
    )


def _candidates(root: str, log: str) -> list[Path]:
    out: list[Path] = []
    m = re.search(
        r"([^\s]+/SwiftReceiveSharingIntentPlugin\.swift):\d+",
        log,
    )
    if m:
        p = Path(m.group(1))
        if p.is_file():
            out.append(p)
    home = Path.home() / ".pub-cache" / "hosted" / "pub.dev"
    if home.is_dir():
        for d in home.iterdir():
            if not d.name.startswith("receive_sharing_intent"):
                continue
            swift = d / "ios" / "Classes" / "SwiftReceiveSharingIntentPlugin.swift"
            if swift.is_file() and swift not in out:
                out.append(swift)
    sym = (
        Path(root)
        / "ios"
        / ".symlinks"
        / "plugins"
        / "receive_sharing_intent"
        / "ios"
        / "Classes"
        / "SwiftReceiveSharingIntentPlugin.swift"
    )
    if sym.is_file() and sym not in out:
        out.append(sym)
    return out


def main() -> None:
    if len(sys.argv) < 3:
        sys.exit(2)
    root, log_path = sys.argv[1], sys.argv[2]
    try:
        with open(log_path, "r", encoding="utf-8", errors="replace") as f:
            log = f.read()
    except OSError:
        sys.exit(2)

    if "addApplicationDelegate" not in log or "application extensions" not in log:
        sys.exit(2)

    for p in _candidates(root, log):
        try:
            src = p.read_text(encoding="utf-8")
        except OSError:
            continue
        if _already_patched(src):
            print(f"[rsishareext-autofix] already OK: {p}")
            sys.exit(2)
        new = _patch_src(src)
        if not new or new == src:
            continue
        bak = p.with_suffix(p.suffix + f".deletefixbak.{int(time.time())}")
        shutil.copy2(p, bak)
        p.write_text(new, encoding="utf-8")
        print(f"[rsishareext-autofix] ✓ patched {p}")
        sys.exit(0)

    print("[rsishareext-autofix] pattern in log but Swift file not patchable; skip.")
    sys.exit(2)


if __name__ == "__main__":
    main()
''';
}
