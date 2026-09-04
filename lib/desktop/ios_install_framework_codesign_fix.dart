import 'failure_patterns.dart';
import 'self_heal_remedy_ledger.dart';

/// iPhone device install rejected embedded `.framework` signatures
/// (`0xe8008014`, `objective_c.framework`, etc.) after a successful
/// `flutter build ios`.
abstract final class IosInstallFrameworkCodesignFix {
  IosInstallFrameworkCodesignFix._();

  static bool matches(String logText) =>
      failureLogLooksLikeIosDeviceInstallCodeSignature(logText);

  static const String pythonAutofixSource = _pythonAutofixSource;

  /// Bash helpers + pre-install resign (uses [DF_APP] from post-build verify).
  static String bashBlock() => '''
${SelfHealRemedyLedger.bashLedgerBlock()}
# === Delete Fix · embedded Frameworks code-sign (0xe8008014) ===
# Pipefail-safe: never `codesign | awk '… exit'` — SIGPIPE aborts set -e scripts
# before devicectl install (silent stop after preserve-backup).
_df_codesign_identity_for_app() {
  local _app="\$1" _out _line
  [ -d "\$_app" ] || return 0
  _out="\$(/usr/bin/codesign -dvvv "\$_app" 2>&1)" || true
  _line="\$(printf '%s\\n' "\$_out" | /usr/bin/awk -F'= ' '/^Authority=/{print \$2; exit}')"
  [ -n "\$_line" ] && printf '%s' "\$_line"
  return 0
}
_df_resign_embedded_frameworks() {
  local _app="\$1"
  if [ ! -d "\$_app" ]; then
    echo "▌ Delete Fix self-heal: Runner.app 없음 — Frameworks resign 생략 (\$_app)"
    return 0
  fi
  local _id
  _id="\$(_df_codesign_identity_for_app "\$_app")"
  if [ -z "\$_id" ]; then
    echo "▌ Delete Fix self-heal: Runner 서명 identity를 찾지 못해 Frameworks resign 생략"
    return 0
  fi
  echo "▌ Delete Fix self-heal: Runner.app Frameworks 서명 정렬 (\$_id)"
  if [ -d "\$_app/Frameworks" ]; then
    while IFS= read -r _fw; do
      [ -n "\$_fw" ] || continue
      /usr/bin/codesign --force --sign "\$_id" --preserve-metadata=identifier,entitlements,flags,runtime "\$_fw" 2>/dev/null \\
        || /usr/bin/codesign --force --sign "\$_id" "\$_fw" 2>/dev/null || true
    done < <(/usr/bin/find "\$_app/Frameworks" \\( -type d -name '*.framework' \\) -o \\( -type f -name '*.dylib' \\) 2>/dev/null | /usr/bin/sort -r)
  fi
  /usr/bin/codesign --force --deep --sign "\$_id" "\$_app" 2>/dev/null || true
  return 0
}
_df_install_log_looks_like_invalid_signature() {
  [ -f "\$DF_INSTALL_LOG" ] || return 1
  /usr/bin/grep -qiE '0xe8008014|e8008014|invalid signature|integrity could not be verified|ApplicationVerificationFailed|MIInstallerErrorDomain' "\$DF_INSTALL_LOG"
}
_df_ios_signature_install_recovery() {
  local _fq="\$1"
  [ -n "\$_fq" ] || return 1
  echo ""
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "▌ Delete Fix self-heal: 폰 설치 거부 (코드 서명) — build/ios 재빌드 + resign"
  echo "▌ (objective_c.framework 등 — ledger Deep Clean 잠금 해제)"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  _df_ledger_invalidate ios_native_assets_deep_clean
  rm -rf "build/ios" 2>/dev/null || true
  \$_fq build ios --release
  _df_resign_embedded_frameworks "\${DF_APP:-}"
}
# === end Frameworks code-sign ===''';

  /// Splice into install block: call before first devicectl install.
  static String bashResignBeforeInstallLine() => r'''
if [ "${DF_FP_SKIP_FRAMEWORK_RESIGN:-0}" = "1" ]; then
  echo "▌ Delete Fix fast-path · Frameworks resign 생략 (직전 설치 성공)"
else
  _df_resign_embedded_frameworks "${DF_APP:-}"
fi''';
}

const String _pythonAutofixSource = r'''
"""Delete Fix · iOS install code-signature failure (0xe8008014) — rebuild ios output."""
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
        print(f"[framework-sign-autofix] cannot read log: {e}", file=sys.stderr)
        sys.exit(1)

lo = log.lower()
install_ctx = (
    "failed to install" in lo
    or "coredeviceerror" in lo
    or "devicectl" in lo
)
sign_err = (
    "0xe8008014" in lo
    or "e8008014" in lo
    or "invalid signature" in lo
    or "integrity could not be verified" in lo
    or "applicationverificationfailed" in lo
)
if not install_ctx or not sign_err:
    print("[framework-sign-autofix] no install signature failure; skip.")
    sys.exit(2)

if "build succeeded" not in lo and "built build/ios" not in lo:
    print("[framework-sign-autofix] build did not succeed; skip.")
    sys.exit(2)

flutter_bin = "flutter"
for p in ("/opt/homebrew/bin/flutter", "/usr/local/bin/flutter"):
    if os.path.isfile(p):
        flutter_bin = p
        break

ledger_root = os.path.expanduser("~/Library/Logs/Delete Fix/remedy_ledger")
key = hashlib.sha256(os.path.realpath(project_root).encode()).hexdigest()[:8]
marker = os.path.join(ledger_root, f"{key}_ios_native_assets_deep_clean.marker")
if os.path.isfile(marker):
    os.remove(marker)
    print("[framework-sign-autofix] invalidated native-assets ledger (signature recurrence)")

iphoneos = os.path.join(project_root, "build", "ios", "iphoneos")
if os.path.isdir(iphoneos):
    print(f"[framework-sign-autofix] removing {iphoneos}")
    shutil.rmtree(iphoneos, ignore_errors=True)

print("[framework-sign-autofix] OK — retry full Terminal script (rebuild + resign in bash)")
sys.exit(0)
''';
