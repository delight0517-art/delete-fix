import 'dart:async';
import 'dart:io';

/// Before installing an app as a **sibling** (suffixed bundle id, both apps
/// coexist on the iPhone), check whether the app touches **shared cloud /
/// device backends** that the sibling would inherit. The current bundle-id
/// patch only changes `PRODUCT_BUNDLE_IDENTIFIER`; it does **not** rewrite
/// the entitlements, the Firebase config, or the App Group identifiers — so
/// the sibling app shares those backends with the production app and can
/// **wipe or overwrite** the user's data on first launch.
///
/// Use:
/// ```dart
/// final SiblingInstallSafetyReport r =
///     await SiblingInstallSafetyProbe.probe(projectRoot: rootDir);
/// if (r.severity != SiblingInstallRiskSeverity.none) {
///   // surface a confirm sheet
/// }
/// ```
class SiblingInstallSafetyProbe {
  SiblingInstallSafetyProbe._();

  static Future<SiblingInstallSafetyReport> probe({
    required String projectRoot,
  }) async {
    final String iosDir = '$projectRoot/ios';
    final List<SiblingInstallRiskFinding> findings =
        <SiblingInstallRiskFinding>[];

    await _scanEntitlements(iosDir, findings);
    await _scanFirebaseConfig(iosDir, findings);
    await _scanFlutterFirebaseImports(projectRoot, findings);
    await _scanInfoPlistCloudKit(iosDir, findings);
    await _scanKeychainAccessGroup(iosDir, findings);

    return SiblingInstallSafetyReport(
      projectRoot: projectRoot,
      findings: findings,
      probedAt: DateTime.now(),
    );
  }

  // ─── entitlements ────────────────────────────────────────────────────────

  static const List<String> _entitlementsCandidates = <String>[
    'Runner/Runner.entitlements',
    'Runner/RunnerProfile.entitlements',
    'Runner/RunnerDebug.entitlements',
    'Runner/RunnerRelease.entitlements',
    'Runner.entitlements',
  ];

  static Future<void> _scanEntitlements(
    String iosDir,
    List<SiblingInstallRiskFinding> findings,
  ) async {
    for (final String rel in _entitlementsCandidates) {
      final File f = File('$iosDir/$rel');
      if (!await f.exists()) continue;
      String text;
      try {
        text = await f.readAsString();
      } catch (_) {
        continue;
      }

      // App Groups → shared UserDefaults & file container
      final List<String> groups = _extractEntitlementArrayValues(
        text,
        keyName: 'com.apple.security.application-groups',
      );
      if (groups.isNotEmpty) {
        findings.add(SiblingInstallRiskFinding(
          kind: SiblingInstallRiskKind.appGroups,
          severity: SiblingInstallRiskSeverity.high,
          source: rel,
          identifiers: groups,
          koExplanation:
              '두 앱(원본·별도)이 같은 App Group 컨테이너(UserDefaults·파일)를 '
              '공유합니다. 별도 앱의 첫 실행이 컨테이너를 초기화하거나 '
              '덮어쓰면 원본 앱의 데이터가 사라질 수 있어요.',
        ));
      }

      // iCloud — CloudKit / Documents
      final List<String> icloudContainers = _extractEntitlementArrayValues(
        text,
        keyName: 'com.apple.developer.icloud-container-identifiers',
      );
      final List<String> icloudServices = _extractEntitlementArrayValues(
        text,
        keyName: 'com.apple.developer.icloud-services',
      );
      if (icloudContainers.isNotEmpty || icloudServices.isNotEmpty) {
        findings.add(SiblingInstallRiskFinding(
          kind: SiblingInstallRiskKind.iCloud,
          severity: SiblingInstallRiskSeverity.high,
          source: rel,
          identifiers: <String>[...icloudContainers, ...icloudServices],
          koExplanation:
              '두 앱이 같은 iCloud 컨테이너를 씁니다. 별도 앱이 다른 모델로 '
              '동기화하면 원본 앱의 iCloud 데이터가 덮어써집니다.',
        ));
      }

      // Ubiquity Key-Value Store (iCloud KVS — small settings/state sync)
      final String? kvStore = _extractEntitlementStringValue(
        text,
        keyName: 'com.apple.developer.ubiquity-kvstore-identifier',
      );
      if (kvStore != null) {
        findings.add(SiblingInstallRiskFinding(
          kind: SiblingInstallRiskKind.iCloudKeyValue,
          severity: SiblingInstallRiskSeverity.medium,
          source: rel,
          identifiers: <String>[kvStore],
          koExplanation:
              'iCloud Key-Value 저장소(NSUbiquitousKeyValueStore)를 두 앱이 공유합니다. '
              '설정·작은 상태가 서로 덮어써질 수 있어요.',
        ));
      }

      // CloudKit Containers explicit
      final List<String> cloudKit = _extractEntitlementArrayValues(
        text,
        keyName: 'com.apple.developer.icloud-container-development-container-identifiers',
      );
      if (cloudKit.isNotEmpty) {
        findings.add(SiblingInstallRiskFinding(
          kind: SiblingInstallRiskKind.cloudKit,
          severity: SiblingInstallRiskSeverity.high,
          source: rel,
          identifiers: cloudKit,
          koExplanation:
              'CloudKit 개발 컨테이너를 두 앱이 공유합니다. 별도 앱에서 쓰는 '
              '쿼리·미러링이 원본 데이터에 영향을 줄 수 있어요.',
        ));
      }
    }
  }

  // ─── Firebase ────────────────────────────────────────────────────────────

  static Future<void> _scanFirebaseConfig(
    String iosDir,
    List<SiblingInstallRiskFinding> findings,
  ) async {
    final File gsi = File('$iosDir/Runner/GoogleService-Info.plist');
    if (!await gsi.exists()) return;
    String text;
    try {
      text = await gsi.readAsString();
    } catch (_) {
      return;
    }
    final String? bundleId = _extractPlistStringForKey(text, 'BUNDLE_ID');
    final String? projectId = _extractPlistStringForKey(text, 'PROJECT_ID');
    final String? storageBucket =
        _extractPlistStringForKey(text, 'STORAGE_BUCKET');

    final List<String> ids = <String>[
      if (projectId != null) 'project=$projectId',
      if (bundleId != null) 'bundle=$bundleId',
      if (storageBucket != null) 'storage=$storageBucket',
    ];

    findings.add(SiblingInstallRiskFinding(
      kind: SiblingInstallRiskKind.firebase,
      severity: SiblingInstallRiskSeverity.high,
      source: 'Runner/GoogleService-Info.plist',
      identifiers: ids,
      koExplanation:
          'Firebase가 설정되어 있어요. 별도 앱도 같은 Firebase 프로젝트('
          '${projectId ?? "?"})에 같은 사용자로 로그인하면 Firestore·Auth·Storage가 '
          '공유됩니다. 별도 앱의 시작 코드가 데이터를 초기화/덮어쓰면 원본 앱의 '
          '데이터가 사라집니다. (GoogleService-Info.plist 의 BUNDLE_ID 는 그대로 '
          '두는 것이 안전 — 패치하면 Firebase 가 인식 못해 더 큰 문제가 생겨요.)',
    ));
  }

  static Future<void> _scanFlutterFirebaseImports(
    String projectRoot,
    List<SiblingInstallRiskFinding> findings,
  ) async {
    // Already flagged via GoogleService-Info.plist? Skip duplicate.
    if (findings
        .any((SiblingInstallRiskFinding f) =>
            f.kind == SiblingInstallRiskKind.firebase)) {
      return;
    }
    final Directory lib = Directory('$projectRoot/lib');
    if (!await lib.exists()) return;
    final List<String> hits = <String>[];
    try {
      await for (final FileSystemEntity ent
          in lib.list(recursive: true, followLinks: false)) {
        if (ent is! File) continue;
        if (!ent.path.endsWith('.dart')) continue;
        // Probe only the first ~8KB of each file to keep this fast.
        try {
          final RandomAccessFile raf = await ent.open();
          final List<int> bytes = await raf.read(8192);
          await raf.close();
          final String head = String.fromCharCodes(bytes);
          if (head.contains('cloud_firestore') ||
              head.contains('firebase_auth') ||
              head.contains('firebase_storage') ||
              head.contains('Firebase.initializeApp')) {
            hits.add(ent.path.split('/').sublist(
                  ent.path.split('/').length - 2,
                ).join('/'));
            if (hits.length >= 3) break;
          }
        } catch (_) {
          continue;
        }
      }
    } catch (_) {
      // Best-effort scan — ignore.
    }
    if (hits.isEmpty) return;
    findings.add(SiblingInstallRiskFinding(
      kind: SiblingInstallRiskKind.firebase,
      severity: SiblingInstallRiskSeverity.high,
      source: 'lib/ (Firebase imports)',
      identifiers: hits,
      koExplanation:
          'Dart 코드에서 Firebase(Firestore/Auth/Storage) 를 씁니다. '
          '별도 앱이 같은 Firebase 프로젝트의 같은 사용자로 로그인하면 데이터가 '
          '공유되어 덮어쓸 수 있습니다.',
    ));
  }

  // ─── CloudKit via Info.plist (NSUbiquitousContainers) ────────────────────

  static Future<void> _scanInfoPlistCloudKit(
    String iosDir,
    List<SiblingInstallRiskFinding> findings,
  ) async {
    final File info = File('$iosDir/Runner/Info.plist');
    if (!await info.exists()) return;
    String text;
    try {
      text = await info.readAsString();
    } catch (_) {
      return;
    }
    if (text.contains('NSUbiquitousContainers')) {
      findings.add(SiblingInstallRiskFinding(
        kind: SiblingInstallRiskKind.cloudKit,
        severity: SiblingInstallRiskSeverity.medium,
        source: 'Runner/Info.plist (NSUbiquitousContainers)',
        identifiers: const <String>[],
        koExplanation:
            'Info.plist 의 NSUbiquitousContainers 설정이 두 앱에서 같은 iCloud '
            'Documents 컨테이너를 가리킵니다.',
      ));
    }
  }

  // ─── Keychain Sharing ───────────────────────────────────────────────────

  static Future<void> _scanKeychainAccessGroup(
    String iosDir,
    List<SiblingInstallRiskFinding> findings,
  ) async {
    for (final String rel in _entitlementsCandidates) {
      final File f = File('$iosDir/$rel');
      if (!await f.exists()) continue;
      String text;
      try {
        text = await f.readAsString();
      } catch (_) {
        continue;
      }
      final List<String> groups = _extractEntitlementArrayValues(
        text,
        keyName: 'keychain-access-groups',
      );
      if (groups.isEmpty) continue;
      findings.add(SiblingInstallRiskFinding(
        kind: SiblingInstallRiskKind.keychainSharing,
        severity: SiblingInstallRiskSeverity.medium,
        source: rel,
        identifiers: groups,
        koExplanation:
            'Keychain Sharing 그룹을 두 앱이 공유합니다. 별도 앱이 로그인 상태 '
            '·토큰을 덮어쓰면 원본 앱이 로그아웃되거나 잘못된 계정으로 보일 수 '
            '있어요.',
      ));
      return; // dedupe — one entitlements file is enough
    }
  }

  // ─── tiny plist helpers ─────────────────────────────────────────────────

  /// Finds `<key>X</key>\s*<array>...</array>` and returns each `<string>...</string>`.
  static List<String> _extractEntitlementArrayValues(
    String plistText, {
    required String keyName,
  }) {
    final RegExp re = RegExp(
      '<key>${RegExp.escape(keyName)}</key>\\s*<array>([\\s\\S]*?)</array>',
    );
    final RegExpMatch? m = re.firstMatch(plistText);
    if (m == null) return const <String>[];
    final String inner = m.group(1) ?? '';
    final RegExp s = RegExp(r'<string>([\s\S]*?)</string>');
    return s
        .allMatches(inner)
        .map((RegExpMatch x) => (x.group(1) ?? '').trim())
        .where((String v) => v.isNotEmpty)
        .toList();
  }

  /// Finds `<key>X</key>\s*<string>...</string>`.
  static String? _extractEntitlementStringValue(
    String plistText, {
    required String keyName,
  }) {
    final RegExp re = RegExp(
      '<key>${RegExp.escape(keyName)}</key>\\s*<string>([\\s\\S]*?)</string>',
    );
    final RegExpMatch? m = re.firstMatch(plistText);
    return m?.group(1)?.trim();
  }

  static String? _extractPlistStringForKey(String text, String key) {
    final RegExp re = RegExp(
      '<key>${RegExp.escape(key)}</key>\\s*<string>([\\s\\S]*?)</string>',
    );
    return re.firstMatch(text)?.group(1)?.trim();
  }
}

enum SiblingInstallRiskKind {
  appGroups,
  iCloud,
  iCloudKeyValue,
  cloudKit,
  firebase,
  keychainSharing,
}

enum SiblingInstallRiskSeverity {
  none,
  low,
  medium,
  high;

  static SiblingInstallRiskSeverity max(
      SiblingInstallRiskSeverity a, SiblingInstallRiskSeverity b) {
    return a.index >= b.index ? a : b;
  }
}

class SiblingInstallRiskFinding {
  const SiblingInstallRiskFinding({
    required this.kind,
    required this.severity,
    required this.source,
    required this.identifiers,
    required this.koExplanation,
  });

  final SiblingInstallRiskKind kind;
  final SiblingInstallRiskSeverity severity;

  /// Where we saw it (e.g. `Runner/Runner.entitlements`).
  final String source;

  /// Concrete identifiers / hints (e.g. `group.com.x.y`, `project=memosky`).
  final List<String> identifiers;

  /// Plain-Korean explanation for the confirm sheet.
  final String koExplanation;

  String get koTitle {
    switch (kind) {
      case SiblingInstallRiskKind.appGroups:
        return 'App Group 공유';
      case SiblingInstallRiskKind.iCloud:
        return 'iCloud 컨테이너 공유';
      case SiblingInstallRiskKind.iCloudKeyValue:
        return 'iCloud Key-Value 공유';
      case SiblingInstallRiskKind.cloudKit:
        return 'CloudKit 컨테이너 공유';
      case SiblingInstallRiskKind.firebase:
        return 'Firebase 공유';
      case SiblingInstallRiskKind.keychainSharing:
        return 'Keychain Sharing';
    }
  }
}

class SiblingInstallSafetyReport {
  const SiblingInstallSafetyReport({
    required this.projectRoot,
    required this.findings,
    required this.probedAt,
  });

  final String projectRoot;
  final List<SiblingInstallRiskFinding> findings;
  final DateTime probedAt;

  SiblingInstallRiskSeverity get severity {
    SiblingInstallRiskSeverity s = SiblingInstallRiskSeverity.none;
    for (final SiblingInstallRiskFinding f in findings) {
      s = SiblingInstallRiskSeverity.max(s, f.severity);
    }
    return s;
  }

  bool get hasRisk => severity.index >= SiblingInstallRiskSeverity.medium.index;

  /// Stable hash of the detected risk set — used to suppress repeat warnings
  /// once the user has acknowledged the same risk set for the same project.
  String get fingerprint {
    final List<String> parts = findings
        .map((SiblingInstallRiskFinding f) =>
            '${f.kind.name}:${f.identifiers.join(",")}')
        .toList()
      ..sort();
    return parts.join('|');
  }
}
