import 'dart:io';

import 'deploy_track_store.dart';

/// `flutter build --build-name / --build-number` derived from project files.
class FlutterReleaseVersionFlags {
  const FlutterReleaseVersionFlags({
    required this.buildName,
    required this.buildNumber,
    required this.fullVersion,
  });

  final String buildName;
  final String buildNumber;
  final String fullVersion;
}

/// Result of scanning + optional auto-fix before a release build.
class FlutterVersionAlignResult {
  const FlutterVersionAlignResult({
    required this.flags,
    this.pubspecBefore,
    this.dartLabel,
    this.syncedPubspec = false,
    this.hadMismatch = false,
    this.buildNumberRegressed = false,
    this.lastDeployedVersionLabel,
  });

  final FlutterReleaseVersionFlags flags;
  final String? pubspecBefore;
  final String? dartLabel;
  final bool syncedPubspec;
  final bool hadMismatch;

  /// true면 이번에 빌드하려는 build-number 가 이 기기/플랫폼에 마지막으로 **성공
  /// 배포한** build-number 이하다 — 버전 파일(app_version.dart 등) 수정을 깜빡하고
  /// 재빌드한 흔한 실수(4VPN Firefox 확장의 stale-signed-XPI 게이트와 동일한 결).
  /// 호출부는 이게 true 면 빌드를 시작하지 말고 job 을 실패 처리해야 한다.
  final bool buildNumberRegressed;
  final String? lastDeployedVersionLabel;
}

int? _buildNumberOf(String? versionLabel) {
  if (versionLabel == null) return null;
  final RegExpMatch? m = RegExp(r'\+(\d+)$').firstMatch(versionLabel.trim());
  if (m == null) return null;
  return int.tryParse(m.group(1)!);
}

enum FlutterVersionPlatform { ios, macos }

/// Ensures `pubspec.yaml` matches [lib/core/app_version.dart] (or similar) and
/// returns flags for `flutter build`. **Mutates pubspec on mismatch** — no UI
/// confirmation (logged only).
Future<FlutterVersionAlignResult> ensureFlutterReleaseVersionsAligned({
  required String projectRoot,
  required FlutterVersionPlatform platform,
  required void Function(String line) log,
}) async {
  final String? pubspecVer = await _readPubspecVersion(projectRoot);
  final _DartVersion? dart = await _readDartAppVersion(projectRoot, platform);

  final FlutterReleaseVersionFlags flags = _pickBuildFlags(
    platform: platform,
    pubspec: pubspecVer,
    dart: dart,
  );

  final String canonical = flags.fullVersion;
  bool synced = false;
  bool mismatch = false;

  if (pubspecVer != null && pubspecVer != canonical) {
    mismatch = true;
    log(
      '▌ ⚠ 버전 MISMATCH: pubspec.yaml=`$pubspecVer` vs '
      '${dart?.sourceLabel ?? "앱 버전 파일"}=`$canonical`',
    );
    log(
      '▌ → 자동: pubspec.yaml 을 `$canonical` 로 맞춥니다. '
      '(flutter build 가 이 숫자를 plist에 넣습니다)',
    );
    synced = await _writePubspecVersion(projectRoot, canonical);
    if (synced) {
      log('▌ ✓ pubspec.yaml 동기화 완료');
    } else {
      log('▌ ⚠ pubspec.yaml 자동 수정 실패 — 빌드는 --build-name/--build-number 로 보정합니다');
    }
  } else if (pubspecVer == null && dart != null) {
    log('▌ pubspec에 version: 줄이 없어 `$canonical` 을 추가합니다.');
    synced = await _writePubspecVersion(projectRoot, canonical);
    if (synced) log('▌ ✓ pubspec.yaml 에 version 추가');
  } else if (dart != null && pubspecVer == canonical) {
    log('▌ ✓ pubspec ↔ 앱 버전 파일 일치: $canonical');
  } else {
    log('▌ 빌드 버전(pubspec): $canonical');
  }

  // "빌드번호가 업데이트마다 안 올라가는" 사고 방지 — 이 기기/플랫폼에 마지막으로
  // 성공 배포한 build-number 보다 커야만 빌드를 시작한다(4VPN Firefox 확장 stale-XPI
  // 게이트와 동일 패턴, 사용자 요청 2026-07-16). app_version.dart(또는 pubspec)
  // 수정을 깜빡하고 그대로 재빌드하면 여기서 잡힌다.
  final DeployPlatform? deployPlatform = platform == FlutterVersionPlatform.ios
      ? DeployPlatform.iphone
      : platform == FlutterVersionPlatform.macos
          ? DeployPlatform.mac
          : null;
  bool regressed = false;
  String? lastDeployed;
  if (deployPlatform != null) {
    await DeployTrackStore.instance.load();
    final DeployTrackRecord? record =
        DeployTrackStore.instance.getRecord(projectRoot, deployPlatform);
    if (record != null && record.lastDeploySuccess) {
      lastDeployed = record.lastDeployedVersionLabel;
      final int? lastBuild = _buildNumberOf(lastDeployed);
      final int? newBuild = _buildNumberOf(canonical);
      if (lastBuild != null && newBuild != null && newBuild <= lastBuild) {
        regressed = true;
        log(
          '▌ ❌ 빌드번호가 안 올라갔습니다: 마지막 성공 배포 `$lastDeployed` → '
          '이번 빌드 `$canonical`. 버전 파일(app_version.dart 또는 pubspec.yaml)의 '
          '빌드번호를 ${lastBuild + 1} 이상으로 올린 뒤 다시 시도하세요.',
        );
      }
    }
  }

  log(
    '▌ flutter build 플래그: --build-name=${flags.buildName} '
    '--build-number=${flags.buildNumber}',
  );

  return FlutterVersionAlignResult(
    flags: flags,
    pubspecBefore: pubspecVer,
    dartLabel: dart?.sourceLabel,
    syncedPubspec: synced,
    hadMismatch: mismatch,
    buildNumberRegressed: regressed,
    lastDeployedVersionLabel: lastDeployed,
  );
}

List<String> flutterIosReleaseBuildArgs(
  FlutterReleaseVersionFlags flags, {
  /// After `flutter pub get` + path patch, skip pub during build so
  /// `Generated.xcconfig` is not rewritten with the comma path.
  bool skipPubDuringBuild = false,
}) =>
    <String>[
      'build',
      'ios',
      '--release',
      if (skipPubDuringBuild) '--no-pub',
      '--build-name',
      flags.buildName,
      '--build-number',
      flags.buildNumber,
    ];

List<String> flutterMacosReleaseBuildArgs(FlutterReleaseVersionFlags flags) =>
    <String>[
      'build',
      'macos',
      '--release',
      '--build-name',
      flags.buildName,
      '--build-number',
      flags.buildNumber,
    ];

class _DartVersion {
  _DartVersion({
    required this.name,
    required this.number,
    required this.sourceLabel,
  });

  final String name;
  final int number;
  String get full => '$name+$number';
  final String sourceLabel;
}

Future<String?> _readPubspecVersion(String root) async {
  final File f = File('$root/pubspec.yaml');
  if (!await f.exists()) return null;
  try {
    for (final String line in await f.readAsLines()) {
      final String t = line.trimLeft();
      if (!t.startsWith('version:')) continue;
      final String v = t.substring(8).trim().replaceAll("'", '').replaceAll('"', '');
      if (v.isEmpty) return null;
      return v;
    }
  } catch (_) {}
  return null;
}

Future<bool> _writePubspecVersion(String root, String fullVersion) async {
  final File f = File('$root/pubspec.yaml');
  if (!await f.exists()) return false;
  try {
    final List<String> lines = await f.readAsLines();
    final RegExp verLine = RegExp(r'^(\s*)version:\s*.*$');
    int? idx;
    for (int i = 0; i < lines.length; i++) {
      if (verLine.hasMatch(lines[i])) {
        idx = i;
        break;
      }
    }
    final String newLine = 'version: $fullVersion';
    if (idx != null) {
      lines[idx] = newLine;
    } else {
      int insertAt = 0;
      for (int i = 0; i < lines.length; i++) {
        if (lines[i].trim().startsWith('name:')) {
          insertAt = i + 1;
          break;
        }
      }
      lines.insert(insertAt, newLine);
    }
    await f.writeAsString('${lines.join('\n')}\n');
    return true;
  } catch (_) {
    return false;
  }
}

Future<File?> _findAppVersionDart(String root) async {
  const List<String> fixed = <String>[
    'lib/core/app_version.dart',
    'lib/app_version.dart',
    'lib/config/app_version.dart',
  ];
  for (final String rel in fixed) {
    final File f = File('$root/$rel');
    if (await f.exists()) return f;
  }
  try {
    final Directory lib = Directory('$root/lib');
    if (!await lib.exists()) return null;
    await for (final FileSystemEntity e in lib.list(recursive: true)) {
      if (e is! File) continue;
      if (e.path.split('/').last == 'app_version.dart') return e;
    }
  } catch (_) {}
  return null;
}

Future<_DartVersion?> _readDartAppVersion(
  String root,
  FlutterVersionPlatform platform,
) async {
  final File? f = await _findAppVersionDart(root);
  if (f == null) return null;
  try {
    final String text = await f.readAsString();
    final String rel = f.path.replaceFirst('$root/', '');
    final _DartVersion? fromCombined = _parseCombinedLabels(text, rel, platform);
    if (fromCombined != null) return fromCombined;
    return _parseSeparateConstants(text, rel, platform);
  } catch (_) {
    return null;
  }
}

_DartVersion? _parseCombinedLabels(
  String text,
  String rel,
  FlutterVersionPlatform platform,
) {
  final List<String> keys = platform == FlutterVersionPlatform.ios
      ? <String>[
          'iosAppVersionLabel',
          'iosVersionLabel',
          'appVersionLabel',
          'macAppVersionLabel',
        ]
      : <String>[
          'macAppVersionLabel',
          'macVersionLabel',
          'appVersionLabel',
          'iosAppVersionLabel',
        ];
  final RegExp labeled = RegExp(
    '(?:${keys.join('|')})\\s*=\\s*[\'"](\\d+\\.\\d+\\.\\d+)\\+(\\d+)[\'"]',
  );
  final RegExpMatch? m = labeled.firstMatch(text);
  if (m != null) {
    return _DartVersion(
      name: m.group(1)!,
      number: int.parse(m.group(2)!),
      sourceLabel: '$rel (${m.group(0)!.split('=').first.trim()})',
    );
  }
  final RegExp anyCombined = RegExp(
    r'''['"](\d+\.\d+\.\d+)\+(\d+)['"]''',
  );
  final RegExpMatch? any = anyCombined.firstMatch(text);
  if (any != null) {
    return _DartVersion(
      name: any.group(1)!,
      number: int.parse(any.group(2)!),
      sourceLabel: rel,
    );
  }
  return null;
}

_DartVersion? _parseSeparateConstants(
  String text,
  String rel,
  FlutterVersionPlatform platform,
) {
  final List<(String verKey, String buildKey)> pairs =
      platform == FlutterVersionPlatform.ios
          ? <(String, String)>[
              ('iosAppVersion', 'iosAppBuildNumber'),
              ('iosVersion', 'iosBuildNumber'),
              ('appVersion', 'appBuildNumber'),
              ('macAppVersion', 'macAppBuildNumber'),
            ]
          : <(String, String)>[
              ('macAppVersion', 'macAppBuildNumber'),
              ('macVersion', 'macBuildNumber'),
              ('appVersion', 'appBuildNumber'),
              ('iosAppVersion', 'iosAppBuildNumber'),
            ];
  for (final (String verKey, String buildKey) in pairs) {
    final String? name = _stringConst(text, verKey);
    final int? build = _intConst(text, buildKey);
    if (name != null && build != null) {
      return _DartVersion(
        name: name,
        number: build,
        sourceLabel: '$rel ($verKey+$buildKey)',
      );
    }
  }
  return null;
}

String? _stringConst(String text, String key) {
  final RegExp re = RegExp(
    '$key\\s*=\\s*[\'"]([^\'"]+)[\'"]',
  );
  return re.firstMatch(text)?.group(1)?.trim();
}

int? _intConst(String text, String key) {
  final RegExp re = RegExp('$key\\s*=\\s*(\\d+)');
  final String? g = re.firstMatch(text)?.group(1);
  if (g == null) return null;
  return int.tryParse(g);
}

FlutterReleaseVersionFlags _pickBuildFlags({
  required FlutterVersionPlatform platform,
  required String? pubspec,
  required _DartVersion? dart,
}) {
  if (dart != null) {
    return FlutterReleaseVersionFlags(
      buildName: dart.name,
      buildNumber: '${dart.number}',
      fullVersion: dart.full,
    );
  }
  if (pubspec != null) {
    final RegExpMatch? m = RegExp(r'^([\d.]+)\+(\d+)$').firstMatch(pubspec.trim());
    if (m != null) {
      return FlutterReleaseVersionFlags(
        buildName: m.group(1)!,
        buildNumber: m.group(2)!,
        fullVersion: pubspec.trim(),
      );
    }
  }
  return const FlutterReleaseVersionFlags(
    buildName: '1.0.0',
    buildNumber: '1',
    fullVersion: '1.0.0+1',
  );
}
