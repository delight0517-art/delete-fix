import 'dart:io';
import 'dart:math';

import 'failure_patterns.dart';

/// Auto-fix for the Swift `Cannot find 'X' in scope` compiler error caused by a
/// source file that **exists on disk but was never added to the Xcode target**
/// (its `project.pbxproj` is missing the `PBXFileReference` / `PBXBuildFile` /
/// group / Sources-build-phase entries). This is the classic "Target
/// Membership unchecked" / "new file not added to Runner" failure.
///
/// Real-world trigger (Isle): `Runner/IsleScreenTimeLabelsView.swift` defined
/// `IsleScreenTimeLabelsViewFactory` and sat next to `ScreenTimeBridge.swift`,
/// but it had no entry in `Runner.xcodeproj/project.pbxproj`, so
/// `ScreenTimeBridge.swift` failed with
/// `Cannot find 'IsleScreenTimeLabelsViewFactory' in scope`.
///
/// The previous self-heal layer only **printed a manual checklist** for this
/// case (open Xcode → tick Target Membership). This module turns it into an
/// actual deterministic repair.
///
/// ## Why this is safe to apply automatically
///   * It only acts when the symbol is genuinely undefined (`Cannot find …`).
///   * It only acts when a `.swift` file that **defines that symbol** exists on
///     disk **in the same directory** as the file that references it.
///   * It only acts when that defining file is **absent** from `project.pbxproj`
///     (so we can never create a duplicate membership).
///   * It anchors every insertion on the *referencing* file's existing
///     pbxproj lines, so the new file always lands in the **same target, same
///     group, same Sources build phase** — correct even in multi-target
///     projects (Runner + widget/DeviceActivity extensions).
///   * It backs up `project.pbxproj` to `<file>.bak.<timestamp>` first.
///
/// Like the sibling modules ([SwiftIosSdkApiPatches],
/// [XcodeInfoPlistCollisionFix]) this exposes two surfaces from one source of
/// truth: an in-process Dart [remediate] and an embedded [pythonAutofixSource]
/// heredoc'd into generated Terminal build scripts.
abstract final class SwiftTargetMembershipFix {
  SwiftTargetMembershipFix._();

  /// Log-text detector: a Swift `Cannot find 'X' in scope` failure that this
  /// module might be able to repair (the AppDelegate/bridge can't see a type).
  static bool matches(String logText) =>
      failureLogLooksLikeSwiftCannotFindInScope(logText);

  /// Runs the autofix in-process. [projectRoot] is the directory containing the
  /// Flutter/iOS project (the one with an `ios/` folder). [logText] is the
  /// failing build log; it is parsed to find the missing symbol(s) and the
  /// referencing `.swift` file path.
  ///
  /// Returns the number of files added to the target (0 when nothing matched,
  /// so the caller can fall back to the manual checklist / AI).
  static Future<int> remediate({
    required String projectRoot,
    required String logText,
    void Function(String)? log,
  }) async {
    final void Function(String) put = log ?? (_) {};

    if (!matches(logText)) {
      return 0;
    }

    final List<_ScopeError> errors = _parseScopeErrors(logText);
    if (errors.isEmpty) {
      put('▌ 누락 심볼/참조 파일을 로그에서 찾지 못했어요 — 건너뜁니다.');
      return 0;
    }

    final List<File> swiftFiles = _swiftFilesUnder(projectRoot);
    if (swiftFiles.isEmpty) return 0;

    final List<File> pbxprojs = _pbxprojsUnder(projectRoot);
    if (pbxprojs.isEmpty) {
      put('▌ project.pbxproj 를 찾지 못했어요: $projectRoot');
      return 0;
    }

    // De-dupe per defining file so two missing symbols in one file add it once.
    final Set<String> addedDefPaths = <String>{};
    int added = 0;

    for (final _ScopeError err in errors) {
      final File? defFile = _findDefiningSwiftFile(swiftFiles, err.symbol);
      if (defFile == null) {
        put("▌ '${err.symbol}' 정의 파일을 ios/ 아래에서 찾지 못했어요 — "
            '코드 오류일 수 있어 건드리지 않습니다.');
        continue;
      }
      if (addedDefPaths.contains(defFile.path)) continue;

      if (err.referencingPath == null) {
        put('▌ ${_baseName(defFile.path)} 를 참조하는 파일을 로그에서 못 찾아 건너뜁니다.');
        continue;
      }
      // Resolve the referencing file ON DISK (by basename) rather than trusting
      // the log's absolute directory — the log path prefix can differ from the
      // working tree (symlinks, relocated roots). Both files must be in the
      // same folder so the new pbxproj `<group>` path is just the basename.
      final String refBase = _baseName(err.referencingPath!);
      final File? refFile = _findByBaseNameInDir(
        swiftFiles,
        refBase,
        _dirOf(defFile.path),
      );
      if (refFile == null) {
        put('▌ $refBase 가 ${_baseName(defFile.path)} 와 다른 폴더라 자동 추가를 건너뜁니다.');
        continue;
      }

      final String defBase = _baseName(defFile.path);

      for (final File pbx in pbxprojs) {
        final String src = await pbx.readAsString();
        if (src.contains('/* $defBase */') || src.contains('path = $defBase;')) {
          // Already referenced — membership is a different problem; don't dupe.
          continue;
        }
        final String? next = _insertFileIntoTargetOf(
          pbxproj: src,
          newFileBase: defBase,
          anchorFileBase: refBase,
        );
        if (next == null || next == src) continue;

        final String bak =
            '${pbx.path}.bak.${DateTime.now().millisecondsSinceEpoch}';
        await File(bak).writeAsString(src);
        put('▌   백업: ${_short(bak)}');
        await pbx.writeAsString(next);
        put('▌ ✓ $defBase 를 ${_short(pbx.path)} 의 '
            '$refBase 와 동일한 타깃에 추가했어요 (Target Membership 복구).');
        addedDefPaths.add(defFile.path);
        added++;
        break;
      }
    }

    return added;
  }

  // ── pbxproj surgery ───────────────────────────────────────────────────────

  /// Adds [newFileBase] to the same target as [anchorFileBase] by inserting a
  /// `PBXFileReference`, a `PBXBuildFile`, a group child, and a Sources
  /// build-phase child — each anchored immediately after the corresponding
  /// line for [anchorFileBase]. Returns the new pbxproj text, or `null` if the
  /// anchor file's lines couldn't be located.
  static String? _insertFileIntoTargetOf({
    required String pbxproj,
    required String newFileBase,
    required String anchorFileBase,
  }) {
    // 1. Anchor's PBXFileReference line → its fileRef UUID.
    final RegExp refLineRe = RegExp(
      r'^(\s*)([0-9A-Fa-f]{24})\s*/\* ' +
          RegExp.escape(anchorFileBase) +
          r' \*/ = \{isa = PBXFileReference;.*\};\s*$',
      multiLine: true,
    );
    final RegExpMatch? refLine = refLineRe.firstMatch(pbxproj);
    if (refLine == null) return null;
    final String anchorRefUuid = refLine.group(2)!;

    // 2. Anchor's PBXBuildFile line → its build-file UUID (in a Sources phase).
    final RegExp buildLineRe = RegExp(
      r'^(\s*)([0-9A-Fa-f]{24})\s*/\* ' +
          RegExp.escape(anchorFileBase) +
          r' in Sources \*/ = \{isa = PBXBuildFile; fileRef = ' +
          anchorRefUuid +
          r'\b.*\};\s*$',
      multiLine: true,
    );
    final RegExpMatch? buildLine = buildLineRe.firstMatch(pbxproj);
    if (buildLine == null) return null;
    final String anchorBuildUuid = buildLine.group(2)!;

    // 3. Group child line that lists the anchor's fileRef UUID.
    final RegExp groupChildRe = RegExp(
      r'^(\s*)' + anchorRefUuid + r'\s*/\* ' +
          RegExp.escape(anchorFileBase) +
          r' \*/,\s*$',
      multiLine: true,
    );
    final RegExpMatch? groupChild = groupChildRe.firstMatch(pbxproj);
    if (groupChild == null) return null;

    // 4. Sources-phase child line that lists the anchor's build-file UUID.
    final RegExp phaseChildRe = RegExp(
      r'^(\s*)' + anchorBuildUuid + r'\s*/\* ' +
          RegExp.escape(anchorFileBase) +
          r' in Sources \*/,\s*$',
      multiLine: true,
    );
    final RegExpMatch? phaseChild = phaseChildRe.firstMatch(pbxproj);
    if (phaseChild == null) return null;

    // Fresh UUIDs, guaranteed unique within this file.
    final String newRefUuid = _freshUuid(pbxproj);
    final String newBuildUuid = _freshUuid(pbxproj, also: newRefUuid);

    final String refIndent = refLine.group(1)!;
    final String buildIndent = buildLine.group(1)!;
    final String groupIndent = groupChild.group(1)!;
    final String phaseIndent = phaseChild.group(1)!;

    final String newRefDef = '$refIndent$newRefUuid /* $newFileBase */ = '
        '{isa = PBXFileReference; fileEncoding = 4; '
        'lastKnownFileType = sourcecode.swift; path = $newFileBase; '
        'sourceTree = "<group>"; };';
    final String newBuildDef = '$buildIndent$newBuildUuid '
        '/* $newFileBase in Sources */ = {isa = PBXBuildFile; '
        'fileRef = $newRefUuid /* $newFileBase */; };';
    final String newGroupChild =
        '$groupIndent$newRefUuid /* $newFileBase */,';
    final String newPhaseChild =
        '$phaseIndent$newBuildUuid /* $newFileBase in Sources */,';

    String out = pbxproj;
    out = _insertAfter(out, refLine.group(0)!, newRefDef);
    out = _insertAfter(out, buildLine.group(0)!, newBuildDef);
    out = _insertAfter(out, groupChild.group(0)!, newGroupChild);
    out = _insertAfter(out, phaseChild.group(0)!, newPhaseChild);
    return out;
  }

  /// Inserts [addition] on its own line immediately after the first occurrence
  /// of [anchorLine] (which is a full line without its trailing newline).
  static String _insertAfter(String text, String anchorLine, String addition) {
    final int idx = text.indexOf(anchorLine);
    if (idx < 0) return text;
    final int end = idx + anchorLine.length;
    return '${text.substring(0, end)}\n$addition${text.substring(end)}';
  }

  static final Random _rng = Random.secure();

  /// A 24-char uppercase-hex Xcode-style identifier not already present in
  /// [pbxproj] (and not equal to [also]).
  static String _freshUuid(String pbxproj, {String? also}) {
    while (true) {
      final StringBuffer b = StringBuffer();
      for (int i = 0; i < 24; i++) {
        b.write(_rng.nextInt(16).toRadixString(16).toUpperCase());
      }
      final String id = b.toString();
      if (id == also) continue;
      if (pbxproj.contains(id)) continue;
      return id;
    }
  }

  // ── log parsing ───────────────────────────────────────────────────────────

  /// Pairs each `Cannot find 'X' in scope` with the nearest `*.swift:line:col`
  /// path that follows it (the file that references the missing symbol).
  static List<_ScopeError> _parseScopeErrors(String logText) {
    final List<String> lines = logText.split('\n');
    final RegExp symRe = RegExp(r"Cannot find '(\w+)' in scope");
    final RegExp pathRe = RegExp(r'(/.*?\.swift):\d+:\d+');

    final List<_ScopeError> out = <_ScopeError>[];
    for (int i = 0; i < lines.length; i++) {
      final RegExpMatch? sm = symRe.firstMatch(lines[i]);
      if (sm == null) continue;
      final String symbol = sm.group(1)!;

      // The path is usually on the same line or one of the next few lines.
      String? path;
      for (int j = i; j < lines.length && j <= i + 3; j++) {
        final RegExpMatch? pm = pathRe.firstMatch(lines[j]);
        if (pm != null) {
          path = pm.group(1);
          break;
        }
      }
      out.add(_ScopeError(symbol: symbol, referencingPath: path));
    }
    return out;
  }

  /// First `.swift` file under ios/ that declares [symbol] as a top-level type,
  /// function, or stored property.
  static File? _findDefiningSwiftFile(List<File> swiftFiles, String symbol) {
    final String sym = RegExp.escape(symbol);
    // Adjacent string literals (no `+`) so the trailing `\b` keeps its raw form.
    final RegExp defRe = RegExp(
      r'(?:^|\n)\s*(?:public\s+|private\s+|internal\s+|fileprivate\s+|'
      r'open\s+|final\s+|@\w+\s+|@objc(?:\([^)]*\))?\s+)*'
      r'(?:class|struct|enum|protocol|extension|actor|typealias|func)\s+'
      '$sym'
      r'\b',
    );
    final RegExp varRe = RegExp(
      r'(?:^|\n)\s*(?:public\s+|private\s+|internal\s+|fileprivate\s+|'
      r'open\s+|final\s+|static\s+|@\w+\s+)*'
      r'(?:let|var)\s+'
      '$sym'
      r'\b',
    );
    for (final File f in swiftFiles) {
      final String src = f.readAsStringSync();
      if (!src.contains(symbol)) continue;
      if (defRe.hasMatch(src) || varRe.hasMatch(src)) return f;
    }
    return null;
  }

  // ── shared fs helpers (mirrors SwiftIosSdkApiPatches) ─────────────────────

  static List<File> _swiftFilesUnder(String projectRoot) {
    final Directory iosDir = Directory('$projectRoot/ios');
    if (!iosDir.existsSync()) return <File>[];
    final List<File> result = <File>[];
    for (final FileSystemEntity e
        in iosDir.listSync(recursive: true, followLinks: false)) {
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

  static List<File> _pbxprojsUnder(String projectRoot) {
    final Directory iosDir = Directory('$projectRoot/ios');
    if (!iosDir.existsSync()) return <File>[];
    final List<File> result = <File>[];
    for (final FileSystemEntity e
        in iosDir.listSync(recursive: true, followLinks: false)) {
      if (e is File && e.path.endsWith('.xcodeproj/project.pbxproj')) {
        if (e.path.contains('/Pods/')) continue;
        result.add(e);
      }
    }
    return result;
  }

  /// The file in [files] whose basename is [base] **and** which lives in
  /// directory [dir]; falls back to any basename match if none share [dir].
  static File? _findByBaseNameInDir(List<File> files, String base, String dir) {
    File? anyMatch;
    for (final File f in files) {
      if (_baseName(f.path) != base) continue;
      anyMatch ??= f;
      if (_dirOf(f.path) == dir) return f;
    }
    // A basename match outside `dir` means different folder → not eligible.
    return (anyMatch != null && _dirOf(anyMatch.path) == dir) ? anyMatch : null;
  }

  static String _dirOf(String path) {
    final int i = path.lastIndexOf('/');
    return i < 0 ? '' : path.substring(0, i);
  }

  static String _baseName(String path) {
    final int i = path.lastIndexOf('/');
    return i < 0 ? path : path.substring(i + 1);
  }

  static String _short(String absolutePath) {
    final List<String> parts = absolutePath.split('/');
    if (parts.length <= 4) return absolutePath;
    return '…/${parts.sublist(parts.length - 4).join('/')}';
  }

  // ── Python mirror (embedded in Terminal build scripts) ────────────────────

  /// Self-contained Python 3 implementation of [remediate], emitted as a
  /// heredoc into generated Terminal build scripts so the same self-heal works
  /// when builds run outside the Delete Fix GUI.
  ///
  /// Usage: `python3 this.py <project_root> <log_path>`
  /// Exit codes (match the sibling autofixes):
  ///   * 0 — at least one file was added to a target (caller should retry)
  ///   * 2 — no matching/repairable pattern in log (caller should NOT retry)
  ///   * 1 — unexpected error
  static const String pythonAutofixSource = _pythonAutofixSource;
}

class _ScopeError {
  const _ScopeError({required this.symbol, required this.referencingPath});
  final String symbol;
  final String? referencingPath;
}

const String _pythonAutofixSource = r'''
"""Delete Fix · Swift "Cannot find 'X' in scope" target-membership auto-fix.

A `.swift` file that exists on disk but was never added to its Xcode target
(no PBXFileReference / PBXBuildFile / group / Sources entry in project.pbxproj)
makes every file that uses its types fail with `Cannot find 'X' in scope`.

This script:
  1. Confirms the log is a Swift `Cannot find 'X' in scope` failure.
  2. For each missing symbol, finds the .swift file under ios/ that DEFINES it.
  3. Requires that file to sit in the SAME folder as the file that references
     it (so the relative `<group>` path is just the basename), and to be
     ABSENT from project.pbxproj (never duplicates an existing membership).
  4. Inserts PBXFileReference + PBXBuildFile + group child + Sources-phase
     child, each anchored on the referencing file's existing lines, so the new
     file joins the SAME target / group / Sources phase. Backs up the pbxproj.

Usage: python3 this_script.py <project_root> <log_path>
Exit codes:
  0  → at least one file added to a target (caller should retry the build)
  2  → log did not match / nothing repairable (caller should NOT retry)
  1  → unexpected error while patching
"""
import os, re, sys, time, secrets

if len(sys.argv) < 3:
    print("usage: <project_root> <log_path>", file=sys.stderr); sys.exit(1)
PROJECT_ROOT, LOG_PATH = sys.argv[1], sys.argv[2]

try:
    with open(LOG_PATH, "r", encoding="utf-8", errors="replace") as f:
        log = f.read()
except OSError as e:
    print(f"[swift-target-autofix] cannot read log: {e}", file=sys.stderr)
    sys.exit(1)

if ("Cannot find" not in log) or ("in scope" not in log):
    print("[swift-target-autofix] no 'Cannot find ... in scope' pattern; skip.")
    sys.exit(2)


def _short(p):
    parts = p.split(os.sep)
    return os.sep.join(parts[-4:]) if len(parts) > 4 else p


# ── parse (symbol, referencing .swift path) pairs ──────────────────────────
sym_re = re.compile(r"Cannot find '(\w+)' in scope")
path_re = re.compile(r"(/.*?\.swift):\d+:\d+")
log_lines = log.split("\n")
scope_errors = []  # list of (symbol, referencing_path_or_None)
for i, line in enumerate(log_lines):
    m = sym_re.search(line)
    if not m:
        continue
    sym = m.group(1)
    ref_path = None
    for j in range(i, min(i + 4, len(log_lines))):
        pm = path_re.search(log_lines[j])
        if pm:
            ref_path = pm.group(1)
            break
    scope_errors.append((sym, ref_path))

if not scope_errors:
    print("[swift-target-autofix] no missing symbols parsed; skip.")
    sys.exit(2)

# ── gather .swift sources + pbxprojs under ios/ ────────────────────────────
ios_dir = os.path.join(PROJECT_ROOT, "ios")
if not os.path.isdir(ios_dir):
    print(f"[swift-target-autofix] no ios/ folder at {PROJECT_ROOT}",
          file=sys.stderr)
    sys.exit(1)

swift_files, pbxprojs = [], []
for root, dirs, files in os.walk(ios_dir):
    parts = root.split(os.sep)
    if "Pods" in parts or "DerivedData" in parts or ".build" in parts:
        continue
    for name in files:
        full = os.path.join(root, name)
        if name.endswith(".swift") and ".bak." not in name:
            swift_files.append(full)
    if root.endswith(".xcodeproj"):
        pj = os.path.join(root, "project.pbxproj")
        if os.path.isfile(pj):
            pbxprojs.append(pj)

if not swift_files or not pbxprojs:
    print("[swift-target-autofix] no .swift files or pbxproj under ios/; skip.")
    sys.exit(2)


def find_defining_file(symbol):
    def_re = re.compile(
        r"(?:^|\n)\s*(?:public\s+|private\s+|internal\s+|fileprivate\s+|"
        r"open\s+|final\s+|@\w+\s+|@objc(?:\([^)]*\))?\s+)*"
        r"(?:class|struct|enum|protocol|extension|actor|typealias|func)\s+"
        + re.escape(symbol) + r"\b")
    var_re = re.compile(
        r"(?:^|\n)\s*(?:public\s+|private\s+|internal\s+|fileprivate\s+|"
        r"open\s+|final\s+|static\s+|@\w+\s+)*"
        r"(?:let|var)\s+" + re.escape(symbol) + r"\b")
    for p in swift_files:
        try:
            with open(p, "r", encoding="utf-8", errors="replace") as f:
                src = f.read()
        except OSError:
            continue
        if symbol not in src:
            continue
        if def_re.search(src) or var_re.search(src):
            return p
    return None


def fresh_uuid(text, also=None):
    while True:
        u = secrets.token_hex(12).upper()
        if u != also and u not in text:
            return u


def insert_after(text, anchor_line, addition):
    idx = text.find(anchor_line)
    if idx < 0:
        return text
    end = idx + len(anchor_line)
    return text[:end] + "\n" + addition + text[end:]


def add_file_to_target_of(pbx_text, new_base, anchor_base):
    """Insert new_base into the same target as anchor_base. Returns new text or
    None if the anchor's four lines could not all be located."""
    ab = re.escape(anchor_base)
    ref_re = re.compile(
        r"^(\s*)([0-9A-Fa-f]{24})\s*/\* " + ab +
        r" \*/ = \{isa = PBXFileReference;.*\};\s*$", re.MULTILINE)
    rm = ref_re.search(pbx_text)
    if not rm:
        return None
    anchor_ref = rm.group(2)

    build_re = re.compile(
        r"^(\s*)([0-9A-Fa-f]{24})\s*/\* " + ab +
        r" in Sources \*/ = \{isa = PBXBuildFile; fileRef = " + anchor_ref +
        r"\b.*\};\s*$", re.MULTILINE)
    bm = build_re.search(pbx_text)
    if not bm:
        return None
    anchor_build = bm.group(2)

    group_re = re.compile(
        r"^(\s*)" + anchor_ref + r"\s*/\* " + ab + r" \*/,\s*$", re.MULTILINE)
    gm = group_re.search(pbx_text)
    if not gm:
        return None

    phase_re = re.compile(
        r"^(\s*)" + anchor_build + r"\s*/\* " + ab +
        r" in Sources \*/,\s*$", re.MULTILINE)
    pm = phase_re.search(pbx_text)
    if not pm:
        return None

    new_ref = fresh_uuid(pbx_text)
    new_build = fresh_uuid(pbx_text, also=new_ref)

    new_ref_def = (rm.group(1) + new_ref + " /* " + new_base + " */ = "
                   "{isa = PBXFileReference; fileEncoding = 4; "
                   "lastKnownFileType = sourcecode.swift; path = " + new_base +
                   "; sourceTree = \"<group>\"; };")
    new_build_def = (bm.group(1) + new_build + " /* " + new_base +
                     " in Sources */ = {isa = PBXBuildFile; fileRef = " +
                     new_ref + " /* " + new_base + " */; };")
    new_group_child = gm.group(1) + new_ref + " /* " + new_base + " */,"
    new_phase_child = (pm.group(1) + new_build + " /* " + new_base +
                       " in Sources */,")

    out = pbx_text
    out = insert_after(out, rm.group(0), new_ref_def)
    out = insert_after(out, bm.group(0), new_build_def)
    out = insert_after(out, gm.group(0), new_group_child)
    out = insert_after(out, pm.group(0), new_phase_child)
    return out


added = 0
done_defs = set()
for sym, ref_path in scope_errors:
    def_path = find_defining_file(sym)
    if not def_path:
        print(f"[swift-target-autofix] '{sym}' has no definition under ios/ — "
              "likely a real code error; not touching.")
        continue
    if def_path in done_defs:
        continue
    if not ref_path:
        print(f"[swift-target-autofix] no referencing file for '{sym}'; skip.")
        continue

    # Resolve the referencing file ON DISK by basename (the log's absolute path
    # prefix may differ from the working tree). It must live in the same folder
    # as the defining file so the new pbxproj `<group>` path is just a basename.
    ref_base = os.path.basename(ref_path)
    def_dir = os.path.dirname(def_path)
    ref_on_disk = None
    for sf in swift_files:
        if os.path.basename(sf) == ref_base and os.path.dirname(sf) == def_dir:
            ref_on_disk = sf
            break
    if not ref_on_disk:
        print(f"[swift-target-autofix] {os.path.basename(def_path)} is not in "
              "the same folder as its user; skipping (manual add needed).")
        continue

    def_base = os.path.basename(def_path)

    for pj in pbxprojs:
        try:
            with open(pj, "r", encoding="utf-8") as f:
                text = f.read()
        except OSError:
            continue
        if ("/* " + def_base + " */") in text or ("path = " + def_base + ";") in text:
            # Already referenced somewhere — don't risk a duplicate membership.
            continue
        new_text = add_file_to_target_of(text, def_base, ref_base)
        if not new_text or new_text == text:
            continue
        bak = f"{pj}.bak.{int(time.time() * 1000)}"
        with open(bak, "w", encoding="utf-8") as bf:
            bf.write(text)
        print(f"[swift-target-autofix]   backup: {bak}")
        with open(pj, "w", encoding="utf-8") as wf:
            wf.write(new_text)
        print(f"[swift-target-autofix] ✓ added {def_base} to the target of "
              f"{ref_base} in {_short(pj)} (Target Membership restored)")
        done_defs.add(def_path)
        added += 1
        break

if added == 0:
    print("[swift-target-autofix] nothing safely repairable in this log; skip.")
    sys.exit(2)

print(f"[swift-target-autofix] OK — added {added} file(s) to target; retry.")
sys.exit(0)
''';
