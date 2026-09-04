import 'dart:io';

import 'failure_patterns.dart';
import 'self_heal_remedy_ledger.dart';

/// Flutter iOS embed fails when `NativeAssetsManifest.json` lists `objective_c`
/// but `build/native_assets/ios/` was never built (stale/partial `build/` cache).
abstract final class FlutterIosNativeAssetsFix {
  FlutterIosNativeAssetsFix._();

  static bool matches(String logText) =>
      failureLogLooksLikeIosNativeAssetsObjectiveCMissing(logText);

  static const String pythonAutofixSource = _pythonAutofixSource;

  /// Runs before `flutter build ios`: deep-clean when iOS native assets are missing
  /// while a stale `build/ios` tree exists. Includes `flutter pub get` when cleaning.
  static String bashEnsureBlock({required String flutterQuoted}) => '''
${SelfHealRemedyLedger.bashLedgerBlock()}
# === Delete Fix · iOS native assets (objective_c) Deep Clean gate ===
_df_flutter_sdk_root() {
  local _f
  _f="\$(command -v flutter)"
  [ -n "\$_f" ] || return 1
  dirname "\$(dirname "\$_f")"
}
_df_wait_flutter_lock() {
  local _root _lock _n=0
  _root="\$(_df_flutter_sdk_root 2>/dev/null || true)"
  [ -n "\$_root" ] || return 0
  _lock="\$_root/bin/cache/lockfile"
  [ -f "\$_lock" ] || return 0
  while [ -f "\$_lock" ] && [ "\$_n" -lt 180 ]; do
    [ "\$_n" -eq 0 ] && echo "▌ Delete Fix self-heal: 다른 flutter 프로세스 lock 해제 대기…"
    sleep 1
    _n=\$((_n + 1))
  done
}
_df_ios_native_assets_dir() { printf '%s' "build/native_assets/ios"; }
_df_ios_native_assets_present() {
  local _d="\$(_df_ios_native_assets_dir)"
  [ -d "\$_d/objective_c.framework" ] && return 0
  [ -d "\$_d" ] && /usr/bin/find "\$_d" -type f \\( -name '*.dylib' -o -name '*.framework' \\) 2>/dev/null | /usr/bin/grep -q .
  return 1
}
_df_need_ios_native_assets_deep_clean() {
  if _df_ios_native_assets_present; then
    echo "▌ Delete Fix ledger · native assets — postcondition OK, Deep Clean 생략 (이미 정상)"
    return 1
  fi
  if [ -d "build/ios" ]; then return 0; fi
  if [ -d ".dart_tool/native_assets" ] && [ ! -d "\$(_df_ios_native_assets_dir)" ]; then return 0; fi
  return 1
}
_df_ios_native_assets_deep_clean() {
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "▌ Delete Fix self-heal: objective_c · iOS native assets Deep Clean"
  echo "▌ (flutter clean + build/ 전체 삭제 — pub get 만으로는 iOS 에셋이 안 생깁니다)"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  _df_wait_flutter_lock
  $flutterQuoted clean
  rm -rf "build/native_assets" ".dart_tool/native_assets" 2>/dev/null || true
  rm -rf ios/Pods ios/Podfile.lock ios/.symlinks ios/Flutter/Flutter.podspec 2>/dev/null || true
  _df_wait_flutter_lock
  $flutterQuoted pub get
  if [ -f ios/Podfile ]; then
    echo "▌ pod install (Deep Clean 후)"
    (cd ios && pod install --repo-update) || (cd ios && pod install) || true
  fi
  DELETEFIX_DID_NATIVE_ASSETS_DEEP_CLEAN=1
  _df_ledger_mark ${SelfHealRemedyLedger.remedyNativeAssetsDeepClean}
}
if _df_need_ios_native_assets_deep_clean; then
  _df_ios_native_assets_deep_clean
fi
# === end native assets gate ===''';

  /// In-app job / API remediation (same steps as bash).
  static Future<bool> remediateDeepClean({
    required String projectRoot,
    void Function(String line)? log,
    String logText = '',
  }) async {
    final void Function(String line) out = log ?? ((_) {});
    final Directory root = Directory(projectRoot);
    if (!await root.exists()) return false;

    if (await SelfHealRemedyLedger.shouldSkipJobRemediation(
      remedyId: SelfHealRemedyLedger.remedyNativeAssetsDeepClean,
      projectRoot: projectRoot,
      logText: logText,
    )) {
      out(SelfHealRemedyLedger.skipLogLine(
        SelfHealRemedyLedger.remedyNativeAssetsDeepClean,
      ));
      return true;
    }

    out('▌ Delete Fix self-heal: objective_c native assets Deep Clean');
    await _waitFlutterLock(out);

    await _runFlutter(<String>['clean'], root, out);
    await _deleteIfExists(Directory('${root.path}/build'), out, 'build/');
    await _deleteIfExists(
      Directory('${root.path}/.dart_tool/flutter_build'),
      out,
      '.dart_tool/flutter_build',
    );
    final Directory ios = Directory('${root.path}/ios');
    for (final String rel in <String>[
      'Pods',
      'Podfile.lock',
      '.symlinks',
      'Flutter/Flutter.podspec',
    ]) {
      await _deleteIfExists(Directory('${ios.path}/$rel'), out, 'ios/$rel');
    }

    await _waitFlutterLock(out);
    final bool pubOk = await _runFlutter(<String>['pub', 'get'], root, out);
    if (!pubOk) return false;

    final File podfile = File('${ios.path}/Podfile');
    if (await podfile.exists()) {
      out('▌ pod install');
      final ProcessResult pod = await Process.run(
        'pod',
        <String>['install', '--repo-update'],
        workingDirectory: ios.path,
        runInShell: false,
      );
      if (pod.exitCode != 0) {
        await Process.run(
          'pod',
          <String>['install'],
          workingDirectory: ios.path,
          runInShell: false,
        );
      }
    }
    await SelfHealRemedyLedger.recordApplied(
      remedyId: SelfHealRemedyLedger.remedyNativeAssetsDeepClean,
      projectRoot: projectRoot,
    );
    return true;
  }

  static Future<void> _waitFlutterLock(void Function(String line) out) async {
    final String? flutter = await _whichFlutter();
    if (flutter == null) return;
    final File lock = File(
      '${File(flutter).parent.parent.path}/bin/cache/lockfile',
    );
    if (!await lock.exists()) return;
    var n = 0;
    while (await lock.exists() && n < 180) {
      if (n == 0) {
        out('▌ flutter lock 대기…');
      }
      await Future<void>.delayed(const Duration(seconds: 1));
      n++;
    }
  }

  static Future<String?> _whichFlutter() async {
    final ProcessResult w =
        await Process.run('which', <String>['flutter'], runInShell: false);
    if (w.exitCode == 0) {
      final String p = w.stdout.toString().trim();
      if (p.isNotEmpty) return p;
    }
    return null;
  }

  static Future<bool> _runFlutter(
    List<String> args,
    Directory root,
    void Function(String line) out,
  ) async {
    final ProcessResult r = await Process.run(
      'flutter',
      args,
      workingDirectory: root.path,
      runInShell: false,
    );
    final String combined = '${r.stdout}${r.stderr}';
    for (final String line in combined.split('\n')) {
      final String t = line.trim();
      if (t.isNotEmpty) out('▌   $t');
    }
    return r.exitCode == 0;
  }

  static Future<void> _deleteIfExists(
    Directory d,
    void Function(String line) out,
    String label,
  ) async {
    if (!await d.exists()) return;
    await d.delete(recursive: true);
    out('▌   삭제: $label');
  }
}

const String _pythonAutofixSource = r'''
"""Delete Fix · Flutter iOS native assets (objective_c) Deep Clean auto-fix."""
import hashlib
import os
import shutil
import subprocess
import sys
import time

if len(sys.argv) < 2:
    print("usage: <project_root> <log_path>", file=sys.stderr)
    sys.exit(1)
project_root = sys.argv[1]
log_path = sys.argv[2] if len(sys.argv) > 2 else ""

log = ""
if log_path and os.path.isfile(log_path):
    try:
        with open(log_path, "r", encoding="utf-8", errors="replace") as f:
            log = f.read()
    except OSError as e:
        print(f"[native-assets-autofix] cannot read log: {e}", file=sys.stderr)
        sys.exit(1)

if "NativeAssetsManifest.json references objective_c" not in log:
    print("[native-assets-autofix] no objective_c native assets signature; skip.")
    sys.exit(2)

ledger_root = os.path.expanduser("~/Library/Logs/Delete Fix/remedy_ledger")
na_ios = os.path.join(project_root, "build", "native_assets", "ios")
objc_fw = os.path.join(na_ios, "objective_c.framework")
if os.path.isdir(objc_fw) or (os.path.isdir(na_ios) and any(
    f.endswith((".dylib", ".framework")) for f in os.listdir(na_ios)
)):
    print("[native-assets-autofix] ledger: postcondition OK, skip Deep Clean")
    sys.exit(2)

flutter_bin = "flutter"
for p in ("/opt/homebrew/bin/flutter", "/usr/local/bin/flutter"):
    if os.path.isfile(p):
        flutter_bin = p
        break

def wait_lock():
    lock = os.path.join(os.path.dirname(os.path.dirname(flutter_bin)), "bin", "cache", "lockfile")
    n = 0
    while os.path.isfile(lock) and n < 180:
        if n == 0:
            print("[native-assets-autofix] waiting for flutter lockfile…")
        time.sleep(1)
        n += 1

print("[native-assets-autofix] Deep Clean: flutter clean + rm build/")
wait_lock()
subprocess.run([flutter_bin, "clean"], cwd=project_root, check=False)
for rel in ("build", os.path.join(".dart_tool", "flutter_build")):
    p = os.path.join(project_root, rel)
    if os.path.isdir(p):
        print(f"[native-assets-autofix] removing {p}")
        shutil.rmtree(p, ignore_errors=True)
ios = os.path.join(project_root, "ios")
for rel in ("Pods", "Podfile.lock", ".symlinks", os.path.join("Flutter", "Flutter.podspec")):
    p = os.path.join(ios, rel)
    if os.path.exists(p):
        print(f"[native-assets-autofix] removing {p}")
        if os.path.isdir(p):
            shutil.rmtree(p, ignore_errors=True)
        else:
            os.remove(p)

wait_lock()
print("[native-assets-autofix] flutter pub get")
r = subprocess.run([flutter_bin, "pub", "get"], cwd=project_root)
if r.returncode != 0:
    sys.exit(1)

podfile = os.path.join(ios, "Podfile")
if os.path.isfile(podfile):
    print("[native-assets-autofix] pod install")
    subprocess.run(["pod", "install", "--repo-update"], cwd=ios, check=False)

os.makedirs(ledger_root, exist_ok=True)
key = hashlib.sha256(os.path.realpath(project_root).encode()).hexdigest()[:8]
with open(os.path.join(ledger_root, f"{key}_ios_native_assets_deep_clean.marker"), "w") as mf:
    mf.write(str(int(time.time())))

print("[native-assets-autofix] OK — Deep Clean done, retry build")
sys.exit(0)
''';
