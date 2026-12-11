import 'failure_patterns.dart';

/// Xcode `~/Library/Developer/Xcode/DerivedData/Runner-*` corruption:
/// `build.db` disk I/O, `Mkdtemp` ENOENT under Intermediates, missing
/// `*_const_extract_protocols.json` after a killed/overlapping build.
abstract final class IosDerivedDataCorruptionAutofix {
  IosDerivedDataCorruptionAutofix._();

  static const String capability = 'ios_derived_data_corruption_autofix';

  static bool matches(String logText) =>
      failureLogLooksLikeXcodeDerivedDataCorruption(logText);

  static const String pythonAutofixSource = r'''
import os
import re
import shutil
import subprocess
import sys
import time

project_root = sys.argv[1]
log_path = sys.argv[2]

try:
    with open(log_path, "r", encoding="utf-8", errors="replace") as f:
        log = f.read()
except OSError as e:
    print(f"[deriveddata-autofix] cannot read log: {e}", file=sys.stderr)
    sys.exit(1)

low = log.lower()
sig = False
if "build.db" in low and (
    "disk i/o error" in low
    or "database is locked" in low
    or "unable to attach db" in low
    or "error: accessing build database" in low
):
    sig = True
if "deriveddata" in low and "mkdtemp" in low and "no such file or directory" in low:
    sig = True
if "const_extract_protocols.json" in log and (
    "cannot open" in low or "no such file or directory" in low
):
    sig = True
if "disk i/o error" in low and "deriveddata" in low:
    sig = True

if not sig:
    print("[deriveddata-autofix] no DerivedData corruption signature; skip.")
    sys.exit(2)

dd_paths = []
for m in re.finditer(
    r"(/[^\s\"']+/Library/Developer/Xcode/DerivedData/Runner-[^/\"'\s]+)",
    log,
):
    dd_paths.append(m.group(1))
for m in re.finditer(
    r"(/[^\s\"']+/DerivedData/Runner-[^/\"'\s]+)",
    log,
):
    p = m.group(1)
    if p not in dd_paths:
        dd_paths.append(p)

home = os.path.expanduser("~")
module_cache = os.path.join(
    home, "Library/Developer/Xcode/DerivedData/ModuleCache.noindex"
)
xcbuild = os.path.join(project_root, "build/ios/XCBuildData")

print("[deriveddata-autofix] DerivedData corruption — purge + one retry")

for cmd in (
    ["killall", "-TERM", "xcodebuild"],
    ["killall", "-TERM", "swift-frontend"],
):
    try:
        subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass
time.sleep(2)
for cmd in (
    ["killall", "-9", "xcodebuild"],
    ["killall", "-9", "swift-frontend"],
):
    try:
        subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass

removed = 0
for p in dd_paths:
    if os.path.isdir(p):
        print(f"[deriveddata-autofix] rm -rf {p}")
        shutil.rmtree(p, ignore_errors=True)
        removed += 1

if os.path.isdir(module_cache):
    print(f"[deriveddata-autofix] rm -rf {module_cache}")
    shutil.rmtree(module_cache, ignore_errors=True)
    removed += 1

if os.path.isdir(xcbuild):
    print(f"[deriveddata-autofix] rm -rf {xcbuild}")
    shutil.rmtree(xcbuild, ignore_errors=True)
    removed += 1

runner_app = os.path.join(project_root, "build/ios/iphoneos/Runner.app")
if os.path.isdir(runner_app):
    print(f"[deriveddata-autofix] rm -rf {runner_app}")
    shutil.rmtree(runner_app, ignore_errors=True)
    removed += 1

if removed == 0 and not dd_paths:
    # Fallback: newest Runner-* under DerivedData when log named the hash only
    dd_root = os.path.join(home, "Library/Developer/Xcode/DerivedData")
    if os.path.isdir(dd_root):
        runners = sorted(
            (
                os.path.join(dd_root, name)
                for name in os.listdir(dd_root)
                if name.startswith("Runner-")
            ),
            key=lambda p: os.path.getmtime(p),
            reverse=True,
        )
        if runners:
            p = runners[0]
            print(f"[deriveddata-autofix] fallback rm -rf {p}")
            shutil.rmtree(p, ignore_errors=True)
            removed += 1

print(f"[deriveddata-autofix] cleaned {removed} target(s) — retry build")
sys.exit(0)
''';

  /// Short xcodebuild peer wait before `flutter build ios` (build.db relief).
  static const String bashPreFlutterBuildWaitSnippet = r'''
# === Delete Fix · xcodebuild peer wait (build.db / DerivedData relief) ===
_df_wait_peer_xcodebuild() {
  local _n=0 _xc
  while [ "$_n" -lt 6 ]; do
    _xc="$(/usr/bin/pgrep -xc xcodebuild 2>/dev/null || true)"
    [ -z "$_xc" ] && _xc=0
    [ "${_xc:-0}" -le 1 ] && return 0
    [ "$_n" -eq 0 ] && echo "▌ Delete Fix self-heal · 다른 xcodebuild 종료 대기 (build.db 잠금 완화)…"
    /bin/sleep 10
    _n=$((_n + 1))
  done
  echo "▌ Delete Fix · xcodebuild 가 아직 실행 중일 수 있음 — 계속 진행"
}
if [ "${DF_FP_SKIP_PEER_XCODE:-0}" = "1" ]; then
  echo "▌ Delete Fix fast-path · peer xcodebuild 대기 생략 (~30초 절약)"
else
  _df_wait_peer_xcodebuild
fi
# === end xcodebuild peer wait ===
''';
}
