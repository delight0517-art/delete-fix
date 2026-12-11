abstract final class XcodeEmbeddedBundlePrefixFix {
  XcodeEmbeddedBundlePrefixFix._();

  static const String pythonAutofixSource = _pythonAutofixSource;
}

const String _pythonAutofixSource = r'''
"""Delete Fix · Xcode embedded-binary bundle prefix auto-fix.

Pattern:
  Error (Xcode): Embedded binary's bundle identifier is not prefixed with
  the parent app's bundle identifier.

Fix:
  - Detect parent app bundle id from the build log (`Building <id> for device`)
    or the first non-extension PRODUCT_BUNDLE_IDENTIFIER in Runner pbxproj.
  - For extension-ish bundle IDs (Widget/Service/Monitor/Report/Extension...),
    rewrite IDs that are NOT prefixed with `<parent>.` to:
      <parent>.<last-segment>
  - Also patch extension Info.plist missing `CFBundleIdentifier` (the failing
    appex then reports bundle id as `(null)` in ValidateEmbeddedBinary).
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
    print(f"[embed-prefix-autofix] cannot read log: {e}", file=sys.stderr)
    sys.exit(1)

if ("Embedded binary's bundle identifier is not prefixed with the parent app's bundle identifier" not in log
    and "MissingBundleExecutable" not in log
    and "missing or invalid CFBundleExecutable" not in log
    and "MissingBundleVersion" not in log
    and "does not have a CFBundleVersion key" not in log):
    print("[embed-prefix-autofix] no embedded-binary prefix signature in log; skip.")
    sys.exit(2)

build_m = re.search(r"Building\s+([A-Za-z0-9_.-]+)\s+for device", log)
log_parent = build_m.group(1).strip() if build_m else ""

pbxprojs = []
for p in glob.glob(os.path.join(project_root, "**", "project.pbxproj"), recursive=True):
    if "/Pods/" in p or "/DerivedData/" in p or "/build/" in p:
        continue
    pbxprojs.append(p)
if not pbxprojs:
    print(f"[embed-prefix-autofix] no project.pbxproj under {project_root}", file=sys.stderr)
    sys.exit(1)

bundle_re = re.compile(r"PRODUCT_BUNDLE_IDENTIFIER\s*=\s*(\"?)([^;\"\n]+)\1\s*;")
ext_suffix_re = re.compile(
    r"(Extension|Service|Widget|Monitor|Report|ContentBlocker|Notification|Share|DeviceActivity|dnsproxy)$",
    re.I,
)

def is_variable(v):
    return "${" in v or "$(" in v

def looks_extension_bundle(v):
    if not v or "." not in v:
        return False
    last = v.split(".")[-1]
    if ext_suffix_re.search(last):
        return True
    # conservative fallback for explicit appex naming
    return "appex" in v.lower()

def first_parent_from_pbx(text):
    for m in bundle_re.finditer(text):
        bid = m.group(2).strip()
        if not bid or is_variable(bid):
            continue
        if looks_extension_bundle(bid):
            continue
        if bid.startswith("org.cocoapods."):
            continue
        return bid
    return ""

def patch_extension_info_plist(path):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            src = f.read()
    except OSError:
        return False
    if "<key>NSExtension</key>" not in src:
        return False
    has_id = "<key>CFBundleIdentifier</key>" in src
    has_exec = "<key>CFBundleExecutable</key>" in src
    has_name = "<key>CFBundleName</key>" in src
    has_pkg = "<key>CFBundlePackageType</key>" in src
    has_ver = "<key>CFBundleVersion</key>" in src
    has_short = "<key>CFBundleShortVersionString</key>" in src
    if has_id and has_exec and has_name and has_pkg and has_ver and has_short:
        return False
    marker = "<dict>"
    idx = src.find(marker)
    if idx < 0:
        return False
    ins = (
        "\n\t<key>CFBundleExecutable</key>\n\t<string>$(EXECUTABLE_NAME)</string>\n"
        "\t<key>CFBundleIdentifier</key>\n\t<string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>\n"
        "\t<key>CFBundleInfoDictionaryVersion</key>\n\t<string>6.0</string>\n"
        "\t<key>CFBundleName</key>\n\t<string>$(PRODUCT_NAME)</string>\n"
        "\t<key>CFBundlePackageType</key>\n\t<string>XPC!</string>\n"
        "\t<key>CFBundleShortVersionString</key>\n\t<string>1.0</string>\n"
        "\t<key>CFBundleVersion</key>\n\t<string>1</string>\n"
    )
    patched = src.replace(marker, marker + ins, 1)
    if patched == src:
        return False
    with open(path, "w", encoding="utf-8") as f:
        f.write(patched)
    return True

patched_any = False
already_any = False
plist_patched = 0

for pbx in pbxprojs:
    try:
        with open(pbx, "r", encoding="utf-8") as f:
            src = f.read()
    except OSError as e:
        print(f"[embed-prefix-autofix] read failed: {pbx}: {e}")
        continue

    parent = log_parent or first_parent_from_pbx(src)
    if not parent:
        continue

    state = {"changed": False, "seen_bad": 0}

    def repl(m):
        bid = m.group(2).strip()
        if not bid or is_variable(bid):
            return m.group(0)
        if not looks_extension_bundle(bid):
            return m.group(0)
        if bid.startswith(parent + "."):
            return m.group(0)
        state["seen_bad"] += 1
        tail = bid.split(".")[-1]
        fixed = f"{parent}.{tail}"
        state["changed"] = True
        return f"PRODUCT_BUNDLE_IDENTIFIER = {fixed};"

    patched = bundle_re.sub(repl, src)
    if state["changed"]:
        backup = pbx + ".deletefixbak." + str(int(time.time() * 1000))
        with open(backup, "w", encoding="utf-8") as f:
            f.write(src)
        with open(pbx, "w", encoding="utf-8") as f:
            f.write(patched)
        patched_any = True
        print(f"[embed-prefix-autofix] patched: {pbx} (parent={parent})")
    elif state["seen_bad"] == 0:
        already_any = True
        print(f"[embed-prefix-autofix] already prefixed: {pbx}")

    ios_root = os.path.join(os.path.dirname(os.path.dirname(pbx)))
    for root, dirs, files in os.walk(ios_root):
        if "/Pods/" in root or "/build/" in root:
            continue
        for fn in files:
            if fn != "Info.plist":
                continue
            fp = os.path.join(root, fn)
            if patch_extension_info_plist(fp):
                plist_patched += 1
                patched_any = True
                print(f"[embed-prefix-autofix] patched plist: {fp}")

if patched_any or already_any:
    print("[embed-prefix-autofix] OK — retry build")
    sys.exit(0)

print("[embed-prefix-autofix] no applicable bundle id entries found")
sys.exit(1)
''';
