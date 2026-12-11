import 'dart:io';

import 'ios_runner_bundle_patch.dart';

/// Result of assigning unique bundle IDs to app extensions that incorrectly
/// share the main app's [PRODUCT_BUNDLE_IDENTIFIER].
class AppexDuplicateBundleIdPatchResult {
  const AppexDuplicateBundleIdPatchResult({
    required this.mainBundleId,
    required this.patchedIds,
  });

  final String mainBundleId;
  final List<String> patchedIds;

  bool get changed => patchedIds.isNotEmpty;
}

/// Patches extension build configs where `PRODUCT_BUNDLE_IDENTIFIER` equals the
/// main app id (causes `DuplicateIdentifier` / MIInstaller error 57 on install).
String patchAppexTargetsSharingMainBundleIdInPbxText(
  String text, {
  String? mainBundleId,
}) {
  final String? main = (mainBundleId != null && mainBundleId.trim().isNotEmpty)
      ? mainBundleId.trim()
      : resolveMainAppBundleIdFromPbxText(text);
  if (main == null || main.isEmpty) return text;

  final RegExp extBlockRe = RegExp(
    r'APPLICATION_EXTENSION_API_ONLY = YES;[\s\S]*?'
    r'PRODUCT_BUNDLE_IDENTIFIER = ([^;\n]+);',
  );

  final List<String> patched = <String>[];
  final String out = text.replaceAllMapped(extBlockRe, (Match m) {
    final String block = m.group(0)!;
    final String rawBid = m.group(1)!.trim().replaceAll('"', '');
    if (rawBid != main) return block;

    final RegExpMatch? info = RegExp(
      r'INFOPLIST_FILE = ([^/\s;]+)/',
    ).firstMatch(block);
    final RegExpMatch? ent = RegExp(
      r'CODE_SIGN_ENTITLEMENTS = ([^/\s;]+)/',
    ).firstMatch(block);
    final String? targetName = info?.group(1) ?? ent?.group(1);
    if (targetName == null || targetName.isEmpty) return block;

    final String newBid = '$main.$targetName';
    patched.add('$rawBid → $newBid ($targetName)');
    return block.replaceFirst(
      'PRODUCT_BUNDLE_IDENTIFIER = ${m.group(1)!};',
      'PRODUCT_BUNDLE_IDENTIFIER = $newBid;',
    );
  });

  if (patched.isEmpty || out == text) return text;
  return out;
}

/// True when any app-extension config still uses the main bundle id verbatim.
bool pbxprojHasAppexSharingMainBundleId(String text, String mainBundleId) {
  final String main = mainBundleId.trim();
  if (main.isEmpty) return false;
  final RegExp extBlockRe = RegExp(
    r'APPLICATION_EXTENSION_API_ONLY = YES;[\s\S]*?'
    r'PRODUCT_BUNDLE_IDENTIFIER = ([^;\n]+);',
  );
  for (final RegExpMatch m in extBlockRe.allMatches(text)) {
    final String rawBid = m.group(1)!.trim().replaceAll('"', '');
    if (rawBid == main) return true;
  }
  return false;
}

Future<AppexDuplicateBundleIdPatchResult> applyAppexDuplicateBundleIdFix({
  required File pbxprojFile,
  String? mainBundleId,
}) async {
  if (!await pbxprojFile.exists()) {
    return AppexDuplicateBundleIdPatchResult(
      mainBundleId: mainBundleId ?? '',
      patchedIds: const <String>[],
    );
  }
  final String text = await pbxprojFile.readAsString();
  final String? main = (mainBundleId != null && mainBundleId.trim().isNotEmpty)
      ? mainBundleId.trim()
      : resolveMainAppBundleIdFromPbxText(text);
  if (main == null || main.isEmpty) {
    return const AppexDuplicateBundleIdPatchResult(
      mainBundleId: '',
      patchedIds: <String>[],
    );
  }
  if (!pbxprojHasAppexSharingMainBundleId(text, main)) {
    return AppexDuplicateBundleIdPatchResult(
      mainBundleId: main,
      patchedIds: const <String>[],
    );
  }
  final String next = patchAppexTargetsSharingMainBundleIdInPbxText(
    text,
    mainBundleId: main,
  );
  if (next == text) {
    return AppexDuplicateBundleIdPatchResult(
      mainBundleId: main,
      patchedIds: const <String>[],
    );
  }
  await pbxprojFile.writeAsString(next, flush: true);
  final List<String> patched = <String>[];
  final RegExp extBlockRe = RegExp(
    r'APPLICATION_EXTENSION_API_ONLY = YES;[\s\S]*?'
    r'PRODUCT_BUNDLE_IDENTIFIER = ([^;\n]+);',
  );
  for (final RegExpMatch m in extBlockRe.allMatches(next)) {
    final String block = m.group(0)!;
    final String bid = m.group(1)!.trim().replaceAll('"', '');
    if (!bid.startsWith('$main.')) continue;
    final RegExpMatch? info = RegExp(
      r'INFOPLIST_FILE = ([^/\s;]+)/',
    ).firstMatch(block);
    final String? target = info?.group(1);
    if (target != null) {
      patched.add('$main → $bid ($target)');
    }
  }
  return AppexDuplicateBundleIdPatchResult(
    mainBundleId: main,
    patchedIds: patched,
  );
}

/// Generator bash: dedupe appex bundle IDs before `flutter build ios`.
abstract final class IosAppexDuplicateBundleFix {
  IosAppexDuplicateBundleFix._();

  static const String pythonAutofixSource = _pythonAutofixSource;

  static String bashDedupeBlock() => r'''
# === Delete Fix · appex duplicate bundle id (pre-build self-heal) ===
_df_dedupe_appex_bundle_ids() {
  local _pbx="ios/Runner.xcodeproj/project.pbxproj"
  [ -f "$_pbx" ] || return 0
  local _main="${DF_TARGET_BUNDLE:-}"
  [ -n "$_main" ] || return 0
  local _py
  _py="$(mktemp -t delete_fix_appexdup.XXXXXX.py)"
  cat > "$_py" <<'DELETEFIX_APPEXDUP_PY'
''' +
      _pythonAutofixSource +
      r'''
DELETEFIX_APPEXDUP_PY
  if python3 "$_py" "$_pbx" "$_main"; then
    :
  fi
  rm -f "$_py"
}
_df_dedupe_appex_bundle_ids
# === end appex duplicate bundle id ===''';
}

const String _pythonAutofixSource = r'''
"""Delete Fix · appex targets sharing main bundle id (DuplicateIdentifier).

Install failure:
  MIInstallerErrorDomain error 57 / DuplicateIdentifier
  two .appex PlugIns with the same CFBundleIdentifier as the main app.

Fix:
  For each XCBuildConfiguration with APPLICATION_EXTENSION_API_ONLY=YES,
  when PRODUCT_BUNDLE_IDENTIFIER equals the main app id, rewrite to:
    <main>.<ExtensionFolderName>
  (folder from INFOPLIST_FILE or CODE_SIGN_ENTITLEMENTS path).

Argv:
  pre-build:  <pbxproj_path> <main_bundle_id>
  terminal:   <project_root> <log_path>
"""
import glob
import os
import re
import sys
import time

bundle_re = re.compile(
    r"PRODUCT_BUNDLE_IDENTIFIER\s*=\s*(\"?)([^;\"\n]+)\1\s*;"
)
ext_block_re = re.compile(
    r"APPLICATION_EXTENSION_API_ONLY = YES;[\s\S]*?"
    r"PRODUCT_BUNDLE_IDENTIFIER = ([^;\n]+);"
)
info_re = re.compile(r"INFOPLIST_FILE = ([^/\s;]+)/")
ent_re = re.compile(r"CODE_SIGN_ENTITLEMENTS = ([^/\s;]+)/")

def is_variable(v):
    return "${" in v or "$(" in v

def first_parent_from_pbx(text):
    for m in bundle_re.finditer(text):
        bid = m.group(2).strip()
        if not bid or is_variable(bid):
            continue
        if bid.startswith("org.cocoapods."):
            continue
        last = bid.split(".")[-1]
        if re.search(
            r"(Extension|Service|Widget|Monitor|Report|ContentBlocker|"
            r"Notification|Share|DeviceActivity|dnsproxy|Tests)$",
            last,
            re.I,
        ):
            continue
        return bid
    return ""

def patch_pbx(src, main):
    patched_lines = []

    def patch_block(m):
        block = m.group(0)
        raw = m.group(1).strip().strip('"')
        if raw != main:
            return block
        target = None
        im = info_re.search(block)
        em = ent_re.search(block)
        if im:
            target = im.group(1)
        elif em:
            target = em.group(1)
        if not target:
            return block
        new_bid = f"{main}.{target}"
        patched_lines.append(f"{raw} -> {new_bid} ({target})")
        return block.replace(
            f"PRODUCT_BUNDLE_IDENTIFIER = {m.group(1)};",
            f"PRODUCT_BUNDLE_IDENTIFIER = {new_bid};",
            1,
        )

    new_src = ext_block_re.sub(patch_block, src)
    return new_src, patched_lines

# ── resolve argv mode ──
pbx_path = ""
main = ""
log = ""

if len(sys.argv) >= 3 and sys.argv[1].endswith("project.pbxproj"):
    pbx_path = sys.argv[1]
    main = sys.argv[2].strip()
elif len(sys.argv) >= 3:
    project_root, log_path = sys.argv[1], sys.argv[2]
    try:
        with open(log_path, "r", encoding="utf-8", errors="replace") as f:
            log = f.read()
    except OSError as e:
        print(f"[appexdup-autofix] cannot read log: {e}", file=sys.stderr)
        sys.exit(1)
    dup_sig = (
        "DuplicateIdentifier" in log
        or "same identifier" in log
        or "MIInstallerErrorDomain error 57" in log
    )
    if not dup_sig:
        print("[appexdup-autofix] no DuplicateIdentifier signature; skip.")
        sys.exit(2)
    pbx_list = [
        p
        for p in glob.glob(
            os.path.join(project_root, "**", "project.pbxproj"), recursive=True
        )
        if "/Pods/" not in p and "/DerivedData/" not in p and "/build/" not in p
    ]
    if not pbx_list:
        print(f"[appexdup-autofix] no project.pbxproj under {project_root}", file=sys.stderr)
        sys.exit(1)
    pbx_path = pbx_list[0]
    build_m = re.search(r"Building\s+([A-Za-z0-9_.-]+)\s+for device", log)
    main = (build_m.group(1).strip() if build_m else "") or ""
    if not main:
        try:
            with open(pbx_path, "r", encoding="utf-8", errors="replace") as f:
                main = first_parent_from_pbx(f.read())
        except OSError:
            main = ""
else:
    print("usage: <pbxproj> <main> | <project_root> <log>", file=sys.stderr)
    sys.exit(1)

if not main:
    print("[appexdup-autofix] main bundle id unknown", file=sys.stderr)
    sys.exit(1)

try:
    with open(pbx_path, "r", encoding="utf-8", errors="replace") as f:
        src = f.read()
except OSError as e:
    print(f"[appexdup-autofix] read failed: {e}", file=sys.stderr)
    sys.exit(1)

new_src, patched_lines = patch_pbx(src, main)

if not patched_lines:
    if log:
        print("[appexdup-autofix] no appex configs share main bundle id")
    sys.exit(2)

if new_src == src:
    print("[appexdup-autofix] patch produced no diff")
    sys.exit(1)

backup = pbx_path + ".deletefixbak." + str(int(time.time() * 1000))
with open(backup, "w", encoding="utf-8") as f:
    f.write(src)
with open(pbx_path, "w", encoding="utf-8") as f:
    f.write(new_src)

print("▌ Delete Fix self-heal · appex 번들 ID 중복 제거 (DuplicateIdentifier)")
for line in patched_lines[:8]:
    print(f"▌   · {line}")
if len(patched_lines) > 8:
    print(f"▌   · … 외 {len(patched_lines) - 8}개")
print("[appexdup-autofix] OK — retry build/install")
sys.exit(0)
''';
