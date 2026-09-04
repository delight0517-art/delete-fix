import 'dart:io';

import 'failure_patterns.dart';
import 'ios_xcode_signing_autofix.dart';
import 'xcode_stale_provisioning_profile_fix.dart';

/// AlarmKit / similar: portal capability missing — strip for dev install builds.
const List<String> _devProactiveStripKeys = <String>[
  'com.apple.developer.alarmkit',
];

/// Entitlement keys that require PLA acceptance to be provisioned.
/// When PLA is missing, strip them temporarily so the build can succeed.
const List<String> _plaBlockedEntitlementKeys = <String>[
  'com.apple.developer.homekit',
  'com.apple.developer.usernotifications.time-sensitive',
];

enum IosEntitlementProvisioningFixOutcome {
  patched,
  noMatch,
  error,
}

class IosEntitlementProvisioningFixResult {
  const IosEntitlementProvisioningFixResult({
    required this.outcome,
    this.patchedFiles = const <String>[],
    this.fixesApplied = const <String>[],
    this.errorMessage,
  });

  final IosEntitlementProvisioningFixOutcome outcome;
  final List<String> patchedFiles;
  final List<String> fixesApplied;
  final String? errorMessage;
}

/// iOS signing failures from entitlements Apple has not approved yet (Default
/// Web Browser), wildcard App Group profiles, or missing Xcode account/Team.
abstract final class IosEntitlementProvisioningFix {
  IosEntitlementProvisioningFix._();

  static bool matches(String logText) =>
      failureLogLooksLikeIosEntitlementProvisioningMismatch(logText);

  static const String pythonAutofixSource = _pythonAutofixSource;

  /// 앱·Terminal 공통 — **수동으로만** 가능한 설정 (한국어).
  static const List<String> koreanManualGuidanceLines = <String>[
    '▌ 🚨 iOS 서명 / Entitlement — 아래는 Delete Fix가 **대신 할 수 없는** 설정입니다',
    '▌ ──────────────────────────────────────────────',
    '▌ 【0】 PLA(프로그램 사용 계약) 동의 (빌드 차단 시 **최우선** 조치)',
    '▌   · developer.apple.com → Account → 계약 동의 배너 확인 후 동의',
    '▌   · 동의 후 Delete Fix 재빌드하면 프로파일이 자동 재생성됩니다',
    '▌   · Delete Fix가 임시로 HomeKit/TimeSensitive entitlement 를 제거했습니다',
    '▌     (PLA 동의 후 .entitlements 파일을 복구하세요)',
    '▌ ──────────────────────────────────────────────',
    '▌ 【1】 Xcode에 Apple ID 로그인',
    '▌   · Xcode → Settings(설정) → Accounts(계정) → + → Apple ID 추가',
    '▌   · Team **V3J8MR637G**(또는 본인 팀) 선택',
    '▌   · `ios/Runner.xcworkspace` → Runner + Extension 각 타깃',
    '▌     → Signing & Capabilities → Team · Automatically manage signing',
    '▌ ──────────────────────────────────────────────',
    '▌ 【2】 App Groups (Apple Developer 포털)',
    '▌   · https://developer.apple.com/account/resources/identifiers/list',
    '▌   · App ID(메인 + Extension) → Capabilities → App Groups',
    '▌   · `group.com.isle.app` 등록 후 Xcode Clean → Delete Fix 재빌드',
    '▌ ──────────────────────────────────────────────',
    '▌ 【3】 Default Web Browser (기본 브라우저 기능 — Apple 승인 필요)',
    '▌   · 승인 전: Delete Fix가 dev용으로 entitlement 를 임시 제거할 수 있음',
    '▌   · 승인: https://developer.apple.com/contact/request/default-browser/',
    '▌   · 승인 후 Runner.entitlements 에 web-browser 키 복구',
    '▌ ──────────────────────────────────────────────',
    '▌ 💡 iPhone 탭 → 「Terminal에서 빌드」로 스크립트를 **다시 생성**하세요 '
    '(우하단 Delete Fix 버전이 최신인지 확인)',
  ];

  /// Terminal `deletefix_report_entitlement_provisioning` — mirrors [koreanManualGuidanceLines].
  static const String bashManualStepsReportSnippet = r'''
deletefix_report_entitlement_provisioning() {
  if ! /usr/bin/grep -q 'No Accounts: Add a new account' "$DELETEFIX_LOG" 2>/dev/null \
     && ! /usr/bin/grep -q 'Default Web Browser capability' "$DELETEFIX_LOG" 2>/dev/null \
     && ! /usr/bin/grep -q 'com.apple.developer.web-browser' "$DELETEFIX_LOG" 2>/dev/null \
     && ! /usr/bin/grep -q "doesn't include the App Groups capability" "$DELETEFIX_LOG" 2>/dev/null \
     && ! /usr/bin/grep -q 'com.apple.security.application-groups entitlement' "$DELETEFIX_LOG" 2>/dev/null \
     && ! /usr/bin/grep -q 'problem signing your application' "$DELETEFIX_LOG" 2>/dev/null \
     && ! /usr/bin/grep -q 'PLA Update available' "$DELETEFIX_LOG" 2>/dev/null \
     && ! /usr/bin/grep -q "doesn't include the HomeKit capability" "$DELETEFIX_LOG" 2>/dev/null \
     && ! /usr/bin/grep -q "doesn't include the Time Sensitive Notifications capability" "$DELETEFIX_LOG" 2>/dev/null \
     && ! /usr/bin/grep -q 'com.apple.developer.alarmkit' "$DELETEFIX_LOG" 2>/dev/null \
     && ! /usr/bin/grep -Eqi 'alarmkit.*(not found|not a valid entitlement|doesn.t include)' "$DELETEFIX_LOG" 2>/dev/null; then
    return 1
  fi
  # Swift source compile errors are not signing — skip misleading entitlement card.
  if /usr/bin/grep -qE '\.swift:[0-9]+:[0-9]+: error:' "$DELETEFIX_LOG" 2>/dev/null \
     && /usr/bin/grep -qE '\*\* BUILD FAILED \*\*|The following build commands failed:' "$DELETEFIX_LOG" 2>/dev/null \
     && ! /usr/bin/grep -q 'problem signing your application' "$DELETEFIX_LOG" 2>/dev/null; then
    return 1
  fi
  echo ""
  echo "▌ 🚨 Delete Fix · iOS 서명 / Entitlement — **직접** 설정이 필요합니다"
  echo "▌    (Apple 계정·Developer 포털은 Delete Fix가 대신 열어 줄 수 없어요)"
  echo "▌ ──────────────────────────────────────────────"
  if /usr/bin/grep -q 'PLA Update available' "$DELETEFIX_LOG" 2>/dev/null \
     || /usr/bin/grep -q "doesn't include the HomeKit capability" "$DELETEFIX_LOG" 2>/dev/null \
     || /usr/bin/grep -q "doesn't include the Time Sensitive Notifications capability" "$DELETEFIX_LOG" 2>/dev/null; then
    echo "▌ 【0】 PLA(프로그램 사용 계약) 동의 — **빌드 차단 시 최우선 조치**"
    echo "▌   · developer.apple.com → Account → 계약 동의 배너 확인 후 동의"
    echo "▌   · 동의 후 Delete Fix 재빌드 → 프로파일 자동 재생성"
    echo "▌   · Delete Fix가 임시로 HomeKit/TimeSensitive entitlement 를 제거했습니다"
    echo "▌     (PLA 동의 후 .entitlements 파일의 해당 키 주석을 풀어주세요)"
    echo "▌ ──────────────────────────────────────────────"
  fi
  echo "▌ 【1】 Xcode에 Apple ID 로그인"
  echo "▌   · Xcode → Settings(설정) → Accounts(계정) → + → Apple ID 추가"
  echo "▌   · Team **V3J8MR637G**(또는 본인 팀) 선택"
  echo "▌   · ios/Runner.xcworkspace → Runner + Extension 각 타깃"
  echo "▌     → Signing & Capabilities → Team · Automatically manage signing"
  echo "▌ ──────────────────────────────────────────────"
  echo "▌ 【2】 App Groups (Apple Developer 포털)"
  echo "▌   · https://developer.apple.com/account/resources/identifiers/list"
  echo "▌   · App ID(메인 + Extension) → Capabilities → App Groups"
  echo "▌   · group.com.isle.app 등록 → Xcode Clean → Delete Fix 재빌드"
  echo "▌ ──────────────────────────────────────────────"
  echo "▌ 【3】 Default Web Browser (Apple 승인 후에만)"
  echo "▌   · dev 테스트: Delete Fix가 web-browser entitlement 를 임시 제거했을 수 있음"
  echo "▌   · 승인: https://developer.apple.com/contact/request/default-browser/"
  echo "▌ ──────────────────────────────────────────────"
  echo "▌ 【4】 AlarmKit (포털 App ID에 없으면 빌드 실패)"
  echo "▌   · Delete Fix가 dev용으로 alarmkit entitlement 를 임시 제거했을 수 있음"
  echo "▌   · 나중에: developer.apple.com → Identifiers → AlarmKit 활성화 후 복구"
  echo "▌ ──────────────────────────────────────────────"
  echo "▌ 💡 Delete Fix 앱 → iPhone 탭 → 「Terminal에서 빌드」로 스크립트 재생성"
  echo "▌ 로그: $DELETEFIX_LOG"
  return 0
}
''';

  static Future<int> proactiveStripDevBlockers({
    required String projectRoot,
    void Function(String line)? log,
  }) async {
    final List<File> ents = await _findEntitlements(projectRoot);
    var stripped = 0;
    for (final File f in ents) {
      for (final String key in _devProactiveStripKeys) {
        if (await _stripEntitlementKey(
          f,
          key,
          log: log,
          reasonKo: 'dev 빌드 우선 · 포털 미등록 capability',
        )) {
          stripped++;
        }
      }
    }
    if (stripped > 0) {
      log?.call(
        '▌ Delete Fix self-heal: AlarmKit 등 dev 차단 entitlement $stripped건 '
        '임시 제거 (나중에 포털 등록 후 entitlements 복구)',
      );
    }
    return stripped;
  }

  static Future<IosEntitlementProvisioningFixResult> remediate({
    required String projectRoot,
    required String logText,
    void Function(String line)? log,
  }) async {
    final void Function(String line) put = log ?? ((_) {});
    if (!matches(logText)) {
      return const IosEntitlementProvisioningFixResult(
        outcome: IosEntitlementProvisioningFixOutcome.noMatch,
      );
    }

    final List<String> touched = <String>[];
    final List<String> fixes = <String>[];

    if (failureLogLooksLikeAlarmKitEntitlementMismatch(logText)) {
      final List<File> ents = await _findEntitlements(projectRoot);
      for (final File f in ents) {
        if (await _stripEntitlementKey(
          f,
          'com.apple.developer.alarmkit',
          log: put,
          reasonKo: 'AlarmKit · 포털 미등록',
        )) {
          touched.add(f.path);
          fixes.add('removed com.apple.developer.alarmkit (${f.path})');
        }
      }
    }

    if (failureLogLooksLikeIosDefaultWebBrowserEntitlementBlock(logText)) {
      final List<File> ents = await _findEntitlements(projectRoot);
      for (final File f in ents) {
        final bool stripped = await _stripWebBrowserEntitlement(f, log: put);
        if (stripped) {
          touched.add(f.path);
          fixes.add(
            'removed com.apple.developer.web-browser (${f.path})',
          );
        }
      }
    }

    if (failureLogLooksLikePlaUpdateRequired(logText) ||
        failureLogLooksLikeHomeKitProvisioningMismatch(logText) ||
        failureLogLooksLikeTimeSensitiveProvisioningMismatch(logText)) {
      final List<File> ents = await _findEntitlements(projectRoot);
      for (final File f in ents) {
        final List<String> stripped =
            await _stripPlaBlockedEntitlements(f, log: put);
        if (stripped.isNotEmpty) {
          touched.add(f.path);
          for (final String key in stripped) {
            fixes.add('removed $key (PLA not accepted · ${f.path})');
          }
        }
      }
    }

    final List<File> pbxprojs = await _findPbxprojs(projectRoot);
    for (final File pbx in pbxprojs) {
      final bool prov = await stripStaleManualProvisioningProfiles(
        pbx,
        log: put,
      );
      if (prov) {
        touched.add(pbx.path);
        fixes.add('stale PROVISIONING_PROFILE removed (${pbx.path})');
      }
    }

    final IosXcodeSigningEnsureResult signing =
        await IosXcodeSigningAutofix.ensure(
      projectRoot: projectRoot,
      log: put,
    );
    if (signing.fix?.applied ?? false) {
      fixes.add('Development Team · Automatic signing');
      if (signing.audit.pbxprojFile.path.isNotEmpty) {
        touched.add(signing.audit.pbxprojFile.path);
      }
    }

    final String? team = signing.fix?.developmentTeam ??
        await IosXcodeSigningAutofix.discoverDevelopmentTeam(
          nearProjectRoot: projectRoot,
        );
    if (team != null && team.length == 10) {
      for (final File pbx in pbxprojs) {
        final bool ext = await _injectTeamOnAllTargets(
          pbx,
          developmentTeam: team,
          log: put,
        );
        if (ext) {
          touched.add(pbx.path);
          fixes.add('DEVELOPMENT_TEAM on all targets incl. extensions (${pbx.path})');
        }
      }
    }

    if (fixes.isEmpty) {
      return const IosEntitlementProvisioningFixResult(
        outcome: IosEntitlementProvisioningFixOutcome.noMatch,
      );
    }

    put('▌ ─── Delete Fix · entitlement/provisioning 자동 수리 ───');
    for (final String fix in fixes) {
      put('▌   · $fix');
    }
    if (failureLogLooksLikeIosNoXcodeAccount(logText)) {
      put('▌ ⚠ Xcode → Settings → Accounts — Apple ID 를 **직접** 추가해야 합니다.');
    }
    if (failureLogLooksLikeIosAppGroupsProvisioningMismatch(logText)) {
      put('▌ ⚠ App Groups 는 developer.apple.com 에서 **직접** 등록해야 합니다.');
    }
    if (failureLogLooksLikePlaUpdateRequired(logText)) {
      put(
        '▌ ⚠ PLA 동의 필요: developer.apple.com → Account → 최신 계약 동의 후 재빌드',
      );
      put(
        '▌   HomeKit · Time Sensitive entitlement 를 임시 제거했습니다 '
        '(PLA 동의 후 .entitlements 복구)',
      );
    }

    return IosEntitlementProvisioningFixResult(
      outcome: IosEntitlementProvisioningFixOutcome.patched,
      patchedFiles: touched.toSet().toList(),
      fixesApplied: fixes,
    );
  }

  /// Generator bash: warn before build; strip web-browser only after a prior
  /// failure marker (runtime autofix handles first failure).
  static String bashPreflightWarnBlock() => r'''
# === Delete Fix · entitlement provisioning preflight ===
DF_ENTITLEMENTS_FILE="$(/usr/bin/find ios -name '*.entitlements' -not -path '*/Pods/*' 2>/dev/null | head -n1)"
if [ -n "$DF_ENTITLEMENTS_FILE" ] && [ -f "$DF_ENTITLEMENTS_FILE" ] \
   && /usr/bin/grep -q 'com.apple.developer.web-browser' "$DF_ENTITLEMENTS_FILE" 2>/dev/null; then
  echo "▌ ⚠ Default Web Browser entitlement — Apple 승인 전이면 서명 실패할 수 있어요."
  echo "▌   실패 시 Delete Fix가 dev 빌드용으로 entitlement 를 제거하고 1회 재시도합니다."
fi
echo "▌ Delete Fix · dev 빌드: AlarmKit 등 포털 미등록 entitlement 는 스크립트 생성 시 이미 제거됐을 수 있어요."
# === end entitlement preflight ===''';

  static Future<List<File>> _findEntitlements(String root) async {
    final List<File> out = <File>[];
    final Set<String> seen = <String>{};

    Future<void> scanDir(Directory dir) async {
      try {
        await for (final FileSystemEntity ent in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (ent is! File) continue;
          if (!ent.path.endsWith('.entitlements')) continue;
          if (ent.path.contains('/Pods/')) continue;
          if (ent.path.contains('/build/')) continue;
          if (ent.path.contains('DerivedData')) continue;
          if (seen.add(ent.path)) out.add(ent);
        }
      } catch (_) {}
    }

    // Flutter projects: ios/ subfolder
    final Directory ios = Directory('$root/ios');
    if (await ios.exists()) await scanDir(ios);

    // Native Xcode projects: entitlements live at the project root level
    // (e.g. RiseSync/Resources/RiseSync.entitlements). Scan root but skip
    // ios/ (already scanned) and Pods/build/DerivedData.
    final Directory rootDir = Directory(root);
    if (await rootDir.exists()) {
      try {
        await for (final FileSystemEntity top in rootDir.list(
          recursive: false,
          followLinks: false,
        )) {
          if (top is! Directory) continue;
          final String name = top.path.split('/').last;
          if (name == 'ios' ||
              name == 'Pods' ||
              name == 'build' ||
              name.startsWith('.')) {
            continue;
          }
          await scanDir(top);
        }
      } catch (_) {}
    }

    return out;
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

  static Future<bool> _stripWebBrowserEntitlement(
    File f, {
    void Function(String line)? log,
  }) async {
    return _stripEntitlementKey(
      f,
      'com.apple.developer.web-browser',
      log: log,
      reasonKo: 'Apple 미승인 Default Web Browser',
    );
  }

  static Future<List<String>> _stripPlaBlockedEntitlements(
    File f, {
    void Function(String line)? log,
  }) async {
    if (!await f.exists()) return const <String>[];
    final List<String> removed = <String>[];
    for (final String key in _plaBlockedEntitlementKeys) {
      if (await _stripEntitlementKey(
        f,
        key,
        log: log,
        reasonKo: 'PLA 미동의 차단 entitlement',
      )) {
        removed.add(key);
      }
    }
    return removed;
  }

  static Future<bool> _stripEntitlementKey(
    File f,
    String key, {
    void Function(String line)? log,
    required String reasonKo,
  }) async {
    if (!await f.exists()) return false;
    final String before = await f.readAsString();
    if (!before.contains(key)) return false;

    final String escaped = key.replaceAll('.', r'\.');
    var after = before.replaceAll(
      RegExp(
        r'\s*<key>' + escaped + r'</key>\s*(?:\n\s*)?<true\s*/>\s*\n?',
      ),
      '\n',
    );
    after = after.replaceAll(
      RegExp(
        r'\s*<key>' + escaped + r'</key>\s*(?:\n\s*)?<true>\s*</true>\s*\n?',
      ),
      '\n',
    );
    // Commented XML blocks (<!-- <key>alarmkit</key> -->) — leave as-is.
    if (after == before) return false;

    final File backup = File(
      '${f.path}.deletefixbak.${DateTime.now().millisecondsSinceEpoch}',
    );
    await backup.writeAsString(before, flush: true);
    await f.writeAsString(after, flush: true);
    log?.call(
      '▌ Delete Fix self-heal: $reasonKo — `$key` 임시 제거 · ${f.path}',
    );
    return true;
  }

  /// Ensures every `PRODUCT_BUNDLE_IDENTIFIER` block (incl. appex) has Team +
  /// Automatic signing — fixes wildcard `*` profiles missing App Groups.
  static Future<bool> _injectTeamOnAllTargets(
    File pbxprojFile, {
    required String developmentTeam,
    void Function(String line)? log,
  }) async {
    if (!await pbxprojFile.exists()) return false;
    final String before = await pbxprojFile.readAsString();
    final String after = injectTeamOnAllBundleTargetsForTest(
      before,
      developmentTeam: developmentTeam,
    );
    if (after == before) return false;

    final File backup = File(
      '${pbxprojFile.path}.deletefix_extteam_${DateTime.now().millisecondsSinceEpoch}',
    );
    await backup.writeAsString(before, flush: true);
    await pbxprojFile.writeAsString(after, flush: true);
    log?.call(
      '▌ Delete Fix self-heal: 확장·appex 타깃 포함 전체 DEVELOPMENT_TEAM '
      '· Automatic signing (${pbxprojFile.path})',
    );
    return true;
  }

  static String injectTeamOnAllBundleTargetsForTest(
    String text, {
    required String developmentTeam,
  }) {
    final List<String> lines = text.split('\n');
    final List<String> out = <String>[];
    var inBuildSettings = false;
    var depth = 0;
    var hasBundleInBlock = false;
    var hasTeamInBlock = false;
    String? bundleLine;

    void flushBlock() {
      if (!inBuildSettings) return;
      if (hasBundleInBlock && !hasTeamInBlock) {
        final int insertAt = bundleLine != null
            ? out.indexOf(bundleLine!) + 1
            : out.length;
        final String indent = _leadingWhitespace(bundleLine ?? '\t\t\t\t');
        out.insertAll(insertAt, <String>[
          '${indent}DEVELOPMENT_TEAM = $developmentTeam;',
          '${indent}CODE_SIGN_STYLE = Automatic;',
        ]);
      }
      inBuildSettings = false;
      depth = 0;
      hasBundleInBlock = false;
      hasTeamInBlock = false;
      bundleLine = null;
    }

    for (final String line in lines) {
      final String trimmed = line.trim();
      if (trimmed.startsWith('buildSettings = {')) {
        flushBlock();
        inBuildSettings = true;
        depth = 1;
        hasBundleInBlock = false;
        hasTeamInBlock = false;
        bundleLine = null;
        out.add(line);
        continue;
      }

      if (inBuildSettings) {
        if (trimmed.contains('{')) depth += '{'.allMatches(trimmed).length;
        if (trimmed.contains('}')) depth -= '}'.allMatches(trimmed).length;

        if (trimmed.startsWith('DEVELOPMENT_TEAM')) {
          hasTeamInBlock = true;
          if (trimmed.contains('DEVELOPMENT_TEAM = ;') ||
              trimmed.contains('DEVELOPMENT_TEAM = "";')) {
            out.add(line.replaceFirst(
              RegExp(r'DEVELOPMENT_TEAM\s*=\s*[^;]*;'),
              'DEVELOPMENT_TEAM = $developmentTeam;',
            ));
            continue;
          }
        }

        if (trimmed.startsWith('PRODUCT_BUNDLE_IDENTIFIER')) {
          final RegExpMatch? m = RegExp(
            r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*([^;]+);',
          ).firstMatch(trimmed);
          final String? bid = m?.group(1)?.trim().replaceAll('"', '');
          if (bid != null &&
              bid.isNotEmpty &&
              !bid.contains(r'${') &&
              !bid.toLowerCase().endsWith('.runnertests') &&
              !bid.toLowerCase().endsWith('.uitests')) {
            hasBundleInBlock = true;
            bundleLine = line;
          }
        }

        out.add(line);
        if (depth <= 0) flushBlock();
        continue;
      }

      out.add(line);
    }
    flushBlock();
    return out.join('\n');
  }

  static String _leadingWhitespace(String line) {
    final int i = line.indexOf(RegExp(r'\S'));
    if (i <= 0) return '\t\t\t\t';
    return line.substring(0, i);
  }
}

const String _pythonAutofixSource = r'''
"""Delete Fix · iOS entitlement / provisioning profile mismatch."""
import glob
import os
import re
import sys

WEB_BROWSER_KEY = "com.apple.developer.web-browser"
ALARMKIT_KEY = "com.apple.developer.alarmkit"
PLA_BLOCKED_KEYS = [
    "com.apple.developer.homekit",
    "com.apple.developer.usernotifications.time-sensitive",
]

def log(msg):
    print(f"[entitlementprov-autofix] {msg}")

def matches_log(log_text):
    if "No Accounts: Add a new account" in log_text:
        return True
    if "Default Web Browser capability" in log_text:
        return True
    if "com.apple.developer.web-browser" in log_text:
        return True
    if "doesn't include the App Groups capability" in log_text:
        return True
    if "com.apple.security.application-groups entitlement" in log_text:
        return True
    if "requires approval from Apple" in log_text and "Entitlement" in log_text:
        return True
    if "problem signing your application" in log_text:
        return True
    if "PLA Update available" in log_text:
        return True
    if "agree to the latest Program License Agreement" in log_text:
        return True
    if "doesn't include the HomeKit capability" in log_text:
        return True
    if "doesn't include the Time Sensitive Notifications capability" in log_text:
        return True
    if ALARMKIT_KEY in log_text:
        return True
    if "alarmkit" in log_text.lower() and (
        "not found" in log_text.lower() or "not a valid entitlement" in log_text.lower()
    ):
        return True
    return False

def strip_entitlement_key(path, key):
    """Remove a single <key>…</key>/<true/> pair from an entitlements plist."""
    try:
        with open(path, "r", encoding="utf-8") as f:
            text = f.read()
    except OSError:
        return False
    if key not in text:
        return False
    escaped = re.escape(key)
    new = re.sub(
        r"\s*<key>" + escaped + r"</key>\s*\n\s*<true\s*/>\s*\n",
        "\n",
        text,
    )
    new = re.sub(
        r"\s*<key>" + escaped + r"</key>\s*\n\s*<true>\s*</true>\s*\n",
        "\n",
        new,
    )
    if new == text:
        return False
    bak = f"{path}.deletefixbak.{os.getpid()}"
    with open(bak, "w", encoding="utf-8") as f:
        f.write(text)
    with open(path, "w", encoding="utf-8") as f:
        f.write(new)
    log(f"removed {key} from {path}")
    return True

def strip_web_browser(path):
    return strip_entitlement_key(path, WEB_BROWSER_KEY)

def strip_pla_blocked_keys(path):
    any_stripped = False
    for key in PLA_BLOCKED_KEYS:
        if strip_entitlement_key(path, key):
            any_stripped = True
    return any_stripped

def strip_stale_prov(pbx):
    try:
        with open(pbx, "r", encoding="utf-8") as f:
            lines = f.readlines()
    except OSError:
        return False
    out = []
    changed = False
    for line in lines:
        t = line.strip()
        if t.startswith("PROVISIONING_PROFILE") and ".mobileprovision" in t:
            changed = True
            continue
        if t.startswith("PROVISIONING_PROFILE_SPECIFIER") and '=""' not in t and "= \"\";" not in t:
            line = re.sub(
                r"PROVISIONING_PROFILE_SPECIFIER\s*=\s*[^;]+;",
                'PROVISIONING_PROFILE_SPECIFIER = "";',
                line,
            )
            changed = True
        out.append(line)
    if not changed:
        return False
    joined = "".join(out).replace("CODE_SIGN_STYLE = Manual;", "CODE_SIGN_STYLE = Automatic;")
    with open(pbx, "w", encoding="utf-8") as f:
        f.write(joined)
    log(f"stale provisioning stripped from {pbx}")
    return True

def discover_team(project_root):
    for root, dirs, files in os.walk(project_root):
        if "/Pods/" in root or "/build/" in root or "DerivedData" in root:
            continue
        for name in files:
            if name != "project.pbxproj":
                continue
            path = os.path.join(root, name)
            try:
                with open(path, "r", encoding="utf-8", errors="replace") as f:
                    m = re.search(r"DEVELOPMENT_TEAM\s*=\s*([A-Z0-9]{10})\s*;", f.read())
                if m:
                    return m.group(1)
            except OSError:
                pass
    return None

def inject_team_all_targets(pbx, team):
    try:
        with open(pbx, "r", encoding="utf-8") as f:
            lines = f.readlines()
    except OSError:
        return False
    out = []
    in_bs = False
    depth = 0
    has_bundle = False
    has_team = False
    bundle_line_idx = None
    changed = False

    def flush():
        nonlocal in_bs, depth, has_bundle, has_team, bundle_line_idx, changed
        if in_bs and has_bundle and not has_team:
            idx = bundle_line_idx + 1 if bundle_line_idx is not None else len(out)
            indent = re.match(r"^(\s*)", out[bundle_line_idx] if bundle_line_idx is not None else "\t\t\t\t").group(1)
            out[idx:idx] = [
                f"{indent}DEVELOPMENT_TEAM = {team};\n",
                f"{indent}CODE_SIGN_STYLE = Automatic;\n",
            ]
            changed = True
        in_bs = False
        depth = 0
        has_bundle = False
        has_team = False
        bundle_line_idx = None

    for line in lines:
        t = line.strip()
        if t.startswith("buildSettings = {"):
            flush()
            in_bs = True
            depth = 1
            out.append(line)
            continue
        if in_bs:
            depth += line.count("{") - line.count("}")
            if t.startswith("DEVELOPMENT_TEAM"):
                has_team = True
                if "DEVELOPMENT_TEAM = ;" in t or 'DEVELOPMENT_TEAM = "";' in t:
                    line = re.sub(r"DEVELOPMENT_TEAM\s*=\s*[^;]*;", f"DEVELOPMENT_TEAM = {team};", line)
                    changed = True
            if t.startswith("PRODUCT_BUNDLE_IDENTIFIER"):
                bid = re.sub(r'.*=\s*"?([^";]+)"?\s*;', r"\1", t)
                if bid and "${" not in bid and not bid.lower().endswith(".runnertests"):
                    has_bundle = True
                    bundle_line_idx = len(out)
            out.append(line)
            if depth <= 0:
                flush()
            continue
        out.append(line)
    flush()
    if not changed:
        return False
    with open(pbx, "w", encoding="utf-8") as f:
        f.writelines(out)
    log(f"DEVELOPMENT_TEAM on all targets in {pbx}")
    return True

def find_entitlements(project_root):
    """Find all .entitlements files in a project (Flutter ios/ + native root dirs)."""
    found = []
    seen = set()

    def scan(directory):
        for root, dirs, files in os.walk(directory):
            # Skip Pods, build, DerivedData
            dirs[:] = [
                d for d in dirs
                if d not in ("Pods", "build", "DerivedData") and not d.startswith(".")
            ]
            for name in files:
                if not name.endswith(".entitlements"):
                    continue
                path = os.path.join(root, name)
                if path not in seen:
                    seen.add(path)
                    found.append(path)

    # Flutter: ios/ subfolder
    ios_dir = os.path.join(project_root, "ios")
    if os.path.isdir(ios_dir):
        scan(ios_dir)

    # Native Xcode: scan top-level subdirs (skip ios/, Pods/, build/, hidden)
    try:
        for entry in os.listdir(project_root):
            if entry in ("ios", "Pods", "build") or entry.startswith("."):
                continue
            full = os.path.join(project_root, entry)
            if os.path.isdir(full):
                scan(full)
    except OSError:
        pass

    return found

def main():
    if len(sys.argv) < 3:
        sys.exit(2)
    project_root, log_path = sys.argv[1], sys.argv[2]
    try:
        with open(log_path, "r", encoding="utf-8", errors="replace") as f:
            log_text = f.read()
    except OSError:
        sys.exit(2)
    if not matches_log(log_text):
        sys.exit(2)

    any_ok = False
    entitlements = find_entitlements(project_root)

    if "Default Web Browser" in log_text or WEB_BROWSER_KEY in log_text:
        for path in entitlements:
            if strip_web_browser(path):
                any_ok = True

    if ALARMKIT_KEY in log_text or (
        "alarmkit" in log_text.lower() and "not found" in log_text.lower()
    ):
        for path in entitlements:
            if strip_entitlement_key(path, ALARMKIT_KEY):
                any_ok = True

    pla_blocked = (
        "PLA Update available" in log_text
        or "agree to the latest Program License Agreement" in log_text
        or "doesn't include the HomeKit capability" in log_text
        or "doesn't include the Time Sensitive Notifications capability" in log_text
    )
    if pla_blocked:
        for path in entitlements:
            if strip_pla_blocked_keys(path):
                any_ok = True
        if pla_blocked and not any_ok:
            log("PLA detected but no PLA-blocked keys found in entitlements; stripping stale prov only")

    team = discover_team(project_root)
    for path in glob.glob(os.path.join(project_root, "**", "project.pbxproj"), recursive=True):
        if "/Pods/" in path or "/build/" in path or "DerivedData" in path:
            continue
        if strip_stale_prov(path):
            any_ok = True
        if team and inject_team_all_targets(path, team):
            any_ok = True

    if not any_ok:
        sys.exit(2)
    sys.exit(0)

if __name__ == "__main__":
    main()
''';
