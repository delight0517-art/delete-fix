import 'dart:io';

/// Entitlement / capability that forbids `CODE_SIGN_IDENTITY=-` ad-hoc signing.
enum AppleSigningRestrictionKind {
  networkExtension,
  vpnApi,
  dnsProxy,
  hotspot,
  associatedDomains,
  push,
  icloud,
  appGroups,
}

class AppleSigningRestrictionFinding {
  const AppleSigningRestrictionFinding({
    required this.kind,
    required this.sourcePath,
    this.detail,
  });

  final AppleSigningRestrictionKind kind;
  final String sourcePath;
  final String? detail;

  bool get blocksAdHocSigning =>
      kind == AppleSigningRestrictionKind.networkExtension ||
      kind == AppleSigningRestrictionKind.vpnApi ||
      kind == AppleSigningRestrictionKind.dnsProxy ||
      kind == AppleSigningRestrictionKind.hotspot;
}

/// Scans `.entitlements` and `project.pbxproj` for capabilities that need a real
/// Apple Developer Team signature (VPN, DNS Proxy, Network Extension, …).
class AppleSigningRequirementsProbe {
  AppleSigningRequirementsProbe._();

  static const List<String> _skipPathFragments = <String>[
    '/Pods/',
    '/.git/',
    '/build/',
    '/DerivedData/',
    '/.symlinks/',
  ];

  static const Map<String, AppleSigningRestrictionKind> _plistKeys =
      <String, AppleSigningRestrictionKind>{
    'com.apple.developer.networking.networkextension':
        AppleSigningRestrictionKind.networkExtension,
    'com.apple.developer.networking.vpn.api':
        AppleSigningRestrictionKind.vpnApi,
    'com.apple.developer.networking.dns-proxy':
        AppleSigningRestrictionKind.dnsProxy,
    'com.apple.developer.networking.HotspotConfiguration':
        AppleSigningRestrictionKind.hotspot,
    'com.apple.developer.associated-domains':
        AppleSigningRestrictionKind.associatedDomains,
    'aps-environment': AppleSigningRestrictionKind.push,
    'com.apple.developer.icloud-container-identifiers':
        AppleSigningRestrictionKind.icloud,
    'com.apple.security.application-groups':
        AppleSigningRestrictionKind.appGroups,
  };

  static Future<AppleSigningRequirementsReport> probe(String projectRoot) async {
    final List<AppleSigningRestrictionFinding> findings =
        <AppleSigningRestrictionFinding>[];
    final Directory root = Directory(projectRoot);
    if (!await root.exists()) {
      return AppleSigningRequirementsReport(
        projectRoot: projectRoot,
        findings: findings,
      );
    }
    try {
      await for (final FileSystemEntity ent in root.list(
        recursive: true,
        followLinks: false,
      )) {
        if (ent is! File) continue;
        final String p = ent.path;
        if (_shouldSkip(p)) continue;
        if (p.endsWith('.entitlements')) {
          await _scanEntitlementsFile(ent, findings);
        } else if (p.endsWith('project.pbxproj')) {
          await _scanPbxproj(ent, findings);
        }
      }
    } catch (_) {}
    return AppleSigningRequirementsReport(
      projectRoot: projectRoot,
      findings: _dedupe(findings),
    );
  }

  static bool _shouldSkip(String path) {
    for (final String frag in _skipPathFragments) {
      if (path.contains(frag)) return true;
    }
    return false;
  }

  static Future<void> _scanEntitlementsFile(
    File f,
    List<AppleSigningRestrictionFinding> findings,
  ) async {
    String text;
    try {
      text = await f.readAsString();
    } catch (_) {
      return;
    }
    final String lower = text.toLowerCase();
    if (lower.contains('packet-tunnel-provider') ||
        lower.contains('app-proxy-provider') ||
        lower.contains('dns-proxy') ||
        lower.contains('dns-settings') ||
        lower.contains('content-filter-provider')) {
      findings.add(AppleSigningRestrictionFinding(
        kind: AppleSigningRestrictionKind.networkExtension,
        sourcePath: f.path,
        detail: 'Network Extension capability',
      ));
    }
    for (final MapEntry<String, AppleSigningRestrictionKind> e
        in _plistKeys.entries) {
      if (text.contains(e.key)) {
        findings.add(AppleSigningRestrictionFinding(
          kind: e.value,
          sourcePath: f.path,
          detail: e.key,
        ));
      }
    }
  }

  static Future<void> _scanPbxproj(
    File f,
    List<AppleSigningRestrictionFinding> findings,
  ) async {
    String text;
    try {
      text = await f.readAsString();
    } catch (_) {
      return;
    }
    if (text.contains('com.apple.NetworkExtensions') ||
        text.contains('NetworkExtension') && text.contains('SystemCapabilities')) {
      findings.add(AppleSigningRestrictionFinding(
        kind: AppleSigningRestrictionKind.networkExtension,
        sourcePath: f.path,
        detail: 'Xcode Network Extensions capability',
      ));
    }
    final RegExp entRe = RegExp(
      r'CODE_SIGN_ENTITLEMENTS\s*=\s*([^;]+);',
    );
    for (final RegExpMatch m in entRe.allMatches(text)) {
      final String rel = m.group(1)!.trim().replaceAll('"', '');
      if (rel.toLowerCase().contains('network') ||
          rel.toLowerCase().contains('vpn') ||
          rel.toLowerCase().contains('proxy') ||
          rel.toLowerCase().contains('tunnel')) {
        findings.add(AppleSigningRestrictionFinding(
          kind: AppleSigningRestrictionKind.networkExtension,
          sourcePath: f.path,
          detail: 'entitlements: $rel',
        ));
      }
    }
  }

  static List<AppleSigningRestrictionFinding> _dedupe(
    List<AppleSigningRestrictionFinding> in_,
  ) {
    final Set<String> seen = <String>{};
    final List<AppleSigningRestrictionFinding> out =
        <AppleSigningRestrictionFinding>[];
    for (final AppleSigningRestrictionFinding f in in_) {
      final String key = '${f.kind.name}|${f.sourcePath}|${f.detail}';
      if (seen.add(key)) out.add(f);
    }
    return out;
  }
}

class AppleSigningRequirementsReport {
  const AppleSigningRequirementsReport({
    required this.projectRoot,
    required this.findings,
  });

  final String projectRoot;
  final List<AppleSigningRestrictionFinding> findings;

  bool get blocksAdHocSigning =>
      findings.any((AppleSigningRestrictionFinding f) => f.blocksAdHocSigning);

  bool get needsPaidDeveloperProgram =>
      blocksAdHocSigning;

  List<AppleSigningRestrictionFinding> get networkExtensionFindings =>
      findings
          .where((AppleSigningRestrictionFinding f) =>
              f.kind == AppleSigningRestrictionKind.networkExtension ||
              f.kind == AppleSigningRestrictionKind.vpnApi ||
              f.kind == AppleSigningRestrictionKind.dnsProxy)
          .toList();

  String koSummaryOneLine() {
    if (findings.isEmpty) {
      return '특수 Entitlement 없음 — 임시 서명(CODE_SIGN_IDENTITY=-) 가능';
    }
    if (blocksAdHocSigning) {
      final String names = networkExtensionFindings
          .map((AppleSigningRestrictionFinding f) => f.detail ?? f.kind.name)
          .take(2)
          .join(', ');
      return 'VPN/DNS/Network Extension 감지 — **유료 Developer Program + Xcode Team 서명** 필요'
          '${names.isEmpty ? '' : ' ($names)'}';
    }
    return 'App Group·iCloud 등 — Xcode **Automatically manage signing** 권장';
  }
}
