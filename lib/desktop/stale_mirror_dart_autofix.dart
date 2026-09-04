import 'failure_patterns.dart';

/// When a comma/space project builds from an rsync **mirror**, `lib/` can lag
/// behind the canonical tree if only `pubspec.lock` mtime gates reuse.
///
/// Terminal Python autofix rsyncs `lib/` from [DELETE_FIX_CANONICAL_ROOT] into
/// the mirror build root before retrying `flutter build`.
abstract final class StaleMirrorDartAutofix {
  StaleMirrorDartAutofix._();

  static const String capability = 'stale_mirror_dart_lib_sync';

  static bool logLooksEligible({
    required String logText,
    required String buildRoot,
    required String canonicalRoot,
  }) {
    if (canonicalRoot.trim().isEmpty || buildRoot.trim().isEmpty) {
      return false;
    }
    if (canonicalRoot.trim() == buildRoot.trim()) return false;
    if (!failureLogLooksLikeFlutterDartCompileError(logText)) return false;
    return failureLogLooksLikeStaleSpaceSafeMirrorDart(
      logText,
      canonicalRoot: canonicalRoot,
      buildRoot: buildRoot,
    );
  }

  static const String pythonAutofixSource = r'''
"""Delete Fix · stale space-safe mirror lib/ rsync on Dart compile failure."""
import os
import re
import subprocess
import sys


def _lib_max_mtime(root):
    lib = os.path.join(root, "lib")
    if not os.path.isdir(lib):
        return 0
    mx = 0.0
    for dirpath, _, files in os.walk(lib):
        for name in files:
            if not name.endswith(".dart"):
                continue
            path = os.path.join(dirpath, name)
            try:
                mx = max(mx, os.path.getmtime(path))
            except OSError:
                pass
    return mx


def _dart_compile_failed(log):
    if "Target kernel_snapshot_program failed" in log:
        return True
    if re.search(r"Error when reading '[^']+\.dart': No such file", log):
        return True
    if re.search(r"\.dart:\d+:\d+: ?Error:", log):
        return True
    return False


def _first_error_dart_rel(log):
    m = re.search(r"^(lib/[^\s:]+\.dart):\d+:\d+: ?Error:", log, re.M)
    return m.group(1) if m else None


def _files_differ(canon_root, mirror_root, rel):
    cpath = os.path.join(canon_root, rel)
    mpath = os.path.join(mirror_root, rel)
    if not os.path.isfile(cpath):
        return False
    if not os.path.isfile(mpath):
        return True
    try:
        with open(cpath, "rb") as f1, open(mpath, "rb") as f2:
            return f1.read() != f2.read()
    except OSError:
        return False


def _update_mirror_stamp(canon_root, mirror_root):
    lock = os.path.join(canon_root, "pubspec.lock")
    stamp = os.path.join(mirror_root, ".deletefix_mirror_stamp")
    if not os.path.isfile(lock):
        return
    try:
        lock_ms = int(os.path.getmtime(lock) * 1000)
        lib_ms = int(_lib_max_mtime(canon_root) * 1000)
        with open(stamp, "w", encoding="utf-8") as f:
            f.write(f"{lock_ms}:{lib_ms}")
    except OSError:
        pass


def main():
    if len(sys.argv) < 3:
        sys.exit(2)
    mirror_root, log_path = sys.argv[1], sys.argv[2]
    canonical = os.environ.get("DELETE_FIX_CANONICAL_ROOT", "").strip()
    if not canonical or canonical == mirror_root:
        sys.exit(2)
    if not os.path.isdir(canonical) or not os.path.isdir(mirror_root):
        sys.exit(2)
    try:
        with open(log_path, "r", encoding="utf-8", errors="replace") as f:
            log = f.read()
    except OSError:
        sys.exit(2)
    if not _dart_compile_failed(log):
        sys.exit(2)

    canon_lib = _lib_max_mtime(canonical)
    mirror_lib = _lib_max_mtime(mirror_root)
    rel = _first_error_dart_rel(log)
    differs = rel and _files_differ(canonical, mirror_root, rel)
    stale = canon_lib > mirror_lib + 0.5 or differs
    if not stale:
        sys.exit(2)

    print(
        "▌ Delete Fix self-heal: 미러 lib/ 가 원본보다 오래됨 — "
        "rsync 동기화 후 빌드를 재시도합니다."
    )
    src = canonical.rstrip("/") + "/lib/"
    dst = mirror_root.rstrip("/") + "/lib/"
    proc = subprocess.run(
        ["rsync", "-a", "--delete", src, dst],
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        err = (proc.stderr or proc.stdout or "").strip()
        print(f"▌ Delete Fix · 미러 lib/ rsync 실패 (exit {proc.returncode})")
        if err:
            print(f"▌   {err[:240]}")
        sys.exit(1)
    _update_mirror_stamp(canonical, mirror_root)
    print(f"[stale-mirror-autofix] rsync lib/ {canonical} -> {mirror_root}")
    sys.exit(0)


if __name__ == "__main__":
    main()
''';
}
