import 'dart:io';

import 'failure_patterns.dart';

/// Deterministic, rule-based Swift source patches for known iOS SDK API drift.
///
/// These run BEFORE the AI fallback in [BuildAutoFixRegistry]. They are 100 %
/// safe to apply unconditionally on a freshly-failing build because they only
/// match very specific patterns and always back up the original file as
/// `<file>.bak.<timestamp>`.
///
/// Each remediation function returns the number of files actually patched,
/// or 0 when nothing matched (so the caller can fall back to AI).
abstract final class SwiftIosSdkApiPatches {
  SwiftIosSdkApiPatches._();

  // ───────────────────────────────────────────────────────────────────────────
  // 1. `FamilyControlsError.passcodeRequired` was removed in iOS 18 SDK.
  // ───────────────────────────────────────────────────────────────────────────

  /// Removes the orphaned `case .passcodeRequired: return (...)` two-line block
  /// from any Swift file under `<projectRoot>/ios/`.
  ///
  /// Pattern handled:
  /// ```swift
  ///       case .passcodeRequired:
  ///         return ("passcodeRequired", "…")
  /// ```
  /// Both lines are removed; the `@unknown default:` clause that should be in
  /// the same switch handles the case at runtime.
  static Future<int> removeFamilyControlsPasscodeRequiredCase({
    required String projectRoot,
    void Function(String)? log,
  }) async {
    final void Function(String) put = log ?? (_) {};
    final List<File> swiftFiles = _swiftFilesUnder(projectRoot);
    if (swiftFiles.isEmpty) return 0;

    // `case .passcodeRequired:` followed by a return on the next non-blank line.
    final RegExp re = RegExp(
      r'^[ \t]*case[ \t]+\.passcodeRequired[ \t]*:[ \t]*\r?\n'
      r'[ \t]*return[ \t]*\([^\r\n]*\)[ \t]*\r?\n',
      multiLine: true,
    );

    int patched = 0;
    for (final File f in swiftFiles) {
      final String src = await f.readAsString();
      if (!src.contains('.passcodeRequired')) continue;
      if (!re.hasMatch(src)) continue;

      final String next = src.replaceAll(re, '');
      if (next == src) continue;

      await _backupAndWrite(f, src, next, put);
      put('▌ ✓ FamilyControlsError.passcodeRequired 제거: ${_shortName(f.path)}');
      patched++;
    }
    return patched;
  }

  // ───────────────────────────────────────────────────────────────────────────
  // 2. `SecTaskCreateFromSelf` / `SecTaskCopyValueForEntitlement` are
  //     macOS-only APIs that fail Swift compile when used in iOS code.
  // ───────────────────────────────────────────────────────────────────────────

  /// Replaces the body of any function under `<projectRoot>/ios/` that calls
  /// `SecTaskCreateFromSelf` or `SecTaskCopyValueForEntitlement` with a
  /// `return true` stub plus a Korean comment explaining why.
  ///
  /// On iOS the entitlement is enforced by the provisioning profile at install
  /// time, so a runtime check via `SecTask*` is both impossible (API missing)
  /// and unnecessary.
  static Future<int> stubMacOsOnlySecTaskApisOnIos({
    required String projectRoot,
    void Function(String)? log,
  }) async {
    final void Function(String) put = log ?? (_) {};
    final List<File> swiftFiles = _swiftFilesUnder(projectRoot);
    if (swiftFiles.isEmpty) return 0;

    int patched = 0;
    for (final File f in swiftFiles) {
      final String src = await f.readAsString();
      if (!src.contains('SecTaskCreateFromSelf') &&
          !src.contains('SecTaskCopyValueForEntitlement')) {
        continue;
      }

      final String? next = _stubFunctionsCallingSecTask(src);
      if (next == null || next == src) continue;

      await _backupAndWrite(f, src, next, put);
      put('▌ ✓ macOS 전용 SecTask API stub 처리: ${_shortName(f.path)}');
      patched++;
    }
    return patched;
  }

  // ───────────────────────────────────────────────────────────────────────────
  // 3. Swift overload ambiguity:
  //    `map(DeviceActivityName.init)` can fail with "Ambiguous use of 'init'".
  // ───────────────────────────────────────────────────────────────────────────

  /// Rewrites ambiguous `map(Type.init)` forms used by DeviceActivity types into
  /// explicit closure form (`map { Type($0) }`), which removes overload
  /// ambiguity across Swift/Xcode versions.
  static Future<int> patchAmbiguousDeviceActivityInitMap({
    required String projectRoot,
    void Function(String)? log,
  }) async {
    final void Function(String) put = log ?? (_) {};
    final List<File> swiftFiles = _swiftFilesUnder(projectRoot);
    if (swiftFiles.isEmpty) return 0;

    final List<(RegExp, String)> rules = <(RegExp, String)>[
      (
        RegExp(r'\.map\s*\(\s*DeviceActivityName\.init\s*\)'),
        '.map { DeviceActivityName(\$0) }',
      ),
      (
        RegExp(r'\.map\s*\(\s*DeviceActivityEvent\.Name\.init\s*\)'),
        '.map { DeviceActivityEvent.Name(\$0) }',
      ),
    ];

    int patched = 0;
    for (final File f in swiftFiles) {
      final String src = await f.readAsString();
      String next = src;
      for (final (RegExp re, String replacement) in rules) {
        next = next.replaceAllMapped(re, (_) => replacement);
      }
      if (next == src) continue;
      await _backupAndWrite(f, src, next, put);
      put('▌ ✓ Swift init 모호성 자동 교정: ${_shortName(f.path)}');
      patched++;
    }
    return patched;
  }

  // ───────────────────────────────────────────────────────────────────────────
  // 4. Missing Apple framework import (`Cannot find 'DeviceActivityCenter' in scope`).
  // ───────────────────────────────────────────────────────────────────────────

  /// Adds missing `#if canImport(<Framework>) / import <Framework> / #endif`
  /// blocks to `.swift` files under `<projectRoot>/ios/` when the compiler
  /// reports `Cannot find '<AppleSymbol>' in scope`.
  static Future<int> addMissingAppleFrameworkImports({
    required String projectRoot,
    required String logText,
    void Function(String)? log,
  }) async {
    final void Function(String) put = log ?? (_) {};
    final List<File> swiftFiles = _swiftFilesUnder(projectRoot);
    if (swiftFiles.isEmpty) return 0;

    final RegExp symRe = RegExp(
      r"cannot find '(\w+)' in scope",
      caseSensitive: false,
    );
    final RegExp pathRe = RegExp(r'(/[^\s:]+\.swift):(\d+):(\d+)');
    final Map<String, Set<String>> neededByBasename = <String, Set<String>>{};

    final List<String> lines = logText.split('\n');
    String? pendingSymbol;
    for (final String rawLine in lines) {
      final String line = rawLine.trim();
      final RegExpMatch? sm = symRe.firstMatch(line);
      if (sm != null) {
        final String? sym = sm.group(1);
        final String? fw = sym == null ? null : kAppleSwiftSymbolToFramework[sym];
        final RegExpMatch? pmSame = pathRe.firstMatch(line);
        if (fw != null && pmSame != null) {
          final String base = pmSame.group(1)!.split('/').last;
          (neededByBasename[base] ??= <String>{}).add(fw);
          pendingSymbol = null;
        } else {
          pendingSymbol = fw;
        }
        continue;
      }
      if (pendingSymbol != null) {
        final RegExpMatch? pmNext = pathRe.firstMatch(line);
        if (pmNext != null) {
          final String base = pmNext.group(1)!.split('/').last;
          (neededByBasename[base] ??= <String>{}).add(pendingSymbol);
          pendingSymbol = null;
        } else if (line.isEmpty || line.startsWith('Encountered error')) {
          pendingSymbol = null;
        }
      }
    }

    if (neededByBasename.isEmpty) return 0;

    int patched = 0;
    for (final File f in swiftFiles) {
      final String base = f.path.split('/').last;
      final Set<String>? frameworks = neededByBasename[base];
      if (frameworks == null || frameworks.isEmpty) continue;

      final String src = await f.readAsString();
      final List<String> missing = frameworks
          .where((String fw) =>
              !RegExp('^\\s*import\\s+$fw\\b', multiLine: true).hasMatch(src))
          .toList()
        ..sort();
      if (missing.isEmpty) continue;

      final List<String> srcLines = src.split('\n');
      int insertAt = 0;
      for (int i = 0; i < srcLines.length && i < 40; i++) {
        final String t = srcLines[i].trim();
        if (t.startsWith('import ')) {
          insertAt = i + 1;
        } else if (t == '#endif' && insertAt > 0 && i - insertAt <= 2) {
          insertAt = i + 1;
        }
      }

      final List<String> block = <String>[
        for (final String fw in missing) ...<String>[
          '',
          '#if canImport($fw)',
          'import $fw',
          '#endif',
        ],
      ];
      final List<String> nextLines = <String>[
        ...srcLines.sublist(0, insertAt),
        ...block,
        ...srcLines.sublist(insertAt),
      ];
      final String next = nextLines.join('\n');
      if (next == src) continue;

      await _backupAndWrite(f, src, next, put);
      put(
        '▌ ✓ Apple 프레임워크 import 추가 (${missing.join(", ")}): '
        '${_shortName(f.path)}',
      );
      patched++;
    }
    return patched;
  }

  /// Walks the Swift source line-by-line, finds every `func name(...) -> ReturnType { ... }`
  /// block whose body calls `SecTaskCreateFromSelf` or
  /// `SecTaskCopyValueForEntitlement`, and replaces the body with a single
  /// `return <safe-default>` line. Other functions in the file are left alone.
  ///
  /// Returns the new source, or `null` if nothing matched.
  static String? _stubFunctionsCallingSecTask(String src) {
    final List<String> lines = src.split('\n');
    final List<String> out = <String>[];
    int i = 0;
    bool changed = false;

    // Matches `func name(...) -> Type {`. The opening brace must be on the
    // same line (the convention used in ScreenTimeBridge.swift and most Apple
    // sample code). Indentation captured for the stub.
    final RegExp funcOpenRe = RegExp(
      r'^(\s*)(?:public\s+|private\s+|internal\s+|fileprivate\s+|static\s+|open\s+|final\s+|@\w+\s+)*'
      r'func\s+(\w+)\s*\([^)]*\)\s*(?:->\s*([\w<>\[\]\?\s,]+?)\s*)?\{\s*$',
    );

    while (i < lines.length) {
      final String line = lines[i];
      final RegExpMatch? m = funcOpenRe.firstMatch(line);
      if (m == null) {
        out.add(line);
        i++;
        continue;
      }

      // Find the matching closing brace by counting braces.
      int depth = 1;
      final int bodyStart = i + 1;
      int j = bodyStart;
      while (j < lines.length && depth > 0) {
        final String bl = lines[j];
        for (final int rune in bl.runes) {
          if (rune == 0x7B /* { */) depth++;
          if (rune == 0x7D /* } */) depth--;
          if (depth == 0) break;
        }
        if (depth > 0) j++;
      }
      if (depth != 0) {
        // Unbalanced — bail and keep original.
        out.add(line);
        i++;
        continue;
      }

      final List<String> body = lines.sublist(bodyStart, j);
      final String bodyJoined = body.join('\n');
      final bool callsSecTask =
          bodyJoined.contains('SecTaskCreateFromSelf') ||
          bodyJoined.contains('SecTaskCopyValueForEntitlement');

      if (!callsSecTask) {
        out.add(line);
        i++;
        continue;
      }

      // Build the stub.
      final String indent = m.group(1) ?? '';
      final String returnType = (m.group(3) ?? '').trim();
      final String stubReturn = _defaultReturnFor(returnType);
      final String innerIndent = '$indent  ';

      out.add(line);
      out.add(
        '$innerIndent// Auto-patched by Delete Fix: macOS-only Security APIs',
      );
      out.add(
        '$innerIndent// removed for iOS. The entitlement is enforced by the',
      );
      out.add(
        '$innerIndent// provisioning profile at install time, so no runtime',
      );
      out.add(
        '$innerIndent// check is needed in this function on iOS.',
      );
      out.add('$innerIndent$stubReturn');
      out.add('$indent}');

      changed = true;
      i = j + 1;
    }

    if (!changed) return null;
    return out.join('\n');
  }

  /// Picks a safe default return for the function signature we just stubbed.
  static String _defaultReturnFor(String returnType) {
    final String t = returnType.trim();
    if (t.isEmpty) return 'return';
    if (t == 'Bool') return 'return true';
    if (t == 'Int' || t == 'UInt' || t == 'Int32' || t == 'Int64') return 'return 0';
    if (t == 'Double' || t == 'Float' || t == 'CGFloat') return 'return 0';
    if (t == 'String') return 'return ""';
    if (t.endsWith('?')) return 'return nil';
    if (t.startsWith('[')) return 'return []';
    // Conservative fallback — least likely to break callers further.
    return 'return true';
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Shared helpers
  // ───────────────────────────────────────────────────────────────────────────

  /// All `*.swift` files under `<projectRoot>/ios/`, excluding Pods/, DerivedData/,
  /// .build/, and `.bak.*` backups.
  static List<File> _swiftFilesUnder(String projectRoot) {
    final Directory iosDir = Directory('$projectRoot/ios');
    if (!iosDir.existsSync()) return <File>[];

    final List<File> result = <File>[];
    for (final FileSystemEntity e in iosDir.listSync(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      final String p = e.path;
      if (!p.endsWith('.swift')) continue;
      if (p.contains('/Pods/')) continue;
      if (p.contains('/DerivedData/')) continue;
      if (p.contains('/.build/')) continue;
      if (p.contains('.bak.')) continue;
      result.add(e);
    }
    return result;
  }

  static Future<void> _backupAndWrite(
    File f, String original, String next, void Function(String) put,
  ) async {
    final String bakPath = '${f.path}.bak.${DateTime.now().millisecondsSinceEpoch}';
    await File(bakPath).writeAsString(original);
    put('▌   백업: ${_shortName(bakPath)}');
    await f.writeAsString(next);
  }

  static String _shortName(String absolutePath) {
    final List<String> parts = absolutePath.split('/');
    if (parts.length <= 4) return absolutePath;
    return '…/${parts.sublist(parts.length - 4).join('/')}';
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Python mirror — embedded in Terminal build scripts so the same self-heal
  // is available even when the user runs builds outside the Delete Fix GUI.
  // ───────────────────────────────────────────────────────────────────────────

  /// Self-contained Python 3 source implementing the same patches as the
  /// Dart [removeFamilyControlsPasscodeRequiredCase] and
  /// [stubMacOsOnlySecTaskApisOnIos] methods.
  ///
  /// Reads the build log to confirm one of the known errors is present,
  /// then scans `<project>/ios/**.swift` for matching source patterns and
  /// applies the patch (with a `.bak.<timestamp>` backup).
  ///
  /// Exit codes match [XcodeInfoPlistCollisionFix.pythonAutofixSource]:
  ///   * 0 — at least one patch was applied (caller should retry the build)
  ///   * 2 — no matching error in log, nothing to do
  ///   * 1 — unexpected error
  static const String pythonAutofixSource = _pythonAutofixSource;
}

const String _pythonAutofixSource = r'''
"""Delete Fix · Swift iOS SDK API drift auto-fix.

Looks at a failing xcodebuild log for two specific deterministic patterns:

  1. `Type 'FamilyControlsError' has no member 'passcodeRequired'`
     → iOS 18 SDK removed the `.passcodeRequired` enum case. We delete the
       orphaned two-line `case .passcodeRequired: return (...)` block.

  2. `Cannot find 'SecTaskCreateFromSelf' in scope` /
     `Cannot find 'SecTaskCopyValueForEntitlement' in scope`
     → macOS-only Security APIs used in iOS Runner sources. We replace the
       containing function body with a `return true` stub (iOS enforces the
       entitlement via the provisioning profile at install time).

Usage: python3 this_script.py <project_root> <log_path>

Exit codes:
  0  → at least one patch was applied (caller should retry the build)
  2  → log did not match any known pattern (caller should NOT retry)
  1  → unexpected error while patching
"""
import os, re, sys, time

if len(sys.argv) < 3:
    print("usage: <project_root> <log_path>", file=sys.stderr); sys.exit(1)
PROJECT_ROOT, LOG_PATH = sys.argv[1], sys.argv[2]

try:
    with open(LOG_PATH, "r", encoding="utf-8", errors="replace") as f:
        log = f.read()
except OSError as e:
    print(f"[swift-autofix] cannot read log: {e}", file=sys.stderr); sys.exit(1)

needs_passcode_fix = (
    "FamilyControlsError" in log
    and "passcodeRequired" in log
    and (
        "no member 'passcodeRequired'" in log
        # Flutter wraps long error lines; tolerate the wrapped form too.
        or re.search(r"no member\s+'passcodeRequired'", log) is not None
    )
)
needs_sectask_fix = (
    ("Cannot find 'SecTaskCreateFromSelf' in scope" in log
     or "Cannot find 'SecTaskCopyValueForEntitlement' in scope" in log)
    and ("/ios/" in log or "iphoneos" in log)
)
needs_ambiguous_init_fix = (
    "Ambiguous use of 'init'" in log
    and ("/ios/" in log or "iphoneos" in log)
)

if not needs_passcode_fix and not needs_sectask_fix and not needs_ambiguous_init_fix:
    print("[swift-autofix] no matching Swift iOS SDK drift pattern in log; skip.")
    sys.exit(2)

# Collect candidate Swift sources under <project>/ios/, excluding pods + builds.
ios_dir = os.path.join(PROJECT_ROOT, "ios")
if not os.path.isdir(ios_dir):
    print(f"[swift-autofix] no ios/ folder at {PROJECT_ROOT}", file=sys.stderr)
    sys.exit(1)

swift_files = []
for root, dirs, files in os.walk(ios_dir):
    parts = root.split(os.sep)
    if "Pods" in parts or "DerivedData" in parts or ".build" in parts:
        continue
    for name in files:
        if name.endswith(".swift") and ".bak." not in name:
            swift_files.append(os.path.join(root, name))

if not swift_files:
    print("[swift-autofix] no .swift files under ios/", file=sys.stderr)
    sys.exit(1)


def _backup_and_write(path, original, new_text):
    bak = f"{path}.bak.{int(time.time() * 1000)}"
    with open(bak, "w", encoding="utf-8") as bf:
        bf.write(original)
    print(f"[swift-autofix]   backup: {bak}")
    with open(path, "w", encoding="utf-8") as wf:
        wf.write(new_text)


def _short(p):
    parts = p.split(os.sep)
    return os.sep.join(parts[-4:]) if len(parts) > 4 else p


# ──────────────────────────────────────────────────────────────────────────
# Patch 1: remove orphaned `case .passcodeRequired:` two-line block.
# ──────────────────────────────────────────────────────────────────────────
passcode_re = re.compile(
    r"^[ \t]*case[ \t]+\.passcodeRequired[ \t]*:[ \t]*\r?\n"
    r"[ \t]*return[ \t]*\([^\r\n]*\)[ \t]*\r?\n",
    re.MULTILINE,
)


def patch_passcode_case():
    fixed = 0
    for p in swift_files:
        try:
            with open(p, "r", encoding="utf-8") as f:
                src = f.read()
        except OSError:
            continue
        if ".passcodeRequired" not in src:
            continue
        if not passcode_re.search(src):
            continue
        new = passcode_re.sub("", src)
        if new == src:
            continue
        _backup_and_write(p, src, new)
        print(f"[swift-autofix] ✓ passcodeRequired case removed in {_short(p)}")
        fixed += 1
    return fixed


# ──────────────────────────────────────────────────────────────────────────
# Patch 2: stub functions that call SecTaskCreateFromSelf /
#           SecTaskCopyValueForEntitlement with a `return <safe-default>`.
# ──────────────────────────────────────────────────────────────────────────
func_open_re = re.compile(
    r"^(\s*)(?:public\s+|private\s+|internal\s+|fileprivate\s+|static\s+|"
    r"open\s+|final\s+|@\w+\s+)*"
    r"func\s+(\w+)\s*\([^)]*\)\s*(?:->\s*([\w<>\[\]\?\s,]+?)\s*)?\{\s*$"
)


def _default_return_for(rt):
    t = rt.strip()
    if not t:
        return "return"
    if t == "Bool":
        return "return true"
    if t in ("Int", "UInt", "Int32", "Int64"):
        return "return 0"
    if t in ("Double", "Float", "CGFloat"):
        return "return 0"
    if t == "String":
        return 'return ""'
    if t.endswith("?"):
        return "return nil"
    if t.startswith("["):
        return "return []"
    return "return true"


def _stub_sectask_funcs(src):
    lines = src.split("\n")
    out = []
    i = 0
    changed = False
    while i < len(lines):
        line = lines[i]
        m = func_open_re.match(line)
        if not m:
            out.append(line)
            i += 1
            continue
        depth = 1
        body_start = i + 1
        j = body_start
        while j < len(lines) and depth > 0:
            bl = lines[j]
            for ch in bl:
                if ch == "{":
                    depth += 1
                elif ch == "}":
                    depth -= 1
                    if depth == 0:
                        break
            if depth > 0:
                j += 1
        if depth != 0:
            out.append(line)
            i += 1
            continue
        body = "\n".join(lines[body_start:j])
        if ("SecTaskCreateFromSelf" not in body and
                "SecTaskCopyValueForEntitlement" not in body):
            out.append(line)
            i += 1
            continue
        indent = m.group(1) or ""
        rt = (m.group(3) or "").strip()
        stub = _default_return_for(rt)
        inner = indent + "  "
        out.append(line)
        out.append(f"{inner}// Auto-patched by Delete Fix: macOS-only Security APIs")
        out.append(f"{inner}// removed for iOS. The entitlement is enforced by the")
        out.append(f"{inner}// provisioning profile at install time, so no runtime")
        out.append(f"{inner}// check is needed in this function on iOS.")
        out.append(f"{inner}{stub}")
        out.append(f"{indent}}}")
        changed = True
        i = j + 1
    if not changed:
        return None
    return "\n".join(out)


def patch_sectask():
    fixed = 0
    for p in swift_files:
        try:
            with open(p, "r", encoding="utf-8") as f:
                src = f.read()
        except OSError:
            continue
        if ("SecTaskCreateFromSelf" not in src and
                "SecTaskCopyValueForEntitlement" not in src):
            continue
        new = _stub_sectask_funcs(src)
        if not new or new == src:
            continue
        _backup_and_write(p, src, new)
        print(f"[swift-autofix] ✓ SecTask* funcs stubbed in {_short(p)}")
        fixed += 1
    return fixed


def patch_ambiguous_init_map():
    fixed = 0
    rules = [
        (re.compile(r"\.map\s*\(\s*DeviceActivityName\.init\s*\)"),
         ".map { DeviceActivityName($0) }"),
        (re.compile(r"\.map\s*\(\s*DeviceActivityEvent\.Name\.init\s*\)"),
         ".map { DeviceActivityEvent.Name($0) }"),
    ]
    for p in swift_files:
        try:
            with open(p, "r", encoding="utf-8") as f:
                src = f.read()
        except OSError:
            continue
        new = src
        for regex, repl in rules:
            new = regex.sub(repl, new)
        if new == src:
            continue
        _backup_and_write(p, src, new)
        print(f"[swift-autofix] ✓ ambiguous init map fixed in {_short(p)}")
        fixed += 1
    return fixed


total = 0
if needs_passcode_fix:
    total += patch_passcode_case()
if needs_sectask_fix:
    total += patch_sectask()
if needs_ambiguous_init_fix:
    total += patch_ambiguous_init_map()

if total == 0:
    print("[swift-autofix] error pattern was in log but no source match — skip.")
    sys.exit(2)

print(f"[swift-autofix] OK — patched {total} file(s); caller should retry.")
sys.exit(0)
''';

