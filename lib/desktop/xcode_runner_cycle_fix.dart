import 'dart:io';

import 'failure_patterns.dart';

abstract final class XcodeRunnerCycleFix {
  XcodeRunnerCycleFix._();

  static bool matches(String logText) =>
      failureLogLooksLikeXcodeRunnerDependencyCycle(logText);

  static Future<XcodeRunnerCycleFixResult> remediate({
    required String projectRoot,
    required String logText,
    void Function(String)? log,
  }) async {
    final void Function(String) put = log ?? ((_) {});
    if (!matches(logText)) {
      return const XcodeRunnerCycleFixResult(
        outcome: XcodeRunnerCycleFixOutcome.noMatch,
        patchedFiles: <String>[],
      );
    }
    final List<File> pbxprojs = await _findPbxprojs(projectRoot);
    if (pbxprojs.isEmpty) {
      return XcodeRunnerCycleFixResult(
        outcome: XcodeRunnerCycleFixOutcome.error,
        patchedFiles: const <String>[],
        errorMessage: 'no_pbxproj_under:$projectRoot',
      );
    }

    final List<String> patched = <String>[];
    bool anyAlready = false;
    for (final File pbx in pbxprojs) {
      final _PatchResult r = await _patchRunnerTargetBuildPhaseOrder(
        pbxproj: pbx,
        log: put,
      );
      if (r == _PatchResult.patched) patched.add(pbx.path);
      if (r == _PatchResult.alreadyApplied) anyAlready = true;
    }

    if (patched.isNotEmpty) {
      return XcodeRunnerCycleFixResult(
        outcome: XcodeRunnerCycleFixOutcome.patched,
        patchedFiles: patched,
      );
    }
    if (anyAlready) {
      return const XcodeRunnerCycleFixResult(
        outcome: XcodeRunnerCycleFixOutcome.alreadyApplied,
        patchedFiles: <String>[],
      );
    }
    return const XcodeRunnerCycleFixResult(
      outcome: XcodeRunnerCycleFixOutcome.noMatch,
      patchedFiles: <String>[],
    );
  }

  static const String pythonAutofixSource = _pythonAutofixSource;
}

enum XcodeRunnerCycleFixOutcome { patched, alreadyApplied, noMatch, error }

class XcodeRunnerCycleFixResult {
  const XcodeRunnerCycleFixResult({
    required this.outcome,
    required this.patchedFiles,
    this.errorMessage,
  });
  final XcodeRunnerCycleFixOutcome outcome;
  final List<String> patchedFiles;
  final String? errorMessage;
}

enum _PatchResult { patched, alreadyApplied, notApplicable }

Future<List<File>> _findPbxprojs(String root) async {
  final Directory d = Directory(root);
  if (!await d.exists()) return <File>[];
  final List<File> out = <File>[];
  await for (final FileSystemEntity ent
      in d.list(recursive: true, followLinks: false)) {
    if (ent is! File) continue;
    if (!ent.path.endsWith('.xcodeproj/project.pbxproj')) continue;
    if (ent.path.contains('/Pods/')) continue;
    if (ent.path.contains('/DerivedData/')) continue;
    if (ent.path.contains('/build/')) continue;
    out.add(ent);
  }
  return out;
}

Future<_PatchResult> _patchRunnerTargetBuildPhaseOrder({
  required File pbxproj,
  required void Function(String) log,
}) async {
  String src = await pbxproj.readAsString();
  final RegExp targetRe = RegExp(
    r'([0-9A-F]{24}) /\* Runner \*/ = \{\s*isa = PBXNativeTarget;[\s\S]*?\n\t\t\};',
    multiLine: true,
  );
  final RegExpMatch? targetMatch = targetRe.firstMatch(src);
  if (targetMatch == null) return _PatchResult.notApplicable;
  final String targetBlock = targetMatch.group(0)!;

  final RegExp phaseListRe = RegExp(
    r'buildPhases = \(\n([\s\S]*?)\n\t\t\t\);',
  );
  final RegExpMatch? phaseListMatch = phaseListRe.firstMatch(targetBlock);
  if (phaseListMatch == null) return _PatchResult.notApplicable;

  final List<String> phaseLines = phaseListMatch
      .group(1)!
      .split('\n')
      .where((String l) => l.trim().isNotEmpty)
      .toList();
  final RegExp nameRe = RegExp(r'/\* (.*?) \*/');
  int thin = -1;
  int cpEmbed = -1;
  int cpCopy = -1;
  int ext = -1;
  for (int i = 0; i < phaseLines.length; i++) {
    final String line = phaseLines[i];
    final RegExpMatch? m = nameRe.firstMatch(line);
    final String name = m?.group(1) ?? '';
    if (name == 'Thin Binary') thin = i;
    if (name == '[CP] Embed Pods Frameworks') cpEmbed = i;
    if (name == '[CP] Copy Pods Resources') cpCopy = i;
    if (name == 'Embed Foundation Extensions' ||
        name == 'Embed App Extensions') {
      ext = i;
    }
  }
  if (thin < 0) return _PatchResult.notApplicable;

  bool changed = false;
  int podsAnchor = -1;
  if (cpEmbed >= 0 && cpEmbed > podsAnchor) podsAnchor = cpEmbed;
  if (cpCopy >= 0 && cpCopy > podsAnchor) podsAnchor = cpCopy;

  if (ext >= 0 && podsAnchor >= 0 && ext < podsAnchor) {
    final String extLine = phaseLines.removeAt(ext);
    phaseLines.insert(podsAnchor, extLine);
    changed = true;
    if (thin > ext) thin -= 1;
  }

  final int desiredThinIndex = phaseLines.length - 1;
  if (thin != desiredThinIndex) {
    final String thinLine = phaseLines.removeAt(thin);
    phaseLines.add(thinLine);
    changed = true;
  }

  if (!changed) return _PatchResult.alreadyApplied;

  final String oldList = phaseListMatch.group(0)!;
  final String newList =
      'buildPhases = (\n${phaseLines.join('\n')}\n\t\t\t);';
  final String patchedTarget = targetBlock.replaceFirst(oldList, newList);
  src = src.replaceFirst(targetBlock, patchedTarget);

  final String backup =
      '${pbxproj.path}.deletefixbak.${DateTime.now().millisecondsSinceEpoch}';
  await pbxproj.copy(backup);
  await pbxproj.writeAsString(src);
  log('▌ Delete Fix self-heal: Runner Build Phases 순서를 자동 정렬했어요.');
  return _PatchResult.patched;
}

const String _pythonAutofixSource = r'''
"""Delete Fix · Xcode Runner dependency-cycle auto-fix.

Cycle signature:
- "Cycle inside Runner"
- mentions "Thin Binary" and [CP] pods phases

Fix:
1) Runner target buildPhases: move "Thin Binary" to the end.
2) If present, move "Embed Foundation Extensions" / "Embed App Extensions"
   below [CP] pods phases.
"""
import glob
import os
import re
import sys
import time

if len(sys.argv) < 3:
    print("usage: <project_root> <log_path>", file=sys.stderr)
    sys.exit(1)
project_root, log_path = sys.argv[1], sys.argv[2]

try:
    with open(log_path, "r", encoding="utf-8", errors="replace") as f:
        log = f.read()
except OSError as e:
    print(f"[cycle-autofix] cannot read log: {e}", file=sys.stderr)
    sys.exit(1)

if "Cycle inside Runner" not in log or "Thin Binary" not in log:
    print("[cycle-autofix] no Runner cycle signature in log; skip.")
    sys.exit(2)

pbxprojs = []
for p in glob.glob(os.path.join(project_root, "**", "project.pbxproj"), recursive=True):
    if "/Pods/" in p or "/DerivedData/" in p or "/build/" in p:
        continue
    pbxprojs.append(p)
if not pbxprojs:
    print(f"[cycle-autofix] no project.pbxproj under {project_root}", file=sys.stderr)
    sys.exit(1)

target_re = re.compile(
    r"([0-9A-F]{24}) /\* Runner \*/ = \{\s*isa = PBXNativeTarget;[\s\S]*?\n\t\t\};",
    re.M,
)
phase_re = re.compile(r"buildPhases = \(\n([\s\S]*?)\n\t\t\t\);")
name_re = re.compile(r"/\* (.*?) \*/")

patched_any = False
already_any = False

for pbx in pbxprojs:
    try:
        with open(pbx, "r", encoding="utf-8") as f:
            src = f.read()
    except OSError as e:
        print(f"[cycle-autofix] read failed: {pbx}: {e}")
        continue

    tm = target_re.search(src)
    if not tm:
        continue
    target_block = tm.group(0)
    pm = phase_re.search(target_block)
    if not pm:
        continue
    phase_lines = [ln for ln in pm.group(1).splitlines() if ln.strip()]
    thin = cp_embed = cp_copy = ext = -1
    for i, line in enumerate(phase_lines):
        nm = name_re.search(line)
        name = nm.group(1) if nm else ""
        if name == "Thin Binary":
            thin = i
        if name == "[CP] Embed Pods Frameworks":
            cp_embed = i
        if name == "[CP] Copy Pods Resources":
            cp_copy = i
        if name in ("Embed Foundation Extensions", "Embed App Extensions"):
            ext = i
    if thin < 0:
        continue

    changed = False
    pods_anchor = max(cp_embed, cp_copy)
    if ext >= 0 and pods_anchor >= 0 and ext < pods_anchor:
        ext_line = phase_lines.pop(ext)
        phase_lines.insert(pods_anchor, ext_line)
        changed = True
        if thin > ext:
            thin -= 1

    if thin != len(phase_lines) - 1:
        thin_line = phase_lines.pop(thin)
        phase_lines.append(thin_line)
        changed = True

    if not changed:
        already_any = True
        print(f"[cycle-autofix] already ordered: {pbx}")
        continue

    old = pm.group(0)
    new = "buildPhases = (\n" + "\n".join(phase_lines) + "\n\t\t\t);"
    patched_target = target_block.replace(old, new, 1)
    patched_src = src.replace(target_block, patched_target, 1)
    backup = pbx + ".deletefixbak." + str(int(time.time() * 1000))
    with open(backup, "w", encoding="utf-8") as f:
        f.write(src)
    with open(pbx, "w", encoding="utf-8") as f:
        f.write(patched_src)
    patched_any = True
    print(f"[cycle-autofix] patched: {pbx}")

if patched_any or already_any:
    print("[cycle-autofix] OK — retry build")
    sys.exit(0)
print("[cycle-autofix] no applicable Runner target found")
sys.exit(1)
''';
