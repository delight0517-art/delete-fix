import 'dart:io';

import 'package:flutter/foundation.dart';

import 'ios_runner_bundle_patch.dart';
import 'ios_xcode_signing_preflight.dart';
import 'recovery_prefs.dart';
import 'xcode_stale_provisioning_profile_fix.dart';

class IosXcodeSigningFixResult {
  const IosXcodeSigningFixResult({
    required this.applied,
    required this.readyForBuild,
    this.developmentTeam,
    this.bundleIdBefore,
    this.bundleIdAfter,
    this.errorMessage,
  });

  final bool applied;
  final bool readyForBuild;
  final String? developmentTeam;
  final String? bundleIdBefore;
  final String? bundleIdAfter;
  final String? errorMessage;
}

class IosXcodeSigningEnsureResult {
  const IosXcodeSigningEnsureResult({
    required this.ready,
    required this.effectiveBundleId,
    required this.audit,
    this.fix,
  });

  final bool ready;
  final String effectiveBundleId;
  final IosXcodeSigningAudit audit;
  final IosXcodeSigningFixResult? fix;
}

/// Discovers Apple Development Team id and patches `project.pbxproj` when safe.
abstract final class IosXcodeSigningAutofix {
  IosXcodeSigningAutofix._();

  static final RegExp _teamAssignmentRe = RegExp(
    r'DEVELOPMENT_TEAM\s*=\s*([A-Z0-9]{10})\s*;',
  );

  /// Run audit → patch pbxproj → return bundle id to use for install/launch.
  static Future<IosXcodeSigningEnsureResult> ensure({
    required String projectRoot,
    String? bundleIdentifierHint,
    String? productNameHint,
    void Function(String line)? log,
  }) async {
    final void Function(String line) out = log ?? ((_) {});
    final IosXcodeSigningAudit audit = await IosXcodeSigningPreflight.auditProject(
      projectRoot,
      productNameHint: productNameHint,
    );

    final String hint = (bundleIdentifierHint ?? '').trim();
    String effective = hint.isNotEmpty && !IosXcodeSigningPreflight.isPlaceholderBundleId(hint)
        ? hint
        : (audit.mainBundleId ?? '').trim();

    if (bundleIdLooksLikeExtensionTarget(effective)) {
      final String? mainFromPbx =
          await resolveMainAppBundleIdFromPbxproj(audit.pbxprojFile);
      if (mainFromPbx != null && mainFromPbx.isNotEmpty) {
        out(
          '▌ Delete Fix self-heal: 위젯/확장 번들 ID `$effective` → '
          '메인 앱 `$mainFromPbx` 로 교정',
        );
        effective = mainFromPbx;
      }
    }

    if (IosXcodeSigningPreflight.isPlaceholderBundleId(effective)) {
      effective = IosXcodeSigningPreflight.suggestBundleId(
        projectRoot: projectRoot,
        productNameHint: productNameHint,
      );
    }

    if (!audit.needsAutofix) {
      if (effective.isEmpty) {
        out('▌ 서명 점검: 번들 ID를 읽지 못했어요 — Xcode에서 확인하세요.');
        return IosXcodeSigningEnsureResult(
          ready: false,
          effectiveBundleId: effective,
          audit: audit,
        );
      }
      out('▌ 서명 점검: Development Team · 번들 ID OK');
      return IosXcodeSigningEnsureResult(
        ready: true,
        effectiveBundleId: effective,
        audit: audit,
      );
    }

    out('▌ 서명 자동 점검: ${_auditSummaryKo(audit)}');

    final String? team = await discoverDevelopmentTeam(
      nearProjectRoot: projectRoot,
    );
    if (team == null || team.isEmpty) {
      out(
        '▌ ✗ Apple **Development Team** 을 찾지 못했어요. '
        'Xcode → Settings → Accounts 에 Apple ID 를 추가한 뒤, '
        '프로젝트 → Signing & Capabilities → Team 을 한 번 선택하세요.',
      );
      return IosXcodeSigningEnsureResult(
        ready: false,
        effectiveBundleId: effective,
        audit: audit,
      );
    }

    final IosXcodeSigningFixResult fix = await applyToPbxproj(
      pbxprojFile: audit.pbxprojFile,
      developmentTeam: team,
      replaceBundleId: audit.hasPlaceholderBundle ? effective : null,
      log: out,
    );

    if (!fix.readyForBuild) {
      return IosXcodeSigningEnsureResult(
        ready: false,
        effectiveBundleId: effective,
        audit: audit,
        fix: fix,
      );
    }

    if (fix.bundleIdAfter != null && fix.bundleIdAfter!.isNotEmpty) {
      effective = fix.bundleIdAfter!;
    }

    await RecoveryPrefs.setPreferredDevelopmentTeam(team);
    out('▌ ✓ 서명 자동 수정 완료 · Team=$team · 번들 ID=$effective');
    return IosXcodeSigningEnsureResult(
      ready: true,
      effectiveBundleId: effective,
      audit: audit,
      fix: fix,
    );
  }

  static String _auditSummaryKo(IosXcodeSigningAudit audit) {
    final List<String> parts = <String>[];
    if (audit.missingTeam) parts.add('Development Team 없음');
    if (audit.hasPlaceholderBundle) {
      parts.add('플레이스홀더 번들 ID (${audit.mainBundleId ?? "?"})');
    }
    if (parts.isEmpty) return '추가 수정 없음';
    return parts.join(' · ');
  }

  /// Cached team → scan nearby pbxproj → `security find-identity`.
  static Future<String?> discoverDevelopmentTeam({
    String? nearProjectRoot,
  }) async {
    final String? cached = await RecoveryPrefs.getPreferredDevelopmentTeam();
    if (cached != null && cached.length == 10) return cached;

    final String? fromPbx = await _scanPbxprojForTeam(nearProjectRoot);
    if (fromPbx != null) return fromPbx;

    return _teamFromSecurityFindIdentity();
  }

  static Future<String?> _scanPbxprojForTeam(String? nearProjectRoot) async {
    final List<String> roots = <String>[];
    if (nearProjectRoot != null && nearProjectRoot.trim().isNotEmpty) {
      roots.add(nearProjectRoot.trim());
      var dir = Directory(nearProjectRoot.trim());
      for (var i = 0; i < 4; i++) {
        final Directory parent = dir.parent;
        if (parent.path == dir.path) break;
        roots.add(parent.path);
        dir = parent;
      }
    }
    final String home = Platform.environment['HOME'] ?? '';
    if (home.isNotEmpty) {
      roots.add('$home/Desktop/appDev');
      roots.add(home);
    }

    final Set<String> seen = <String>{};
    for (final String root in roots) {
      if (root.isEmpty || !seen.add(root)) continue;
      final Directory d = Directory(root);
      if (!await d.exists()) continue;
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
          final String text = await ent.readAsString();
          final RegExpMatch? m = _teamAssignmentRe.firstMatch(text);
          if (m != null) return m.group(1);
        }
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  static Future<String?> _teamFromSecurityFindIdentity() async {
    try {
      final ProcessResult r = await Process.run(
        'security',
        <String>['find-identity', '-v', '-p', 'codesigning'],
        runInShell: false,
      );
      if (r.exitCode != 0) return null;
      final String out = '${r.stdout}\n${r.stderr}';
      final RegExp re = RegExp(r'\(([A-Z0-9]{10})\)\s*$', multiLine: true);
      final RegExpMatch? m = re.firstMatch(out);
      return m?.group(1);
    } catch (_) {
      return null;
    }
  }

  static Future<IosXcodeSigningFixResult> applyToPbxproj({
    required File pbxprojFile,
    required String developmentTeam,
    String? replaceBundleId,
    void Function(String line)? log,
  }) async {
    final void Function(String line) out = log ?? ((_) {});
    if (!await pbxprojFile.exists()) {
      return const IosXcodeSigningFixResult(
        applied: false,
        readyForBuild: false,
        errorMessage: 'pbxproj_missing',
      );
    }

    final String team = developmentTeam.trim();
    if (team.length != 10) {
      return IosXcodeSigningFixResult(
        applied: false,
        readyForBuild: false,
        errorMessage: 'invalid_team_id',
      );
    }

    final String? before = await readBundleIdFromPbxproj(pbxprojFile);
    String text = await pbxprojFile.readAsString();
    var changed = false;

    final String stripped = stripStaleManualProvisioningProfileText(text);
    if (stripped != text) {
      text = stripped;
      changed = true;
      out('▌ pbxproj: stale PROVISIONING_PROFILE 경로 제거 · Automatic signing');
    }

    if (replaceBundleId != null &&
        before != null &&
        before.isNotEmpty &&
        before != replaceBundleId) {
      final bool swapped = await applyExactRunnerBundleIdPatch(
        pbxprojFile: pbxprojFile,
        oldId: before,
        newId: replaceBundleId,
      );
      if (swapped) {
        text = await pbxprojFile.readAsString();
        changed = true;
        out('▌ 번들 ID: $before → $replaceBundleId');
      }
    }

    final String patched = _injectSigningIntoPbxproj(
      text,
      developmentTeam: team,
    );
    if (patched != text) {
      final File backup = File(
        '${pbxprojFile.path}.deletefix_signing_${DateTime.now().millisecondsSinceEpoch}',
      );
      await backup.writeAsString(text, flush: true);
      await pbxprojFile.writeAsString(patched, flush: true);
      changed = true;
      out('▌ pbxproj: DEVELOPMENT_TEAM · CODE_SIGN_STYLE 자동 설정');
    }

    final String? after = await readBundleIdFromPbxproj(pbxprojFile);
    final bool hasTeam = _teamAssignmentRe.hasMatch(await pbxprojFile.readAsString());

    return IosXcodeSigningFixResult(
      applied: changed,
      readyForBuild: hasTeam && (after ?? '').isNotEmpty,
      developmentTeam: team,
      bundleIdBefore: before,
      bundleIdAfter: after,
      errorMessage: hasTeam ? null : 'team_not_in_pbxproj',
    );
  }

  /// Adds `DEVELOPMENT_TEAM` + `CODE_SIGN_STYLE = Automatic` on app target
  /// build configurations that declare `PRODUCT_BUNDLE_IDENTIFIER`.
  @visibleForTesting
  static String injectSigningIntoPbxprojForTest(
    String pbxprojText, {
    required String developmentTeam,
  }) =>
      _injectSigningIntoPbxproj(
        pbxprojText,
        developmentTeam: developmentTeam,
      );

  static String _injectSigningIntoPbxproj(
    String text, {
    required String developmentTeam,
  }) {
    final List<String> lines = text.split('\n');
    final List<String> out = <String>[];
    var inBuildSettings = false;
    var depth = 0;
    var isAppConfig = false;
    var hasTeamInBlock = false;
    var hasBundleInBlock = false;
    String? bundleLine;

    void flushBlock() {
      if (!inBuildSettings) return;
      if (isAppConfig && hasBundleInBlock && !hasTeamInBlock) {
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
      isAppConfig = false;
      hasTeamInBlock = false;
      hasBundleInBlock = false;
      bundleLine = null;
    }

    for (final String line in lines) {
      final String trimmed = line.trim();
      if (trimmed.startsWith('buildSettings = {')) {
        flushBlock();
        inBuildSettings = true;
        depth = 1;
        isAppConfig = false;
        hasTeamInBlock = false;
        hasBundleInBlock = false;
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
          final String? bid = _parseBundleAssignment(trimmed);
          if (bid != null && !_isTestOrExtensionBundle(bid)) {
            hasBundleInBlock = true;
            bundleLine = line;
            isAppConfig = true;
          }
        }

        if (trimmed.startsWith('INFOPLIST_FILE') ||
            trimmed.contains('ASSETCATALOG_COMPILER_APPICON_NAME') ||
            trimmed.contains('TARGETED_DEVICE_FAMILY')) {
          if (hasBundleInBlock) isAppConfig = true;
        }

        out.add(line);

        if (depth <= 0) {
          flushBlock();
        }
        continue;
      }

      out.add(line);
    }
    flushBlock();
    return out.join('\n');
  }

  static String? _parseBundleAssignment(String trimmed) {
    final RegExp re = RegExp(r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*([^;]+);');
    final RegExpMatch? m = re.firstMatch(trimmed);
    if (m == null) return null;
    return m.group(1)!.trim().replaceAll('"', '');
  }

  static bool _isTestOrExtensionBundle(String bid) {
    final String t = bid.toLowerCase();
    return t.endsWith('.runnertests') ||
        t.endsWith('.tests') ||
        t.endsWith('.uitests') ||
        t.endsWith('.appex') ||
        t.contains('.widget') ||
        t.contains('.notification') ||
        t.contains('.shareextension') ||
        t.contains('.dnsproxy');
  }

  static String _leadingWhitespace(String line) {
    final int i = line.indexOf(RegExp(r'\S'));
    if (i <= 0) return '\t\t\t\t';
    return line.substring(0, i);
  }
}
