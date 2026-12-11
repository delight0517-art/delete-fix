import 'dart:convert';
import 'dart:io';

import 'failure_patterns.dart';
import 'ios_runner_bundle_patch.dart';
import 'ios_appex_duplicate_bundle_fix.dart';

/// Persistent memory: **do not re-run expensive remedies** when the project
/// still satisfies the postcondition (e.g. native assets already built).
///
/// Complements [SelfHealCatalog] build gates (generator vs stale script) with
/// **per-project** state under `~/Library/Logs/Delete Fix/remedy_ledger/`.
abstract final class SelfHealRemedyLedger {
  SelfHealRemedyLedger._();

  static const String ledgerDirName = 'remedy_ledger';

  /// Remedy ids — keep in sync with [SelfHealCatalog] `id` fields.
  static const String remedyNativeAssetsDeepClean = 'ios_native_assets_deep_clean';
  static const String remedyStaleProvisioningStrip = 'ios_stale_provisioning';
  static const String remedyAppexDuplicateBundleId = 'appex_duplicate_bundle_id';

  static String get _ledgerRoot {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/Delete Fix/$ledgerDirName';
  }

  static String projectKey(String projectRoot) {
    final String canon = _canonicalPath(projectRoot);
    final List<int> bytes = utf8.encode(canon);
    // Simple stable hash (not crypto).
    var h = 0;
    for (final int b in bytes) {
      h = 0x1fffffff & (h + b);
      h = 0x1fffffff & (h + ((h & 0x0007ffff) << 10));
      h ^= h >> 6;
    }
    h = 0x1fffffff & (h + ((h & 0x03ffffff) << 3));
    h ^= h >> 11;
    h = 0x1fffffff & (h + ((h & 0x00003fff) << 15));
    return h.toRadixString(16).padLeft(8, '0');
  }

  static String _markerPath(String remedyId, String projectRoot) =>
      '$_ledgerRoot/${projectKey(projectRoot)}_$remedyId.marker';

  /// True → skip remediation (healthy postcondition or recent successful apply).
  static Future<bool> shouldSkipJobRemediation({
    required String remedyId,
    required String projectRoot,
    required String logText,
  }) async {
    if (projectRoot.trim().isEmpty) return false;
    if (_logShowsRecurrence(remedyId, logText)) {
      await invalidate(remedyId: remedyId, projectRoot: projectRoot);
      return false;
    }
    if (await postconditionMet(remedyId: remedyId, projectRoot: projectRoot)) {
      return true;
    }
    return false;
  }

  /// Record successful apply (after remediation or generator deep clean).
  static Future<void> recordApplied({
    required String remedyId,
    required String projectRoot,
    int? generatorBuild,
  }) async {
    if (projectRoot.trim().isEmpty) return;
    final Directory dir = Directory(_ledgerRoot);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final File f = File(_markerPath(remedyId, projectRoot));
    final Map<String, dynamic> body = <String, dynamic>{
      'remedyId': remedyId,
      'projectRoot': _canonicalPath(projectRoot),
      'appliedAt': DateTime.now().toIso8601String(),
      if (generatorBuild != null) 'generatorBuild': generatorBuild,
    };
    await f.writeAsString(jsonEncode(body));
  }

  static Future<void> invalidate({
    required String remedyId,
    required String projectRoot,
  }) async {
    final File f = File(_markerPath(remedyId, projectRoot));
    if (await f.exists()) {
      await f.delete();
    }
  }

  /// On-disk health check — if true, expensive clean/patch is unnecessary.
  static Future<bool> postconditionMet({
    required String remedyId,
    required String projectRoot,
  }) async {
    switch (remedyId) {
      case remedyNativeAssetsDeepClean:
        return _iosNativeAssetsPresent(projectRoot);
      case remedyStaleProvisioningStrip:
        return true; // generator strip is idempotent; no skip via ledger
      case remedyAppexDuplicateBundleId:
        return _appexBundleIdsDistinctFromMain(projectRoot);
      default:
        return false;
    }
  }

  static String skipLogLine(String remedyId) {
    switch (remedyId) {
      case remedyNativeAssetsDeepClean:
        return '▌ Delete Fix ledger · native assets — postcondition OK, Deep Clean 생략 '
            '(이미 정상 · 다음 빌드에서 ~1분 절약)';
      default:
        return '▌ Delete Fix ledger · $remedyId — postcondition OK, 자동 수리 생략';
    }
  }

  /// Bash helpers embedded in generated `.sh` (marker + postcondition gate).
  static String bashLedgerBlock() => '''
# === Delete Fix · remedy ledger (skip repeat expensive self-heal) ===
_df_ledger_root() { printf '%s' "\$HOME/Library/Logs/Delete Fix/remedy_ledger"; }
_df_ledger_key() {
  /usr/bin/python3 -c "import hashlib,os,sys; p=os.path.realpath(sys.argv[1]); print(hashlib.sha256(p.encode()).hexdigest()[:8])" "\$PWD" 2>/dev/null \\
    || printf '%s' "\$(printf '%s' "\$PWD" | /usr/bin/shasum -a 256 2>/dev/null | /usr/bin/awk '{print \$1}' | /usr/bin/cut -c1-8)"
}
_df_ledger_mark() {
  local _rid="\$1"
  local _dir="\$(_df_ledger_root)"
  /bin/mkdir -p "\$_dir"
  /bin/date +%s > "\$_dir/\$(_df_ledger_key)_\${_rid}.marker"
}
_df_ledger_invalidate() {
  local _rid="\$1"
  /bin/rm -f "\$(_df_ledger_root)/\$(_df_ledger_key)_\${_rid}.marker" 2>/dev/null || true
}
# === end remedy ledger ===
''';

  static bool _logShowsRecurrence(String remedyId, String logText) {
    switch (remedyId) {
      case remedyNativeAssetsDeepClean:
        return failureLogLooksLikeIosNativeAssetsObjectiveCMissing(logText) ||
            (failureLogLooksLikeIosDeviceInstallCodeSignature(logText) &&
                logText.contains('objective_c.framework'));
      case remedyAppexDuplicateBundleId:
        return failureLogLooksLikeIosAppexDuplicateBundleId(logText);
      default:
        return false;
    }
  }

  static Future<bool> _iosNativeAssetsPresent(String projectRoot) async {
    final Directory d = Directory(
      '${_canonicalPath(projectRoot)}/build/native_assets/ios',
    );
    if (!await d.exists()) return false;
    if (await Directory('${d.path}/objective_c.framework').exists()) {
      return true;
    }
    try {
      await for (final FileSystemEntity e in d.list(recursive: true)) {
        if (e is! File) continue;
        final String name = e.path.split('/').last;
        if (name.endsWith('.dylib') || name.endsWith('.framework')) {
          return true;
        }
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  static String _canonicalPath(String path) {
    try {
      return File(path).absolute.path;
    } catch (_) {
      return path;
    }
  }

  static Future<bool> _appexBundleIdsDistinctFromMain(String projectRoot) async {
    final File pbx = File(
      '${_canonicalPath(projectRoot)}/ios/Runner.xcodeproj/project.pbxproj',
    );
    if (!await pbx.exists()) return false;
    try {
      final String text = await pbx.readAsString();
      final String? main = resolveMainAppBundleIdFromPbxText(text);
      if (main == null || main.isEmpty) return false;
      return !pbxprojHasAppexSharingMainBundleId(text, main);
    } catch (_) {
      return false;
    }
  }
}
