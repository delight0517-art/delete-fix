import 'dart:io';

import 'failure_patterns.dart';

/// When Xcode references a manual `.mobileprovision` path that no longer exists,
/// builds fail with "Build input file cannot be found".
abstract final class XcodeStaleProvisioningProfileFix {
  XcodeStaleProvisioningProfileFix._();

  static bool matches(String logText) =>
      failureLogLooksLikeStaleProvisioningProfileFile(logText);

  static const String pythonAutofixSource = _pythonAutofixSource;

  static Future<XcodeStaleProvisioningProfileFixResult> remediate({
    required String projectRoot,
    required String logText,
    void Function(String line)? log,
  }) async {
    final void Function(String line) put = log ?? ((_) {});
    if (!matches(logText)) {
      return const XcodeStaleProvisioningProfileFixResult(
        outcome: XcodeStaleProvisioningProfileFixOutcome.noMatch,
        patchedFiles: <String>[],
      );
    }

    final List<File> pbxprojs = await _findPbxprojs(projectRoot);
    if (pbxprojs.isEmpty) {
      return XcodeStaleProvisioningProfileFixResult(
        outcome: XcodeStaleProvisioningProfileFixOutcome.error,
        patchedFiles: const <String>[],
        errorMessage: 'no_pbxproj_under:$projectRoot',
      );
    }

    final List<String> patched = <String>[];
    for (final File pbx in pbxprojs) {
      final bool changed = await stripStaleManualProvisioningProfiles(
        pbx,
        log: put,
      );
      if (changed) patched.add(pbx.path);
    }

    if (patched.isEmpty) {
      return const XcodeStaleProvisioningProfileFixResult(
        outcome: XcodeStaleProvisioningProfileFixOutcome.noMatch,
        patchedFiles: <String>[],
      );
    }
    return XcodeStaleProvisioningProfileFixResult(
      outcome: XcodeStaleProvisioningProfileFixOutcome.patched,
      patchedFiles: patched,
    );
  }

  static Future<List<File>> _findPbxprojs(String root) async {
    final List<File> out = <File>[];
    final File runner =
        File('$root/ios/Runner.xcodeproj/project.pbxproj');
    if (await runner.exists()) out.add(runner);
    final Directory d = Directory(root);
    if (!await d.exists()) return out;
    try {
      await for (final FileSystemEntity ent in d.list(
        recursive: true,
        followLinks: false,
      )) {
        if (ent is! File) continue;
        if (!ent.path.endsWith('project.pbxproj')) continue;
        if (ent.path.contains('/Pods/') ||
            ent.path.contains('/build/') ||
            ent.path.contains('DerivedData')) {
          continue;
        }
        if (!out.any((File f) => f.path == ent.path)) out.add(ent);
      }
    } catch (_) {}
    return out;
  }
}

enum XcodeStaleProvisioningProfileFixOutcome {
  patched,
  noMatch,
  error,
}

class XcodeStaleProvisioningProfileFixResult {
  const XcodeStaleProvisioningProfileFixResult({
    required this.outcome,
    required this.patchedFiles,
    this.errorMessage,
  });

  final XcodeStaleProvisioningProfileFixOutcome outcome;
  final List<String> patchedFiles;
  final String? errorMessage;
}

/// Removes `PROVISIONING_PROFILE` lines that point at missing `.mobileprovision`
/// files and nudges signing back to Automatic.
Future<bool> stripStaleManualProvisioningProfiles(
  File pbxprojFile, {
  void Function(String line)? log,
}) async {
  if (!await pbxprojFile.exists()) return false;
  final String before = await pbxprojFile.readAsString();
  final String after = stripStaleManualProvisioningProfileText(before);
  if (after == before) return false;
  final File backup = File(
    '${pbxprojFile.path}.deletefix_prov_${DateTime.now().millisecondsSinceEpoch}',
  );
  await backup.writeAsString(before, flush: true);
  await pbxprojFile.writeAsString(after, flush: true);
  log?.call(
    '▌ Delete Fix self-heal: stale PROVISIONING_PROFILE 경로 제거 · '
    'Automatic signing (${pbxprojFile.path})',
  );
  return true;
}

String stripStaleManualProvisioningProfileText(String text) {
  final List<String> lines = text.split('\n');
  final List<String> out = <String>[];
  var changed = false;

  for (final String line in lines) {
    final String trimmed = line.trim();
    if (trimmed.startsWith('PROVISIONING_PROFILE') &&
        (trimmed.contains('.mobileprovision') ||
            trimmed.contains('Provisioning Profiles/'))) {
      changed = true;
      continue;
    }
    if (trimmed.startsWith('PROVISIONING_PROFILE_SPECIFIER')) {
      final RegExpMatch? m = RegExp(
        r'PROVISIONING_PROFILE_SPECIFIER\s*=\s*"?([^";]+)"?\s*;',
      ).firstMatch(trimmed);
      final String spec = (m?.group(1) ?? '').trim();
      if (spec.isNotEmpty) {
        changed = true;
        out.add(
          line.replaceFirst(
            RegExp(r'PROVISIONING_PROFILE_SPECIFIER\s*=\s*[^;]+;'),
            'PROVISIONING_PROFILE_SPECIFIER = "";',
          ),
        );
        continue;
      }
    }
    out.add(line);
  }

  if (!changed) return text;

  var joined = out.join('\n');
  joined = joined.replaceAll(
    'CODE_SIGN_STYLE = Manual;',
    'CODE_SIGN_STYLE = Automatic;',
  );
  return joined;
}

const String _pythonAutofixSource = r'''
"""Delete Fix · stale manual provisioning profile path auto-fix.

Pattern:
  Build input file cannot be found: '.../Provisioning Profiles/<uuid>.mobileprovision'

Fix:
  - Strip PROVISIONING_PROFILE lines pointing at .mobileprovision files
  - Clear non-empty PROVISIONING_PROFILE_SPECIFIER
  - CODE_SIGN_STYLE Manual -> Automatic
"""
import glob
import os
import re
import sys

if len(sys.argv) < 3:
    print("usage: <project_root> <log_path>", file=sys.stderr)
    sys.exit(1)
project_root, log_path = sys.argv[1], sys.argv[2]

try:
    with open(log_path, "r", encoding="utf-8", errors="replace") as f:
        log = f.read()
except OSError as e:
    print(f"[prov-autofix] cannot read log: {e}", file=sys.stderr)
    sys.exit(1)

if "Build input file cannot be found" not in log or ".mobileprovision" not in log:
    print("[prov-autofix] no stale provisioning profile signature in log; skip.")
    sys.exit(2)

pbx_paths = []
runner = os.path.join(project_root, "ios", "Runner.xcodeproj", "project.pbxproj")
if os.path.isfile(runner):
    pbx_paths.append(runner)
for p in glob.glob(os.path.join(project_root, "**", "project.pbxproj"), recursive=True):
    if "/Pods/" in p or "/build/" in p or "DerivedData" in p:
        continue
    if p not in pbx_paths:
        pbx_paths.append(p)

if not pbx_paths:
    print(f"[prov-autofix] no project.pbxproj under {project_root}", file=sys.stderr)
    sys.exit(1)

prov_re = re.compile(
    r"^\s*PROVISIONING_PROFILE\s*=\s*.*(?:\.mobileprovision|Provisioning Profiles/).*;\s*$"
)
spec_re = re.compile(
    r"^\s*PROVISIONING_PROFILE_SPECIFIER\s*=\s*(?!\"\s*\"|)\s*\"?([^\";]+)\"?\s*;\s*$"
)

patched_any = False
for pbx in pbx_paths:
    try:
        with open(pbx, "r", encoding="utf-8", errors="replace") as f:
            lines = f.readlines()
    except OSError as e:
        print(f"[prov-autofix] read failed: {pbx}: {e}")
        continue

    out = []
    changed = False
    for line in lines:
        if prov_re.match(line):
            changed = True
            continue
        m = spec_re.match(line)
        if m and m.group(1).strip():
            changed = True
            indent = line[: len(line) - len(line.lstrip())]
            out.append(f'{indent}PROVISIONING_PROFILE_SPECIFIER = "";\n')
            continue
        out.append(line)

    if not changed:
        continue

    text = "".join(out).replace(
        "CODE_SIGN_STYLE = Manual;", "CODE_SIGN_STYLE = Automatic;"
    )
    bak = f"{pbx}.deletefix_prov_{os.getpid()}"
    try:
        with open(pbx, "r", encoding="utf-8", errors="replace") as f:
            orig = f.read()
        with open(bak, "w", encoding="utf-8") as f:
            f.write(orig)
        with open(pbx, "w", encoding="utf-8") as f:
            f.write(text)
        print(f"[prov-autofix] patched: {pbx}")
        patched_any = True
    except OSError as e:
        print(f"[prov-autofix] write failed: {pbx}: {e}", file=sys.stderr)

if patched_any:
    print("[prov-autofix] OK — retry build")
    sys.exit(0)

print("[prov-autofix] log matched but no pbxproj lines to patch")
sys.exit(2)
''';
