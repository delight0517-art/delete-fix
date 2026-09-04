import 'dart:io';

import 'failure_patterns.dart';

/// Auto-fix for the "Multiple commands produce …/Info.plist" xcodebuild error
/// that occurs in Xcode 16 file-system-synchronized projects when the synced
/// folder includes an `Info.plist` *and* the target has
/// `GENERATE_INFOPLIST_FILE = YES`. Both phases produce the same output and
/// the build fails.
///
/// The fix: insert (or reuse) a `PBXFileSystemSynchronizedBuildFileExceptionSet`
/// excluding `Info.plist` for the affected target, and wire it into the
/// matching `PBXFileSystemSynchronizedRootGroup`'s `exceptions` list.
///
/// This module is the **single source of truth** for the patch logic. It
/// exposes two surfaces:
///
///   * [XcodeInfoPlistCollisionFix.remediate] — runs in-process from Dart
///     (used by [BuildAutoFixRegistry] for in-app job failures).
///   * [XcodeInfoPlistCollisionFix.pythonAutofixSource] — the same algorithm,
///     emitted as a self-contained Python source string. Embedded as a
///     heredoc into generated `mac_build_*.sh` scripts so terminal-launched
///     builds can self-repair without the Delete Fix app being running.
///
/// Both paths read the failing build log to extract `(target, source-Info.plist
/// path)` pairs, so the fix is generic across projects — no hard-coded UUIDs.
abstract final class XcodeInfoPlistCollisionFix {
  XcodeInfoPlistCollisionFix._();

  /// Public log-text detector. Thin wrapper so callers don't have to import
  /// `failure_patterns.dart` separately.
  static bool matches(String logText) =>
      failureLogLooksLikeDuplicateInfoPlistOutputs(logText);

  /// Runs the autofix in-process. [projectRoot] is the directory containing
  /// the `.xcodeproj` (or a parent directory — the function walks down to
  /// find candidates). [logText] is the failing build's log; it's parsed to
  /// figure out which targets need patching.
  ///
  /// Returns a result describing what happened. Idempotent: if the project
  /// is already patched, returns [XcodeInfoPlistFixOutcome.alreadyApplied].
  static Future<XcodeInfoPlistFixResult> remediate({
    required String projectRoot,
    required String logText,
    void Function(String)? log,
  }) async {
    final void Function(String) put = log ?? ((_) {});

    final List<_Collision> collisions = _parseCollisions(logText);
    if (collisions.isEmpty) {
      put('▌ Info.plist 충돌을 로그에서 찾지 못했어요 — 건너뜁니다.');
      return XcodeInfoPlistFixResult(
        outcome: XcodeInfoPlistFixOutcome.noMatch,
        patchedFiles: const <String>[],
      );
    }

    final List<File> pbxprojs = await _findPbxprojs(projectRoot);
    if (pbxprojs.isEmpty) {
      put('▌ project.pbxproj 를 찾지 못했어요: $projectRoot');
      return XcodeInfoPlistFixResult(
        outcome: XcodeInfoPlistFixOutcome.error,
        patchedFiles: const <String>[],
        errorMessage: 'no_pbxproj_under:$projectRoot',
      );
    }

    final List<String> patched = <String>[];
    bool anyAlreadyApplied = false;
    for (final _Collision c in collisions) {
      put('▌ → 타깃 「${c.targetName}」 · Info.plist 충돌 패치 중…');
      for (final File pbxproj in pbxprojs) {
        final _PatchResult r = await _patchOne(
          pbxproj: pbxproj,
          targetName: c.targetName,
          folderHint: c.synchronizedFolderName,
          log: put,
        );
        if (r == _PatchResult.patched) {
          patched.add(pbxproj.path);
          put('▌ ✓ 패치: ${pbxproj.path}');
        } else if (r == _PatchResult.alreadyApplied) {
          anyAlreadyApplied = true;
          put('▌ ✓ 이미 패치돼 있음: ${pbxproj.path}');
        }
      }
    }

    if (patched.isEmpty) {
      return XcodeInfoPlistFixResult(
        outcome: anyAlreadyApplied
            ? XcodeInfoPlistFixOutcome.alreadyApplied
            : XcodeInfoPlistFixOutcome.noMatch,
        patchedFiles: const <String>[],
      );
    }
    return XcodeInfoPlistFixResult(
      outcome: XcodeInfoPlistFixOutcome.patched,
      patchedFiles: patched,
    );
  }

  /// Self-contained Python 3 source implementing the same algorithm as
  /// [remediate]. Designed to be embedded inside a bash heredoc:
  ///
  /// ```bash
  /// python3 - "$PROJECT_ROOT" "$LOG_PATH" <<'PYEOF'
  /// <pythonAutofixSource>
  /// PYEOF
  /// ```
  ///
  /// Exit codes:
  ///   * 0 — at least one pbxproj was patched (or was already correct);
  ///         caller should retry the build.
  ///   * 2 — log did not match the Info.plist collision pattern; nothing to do.
  ///   * 1 — unexpected error while patching.
  ///
  /// IMPORTANT: when emitting into a heredoc, use `<<'PYEOF'` (quoted) so
  /// bash does *not* expand `$`-references inside this source.
  static const String pythonAutofixSource = _pythonAutofixSource;
}

enum XcodeInfoPlistFixOutcome { patched, alreadyApplied, noMatch, error }

class XcodeInfoPlistFixResult {
  const XcodeInfoPlistFixResult({
    required this.outcome,
    required this.patchedFiles,
    this.errorMessage,
  });

  final XcodeInfoPlistFixOutcome outcome;
  final List<String> patchedFiles;
  final String? errorMessage;

  /// True when the caller should retry the build (either because we patched
  /// something or the project was already correct and the failure was a
  /// stale-build-graph artifact).
  bool get shouldRetry =>
      outcome == XcodeInfoPlistFixOutcome.patched ||
      outcome == XcodeInfoPlistFixOutcome.alreadyApplied;
}

class _Collision {
  const _Collision({
    required this.targetName,
    required this.synchronizedFolderName,
  });
  final String targetName;
  final String synchronizedFolderName;
}

/// Parses the xcodebuild log for "Multiple commands produce … Info.plist"
/// blocks and returns one entry per affected target. The block looks like:
///
///   error: Multiple commands produce '.../Veli.app/Info.plist'
///       note: Target 'Veli' (project 'Veli') has copy command from
///           '.../Veli/Veli/Info.plist' to '.../Veli.app/Info.plist'
///
/// We extract `Target 'Veli'` and the source folder name (the directory of the
/// source path, e.g. `Veli`) since that's what matches the
/// PBXFileSystemSynchronizedRootGroup's `path` field.
List<_Collision> _parseCollisions(String logText) {
  final RegExp errorRe = RegExp(
    r"error: Multiple commands produce '([^']*Info\.plist)'",
  );
  final RegExp noteRe = RegExp(
    r"note: Target '([^']+)'[^\n]*has copy command from '([^']+)'",
  );
  final List<String> lines = logText.split('\n');
  final List<_Collision> out = <_Collision>[];
  final Set<String> seenTargets = <String>{};
  for (int i = 0; i < lines.length; i++) {
    if (!errorRe.hasMatch(lines[i])) continue;
    for (int j = i + 1; j < lines.length && j < i + 8; j++) {
      final RegExpMatch? m = noteRe.firstMatch(lines[j]);
      if (m == null) continue;
      final String target = m.group(1)!;
      final String srcPath = m.group(2)!;
      if (!seenTargets.add(target)) continue;
      // srcPath like '.../Veli/Veli/Info.plist' → folder name = 'Veli'.
      final List<String> parts = srcPath.split('/');
      final String folder = parts.length >= 2 ? parts[parts.length - 2] : '';
      out.add(_Collision(
        targetName: target,
        synchronizedFolderName: folder,
      ));
    }
  }
  return out;
}

Future<List<File>> _findPbxprojs(String root) async {
  final List<File> out = <File>[];
  final Directory d = Directory(root);
  if (!await d.exists()) return out;
  await for (final FileSystemEntity ent
      in d.list(recursive: true, followLinks: false)) {
    if (ent is! File) continue;
    if (!ent.path.endsWith('.xcodeproj/project.pbxproj')) continue;
    // Skip Pods and DerivedData copies.
    if (ent.path.contains('/Pods/')) continue;
    if (ent.path.contains('/DerivedData')) continue;
    if (ent.path.contains('/build/')) continue;
    out.add(ent);
  }
  return out;
}

enum _PatchResult { patched, alreadyApplied, notApplicable }

/// Reads pbxproj, finds the matching target + sync group, and applies the
/// exception-set patch. Backs up the original to `*.bak.<timestamp>` on
/// first modification.
Future<_PatchResult> _patchOne({
  required File pbxproj,
  required String targetName,
  required String folderHint,
  required void Function(String) log,
}) async {
  String src = await pbxproj.readAsString();

  // 1) Find the PBXNativeTarget by name. Each target block starts:
  //    <UUID> /* <name> */ = {
  //        isa = PBXNativeTarget;
  //        ...
  //        fileSystemSynchronizedGroups = (
  //            <GROUP_UUID> /* <folder> */,
  //        );
  final RegExp targetRe = RegExp(
    r'([0-9A-F]{24}) /\* ' +
        RegExp.escape(targetName) +
        r' \*/ = \{\s*isa = PBXNativeTarget;[\s\S]*?\n\t\t\};',
    multiLine: true,
  );
  final RegExpMatch? targetMatch = targetRe.firstMatch(src);
  if (targetMatch == null) {
    log('▌ ⚠ PBXNativeTarget 「$targetName」 못 찾음: ${pbxproj.path}');
    return _PatchResult.notApplicable;
  }
  final String targetId = targetMatch.group(1)!;
  final String targetBlock = targetMatch.group(0)!;

  // 2) From the target block, find fileSystemSynchronizedGroups → first group ID
  //    matching folderHint (or just the first if hint is empty).
  final RegExp syncListRe = RegExp(
    r'fileSystemSynchronizedGroups = \(\s*([\s\S]*?)\s*\);',
  );
  final RegExpMatch? listMatch = syncListRe.firstMatch(targetBlock);
  if (listMatch == null) {
    log('▌ ⚠ 타깃 「$targetName」 에 fileSystemSynchronizedGroups 없음 — 건너뜀');
    return _PatchResult.notApplicable;
  }
  final RegExp listEntryRe = RegExp(
    r'([0-9A-F]{24}) /\* ([^*]+?) \*/',
  );
  String? groupId;
  for (final RegExpMatch m in listEntryRe.allMatches(listMatch.group(1)!)) {
    final String name = m.group(2)!.trim();
    if (folderHint.isEmpty || name == folderHint) {
      groupId = m.group(1);
      break;
    }
  }
  if (groupId == null) {
    log('▌ ⚠ 타깃 「$targetName」 에 「$folderHint」 sync group 없음');
    return _PatchResult.notApplicable;
  }

  // 3) Locate the PBXFileSystemSynchronizedRootGroup definition for groupId.
  final RegExp groupBlockRe = RegExp(
    RegExp.escape(groupId) +
        r' /\* [^*]+? \*/ = \{\s*isa = PBXFileSystemSynchronizedRootGroup;([\s\S]*?)\n\t\t\};',
  );
  final RegExpMatch? groupMatch = groupBlockRe.firstMatch(src);
  if (groupMatch == null) {
    log('▌ ⚠ PBXFileSystemSynchronizedRootGroup($groupId) 본체 못 찾음');
    return _PatchResult.notApplicable;
  }
  final String groupBody = groupMatch.group(1)!;

  // 4) If the group already references an exception set that excludes
  //    Info.plist for this target, we're already patched.
  final RegExp excListRe = RegExp(
    r'exceptions = \(\s*([\s\S]*?)\s*\);',
  );
  final RegExpMatch? excListMatch = excListRe.firstMatch(groupBody);
  if (excListMatch != null) {
    final String excListBody = excListMatch.group(1)!;
    for (final RegExpMatch m in listEntryRe.allMatches(excListBody)) {
      final String excId = m.group(1)!;
      // Check the referenced exception set's body for this target + Info.plist.
      final RegExp excDefRe = RegExp(
        RegExp.escape(excId) +
            r' /\*[^*]*\*/ = \{\s*isa = PBXFileSystemSynchronizedBuildFileExceptionSet;([\s\S]*?)\};',
      );
      final RegExpMatch? def = excDefRe.firstMatch(src);
      if (def == null) continue;
      final String body = def.group(1)!;
      final bool excludesInfoPlist = RegExp(
        r'membershipExceptions = \([\s\S]*?Info\.plist[\s\S]*?\);',
      ).hasMatch(body);
      final bool forThisTarget = body.contains('target = $targetId');
      if (excludesInfoPlist && forThisTarget) {
        return _PatchResult.alreadyApplied;
      }
    }
  }

  // 5) Generate a fresh UUID and synthesize both blocks.
  final String newExcId = _generateUuid(src);

  final String newExcBlock = '\t\t$newExcId /* Exceptions for "$folderHint" '
      'folder in "$targetName" target */ = {\n'
      '\t\t\tisa = PBXFileSystemSynchronizedBuildFileExceptionSet;\n'
      '\t\t\tmembershipExceptions = (\n'
      '\t\t\t\tInfo.plist,\n'
      '\t\t\t);\n'
      '\t\t\ttarget = $targetId /* $targetName */;\n'
      '\t\t};\n';

  // 5a) Insert exception block — into existing section if present, else create.
  final RegExp sectionRe = RegExp(
    r'(/\* Begin PBXFileSystemSynchronizedBuildFileExceptionSet section \*/\n)'
    r'([\s\S]*?)'
    r'(/\* End PBXFileSystemSynchronizedBuildFileExceptionSet section \*/)',
  );
  if (sectionRe.hasMatch(src)) {
    src = src.replaceFirstMapped(sectionRe, (Match m) {
      return '${m.group(1)}${m.group(2)}$newExcBlock${m.group(3)}';
    });
  } else {
    // No section yet — insert one right before the RootGroup section.
    final String section =
        '\n/* Begin PBXFileSystemSynchronizedBuildFileExceptionSet section */\n'
        '$newExcBlock'
        '/* End PBXFileSystemSynchronizedBuildFileExceptionSet section */\n';
    final RegExp rootGroupSec = RegExp(
      r'/\* Begin PBXFileSystemSynchronizedRootGroup section \*/',
    );
    if (rootGroupSec.hasMatch(src)) {
      src = src.replaceFirstMapped(
        rootGroupSec,
        (Match m) => '$section\n${m.group(0)}',
      );
    } else {
      log('▌ ⚠ pbxproj 구조가 예상과 달라요 — 패치 중단');
      return _PatchResult.notApplicable;
    }
  }

  // 5b) Add or extend the group's `exceptions = (...)` list.
  if (excListMatch == null) {
    // Insert a new exceptions block at the start of the group body.
    src = src.replaceFirstMapped(
      RegExp(
        RegExp.escape(groupId) +
            r' /\* [^*]+? \*/ = \{\n\t\t\tisa = PBXFileSystemSynchronizedRootGroup;\n',
      ),
      (Match m) =>
          '${m.group(0)}'
          '\t\t\texceptions = (\n'
          '\t\t\t\t$newExcId /* Exceptions for "$folderHint" '
          'folder in "$targetName" target */,\n'
          '\t\t\t);\n',
    );
  } else {
    // Extend the existing exceptions list.
    src = src.replaceFirst(
      excListMatch.group(0)!,
      'exceptions = (\n'
      '\t\t\t\t$newExcId /* Exceptions for "$folderHint" '
      'folder in "$targetName" target */,\n'
      '\t\t\t\t${excListMatch.group(1)!.trim()}\n'
      '\t\t\t);',
    );
  }

  // 6) Back up + write.
  final String backup =
      '${pbxproj.path}.bak.${DateTime.now().millisecondsSinceEpoch}';
  await pbxproj.copy(backup);
  await pbxproj.writeAsString(src);
  return _PatchResult.patched;
}

/// Generates a 24-hex-char UUID not already present in [src]. Xcode IDs are
/// arbitrary 24-hex strings; uniqueness within the file is all that matters.
String _generateUuid(String src) {
  final int seed = DateTime.now().microsecondsSinceEpoch;
  for (int i = 0; i < 64; i++) {
    final int v = seed + i;
    final String hex =
        v.toRadixString(16).toUpperCase().padLeft(12, '0').substring(0, 12);
    // 24 chars: high half from PID/time, low half from counter.
    final String id =
        ('DEFEC8'.padRight(12, '0') + hex).substring(0, 24);
    if (!src.contains(id)) return id;
  }
  // Should never happen.
  return 'DEFEC8DEFEC8DEFEC8DEFEC8';
}

// ---------------------------------------------------------------------------
// Python source — kept at the bottom of the file so it doesn't dominate the
// Dart-side reading. Mirrors the algorithm above. Hand-written for clarity;
// changes to the Dart algorithm should be mirrored here.
// ---------------------------------------------------------------------------

const String _pythonAutofixSource = r'''
"""Delete Fix · Xcode Info.plist collision auto-fix.

Reads a failing xcodebuild log, finds the target(s) hit by the "Multiple
commands produce …/Info.plist" error caused by Xcode 16 file-system-
synchronized groups, and patches the affected project.pbxproj file(s) so
the Info.plist is excluded from the synced group.

Usage: python3 this_script.py <project_root> <log_path>
Exits 0 = patched or already correct (caller may retry build), 2 = no
match in log, 1 = error.
"""
import os, re, sys, time, glob

if len(sys.argv) < 3:
    print("usage: <project_root> <log_path>", file=sys.stderr); sys.exit(1)
PROJECT_ROOT, LOG_PATH = sys.argv[1], sys.argv[2]

try:
    with open(LOG_PATH, "r", encoding="utf-8", errors="replace") as f:
        log = f.read()
except OSError as e:
    print(f"[autofix] cannot read log: {e}", file=sys.stderr); sys.exit(1)

err_re = re.compile(r"error: Multiple commands produce '([^']*Info\.plist)'")
note_re = re.compile(r"note: Target '([^']+)'[^\n]*has copy command from '([^']+)'")

collisions = []
seen = set()
lines = log.splitlines()
for i, ln in enumerate(lines):
    if not err_re.search(ln):
        continue
    for j in range(i + 1, min(i + 8, len(lines))):
        m = note_re.search(lines[j])
        if not m:
            continue
        target = m.group(1)
        src_path = m.group(2)
        if target in seen:
            continue
        seen.add(target)
        parts = src_path.split("/")
        folder = parts[-2] if len(parts) >= 2 else ""
        collisions.append((target, folder))

if not collisions:
    print("[autofix] no Info.plist collision in log; nothing to do.")
    sys.exit(2)

pbxprojs = []
for path in glob.glob(os.path.join(PROJECT_ROOT, "**", "project.pbxproj"),
                     recursive=True):
    if "/Pods/" in path: continue
    if "/DerivedData" in path: continue
    if "/build/" in path: continue
    pbxprojs.append(path)
if not pbxprojs:
    print(f"[autofix] no project.pbxproj under {PROJECT_ROOT}", file=sys.stderr)
    sys.exit(1)

LIST_ENTRY = re.compile(r"([0-9A-F]{24}) /\* ([^*]+?) \*/")

def _gen_uuid(src):
    base = int(time.time() * 1_000_000)
    for i in range(64):
        v = base + i
        hex12 = format(v, "012X")[-12:]
        cand = ("DEFEC8000000" + hex12)[:24]
        if cand not in src:
            return cand
    return "DEFEC8DEFEC8DEFEC8DEFEC8"

def _patch_one(pbxproj_path, target_name, folder_hint):
    with open(pbxproj_path, "r", encoding="utf-8") as f:
        src = f.read()

    target_re = re.compile(
        r"([0-9A-F]{24}) /\* " + re.escape(target_name)
        + r" \*/ = \{\s*isa = PBXNativeTarget;[\s\S]*?\n\t\t\};",
        re.M,
    )
    tm = target_re.search(src)
    if not tm:
        return "notapplicable"
    target_id = tm.group(1)
    target_block = tm.group(0)

    list_re = re.compile(r"fileSystemSynchronizedGroups = \(\s*([\s\S]*?)\s*\);")
    lm = list_re.search(target_block)
    if not lm:
        return "notapplicable"
    group_id = None
    for m in LIST_ENTRY.finditer(lm.group(1)):
        name = m.group(2).strip()
        if not folder_hint or name == folder_hint:
            group_id = m.group(1)
            break
    if not group_id:
        return "notapplicable"

    group_block_re = re.compile(
        re.escape(group_id)
        + r" /\* [^*]+? \*/ = \{\s*isa = PBXFileSystemSynchronizedRootGroup;([\s\S]*?)\n\t\t\};"
    )
    gm = group_block_re.search(src)
    if not gm:
        return "notapplicable"
    group_body = gm.group(1)

    exc_list_re = re.compile(r"exceptions = \(\s*([\s\S]*?)\s*\);")
    elm = exc_list_re.search(group_body)
    if elm:
        for m in LIST_ENTRY.finditer(elm.group(1)):
            exc_id = m.group(1)
            exc_def_re = re.compile(
                re.escape(exc_id)
                + r" /\*[^*]*\*/ = \{\s*isa = PBXFileSystemSynchronizedBuildFileExceptionSet;([\s\S]*?)\};"
            )
            d = exc_def_re.search(src)
            if not d: continue
            body = d.group(1)
            excludes_info = bool(re.search(
                r"membershipExceptions = \([\s\S]*?Info\.plist[\s\S]*?\);", body))
            for_this_target = ("target = " + target_id) in body
            if excludes_info and for_this_target:
                return "already"

    new_id = _gen_uuid(src)
    new_block = (
        f'\t\t{new_id} /* Exceptions for "{folder_hint}" '
        f'folder in "{target_name}" target */ = {{\n'
        f'\t\t\tisa = PBXFileSystemSynchronizedBuildFileExceptionSet;\n'
        f'\t\t\tmembershipExceptions = (\n'
        f'\t\t\t\tInfo.plist,\n'
        f'\t\t\t);\n'
        f'\t\t\ttarget = {target_id} /* {target_name} */;\n'
        f'\t\t}};\n'
    )

    section_re = re.compile(
        r"(/\* Begin PBXFileSystemSynchronizedBuildFileExceptionSet section \*/\n)"
        r"([\s\S]*?)"
        r"(/\* End PBXFileSystemSynchronizedBuildFileExceptionSet section \*/)"
    )
    if section_re.search(src):
        src = section_re.sub(lambda m: m.group(1) + m.group(2) + new_block + m.group(3), src, count=1)
    else:
        rg = re.compile(r"/\* Begin PBXFileSystemSynchronizedRootGroup section \*/")
        if not rg.search(src):
            return "notapplicable"
        section = (
            "\n/* Begin PBXFileSystemSynchronizedBuildFileExceptionSet section */\n"
            + new_block
            + "/* End PBXFileSystemSynchronizedBuildFileExceptionSet section */\n"
        )
        src = rg.sub(lambda m: section + "\n" + m.group(0), src, count=1)

    if elm is None:
        head_re = re.compile(
            re.escape(group_id)
            + r" /\* [^*]+? \*/ = \{\n\t\t\tisa = PBXFileSystemSynchronizedRootGroup;\n"
        )
        src = head_re.sub(
            lambda m: m.group(0)
            + "\t\t\texceptions = (\n"
            + f'\t\t\t\t{new_id} /* Exceptions for "{folder_hint}" '
            f'folder in "{target_name}" target */,\n'
            + "\t\t\t);\n",
            src, count=1,
        )
    else:
        old = elm.group(0)
        new = (
            "exceptions = (\n"
            + f'\t\t\t\t{new_id} /* Exceptions for "{folder_hint}" '
            f'folder in "{target_name}" target */,\n'
            + "\t\t\t\t" + elm.group(1).strip() + "\n"
            + "\t\t\t);"
        )
        src = src.replace(old, new, 1)

    backup = pbxproj_path + ".bak." + str(int(time.time() * 1000))
    with open(backup, "w", encoding="utf-8") as f:
        with open(pbxproj_path, "r", encoding="utf-8") as src_f:
            f.write(src_f.read())
    with open(pbxproj_path, "w", encoding="utf-8") as f:
        f.write(src)
    return "patched"

did_anything = False
any_patched = False
for target, folder in collisions:
    print(f"[autofix] target='{target}' folder='{folder}'")
    for p in pbxprojs:
        r = _patch_one(p, target, folder)
        if r == "patched":
            print(f"[autofix]   patched: {p}")
            did_anything = True
            any_patched = True
        elif r == "already":
            print(f"[autofix]   already-correct: {p}")
            did_anything = True

if not did_anything:
    print("[autofix] no pbxproj could be patched (target not found)")
    sys.exit(1)
if any_patched:
    print("[autofix] OK — caller should retry the build")
else:
    print("[autofix] OK — project was already correct; retrying anyway")
sys.exit(0)
''';
