import 'dart:io';

import 'package:flutter/material.dart';

import 'app_build_identity.dart';

/// One Delete Fix bundle's version metadata (macOS Info.plist).
class DeleteFixBundleVersion {
  const DeleteFixBundleVersion({
    required this.version,
    required this.buildNumber,
    required this.sourceLabel,
  });

  final String version;
  final String buildNumber;
  final String sourceLabel;

  String get versionPlusBuild => '$version+$buildNumber';

  int? get buildNumberInt => int.tryParse(buildNumber);
}

/// Compares the **running** app with `/Applications` and the last repo release
/// build before starting `build_release.sh`.
class SelfBuildVersionCheck {
  SelfBuildVersionCheck._();

  static const String applicationsBundlePath =
      '/Applications/Delete Fix.app/Contents/Info.plist';

  static String repoReleasePlistPath(String repoRoot) =>
      '$repoRoot/build/macos/Build/Products/Release/Delete Fix.app/Contents/Info.plist';

  /// Loads [PackageInfo] for the running process.
  static DeleteFixBundleVersion runningVersion() {
    final AppBuildIdentity id = AppBuildIdentity.instance;
    return DeleteFixBundleVersion(
      version: id.version,
      buildNumber: id.buildNumber,
      sourceLabel: '지금 실행 중',
    );
  }

  static Future<SelfBuildCompareResult> compare(String repoRoot) async {
    await AppBuildIdentity.instance.ensureLoaded();
    final DeleteFixBundleVersion running = runningVersion();
    final DeleteFixBundleVersion? applications =
        await readBundleVersion(applicationsBundlePath, 'Applications');
    final DeleteFixBundleVersion? repoArtifact = await readBundleVersion(
      repoReleasePlistPath(repoRoot),
      '소스 빌드 산출물',
    );
    final String? pubspecVersion = await readPubspecVersionLine(repoRoot);

    return SelfBuildCompareResult(
      running: running,
      applications: applications,
      repoArtifact: repoArtifact,
      pubspecVersion: pubspecVersion,
    );
  }

  static Future<DeleteFixBundleVersion?> readBundleVersion(
    String plistPath,
    String sourceLabel,
  ) async {
    if (!Platform.isMacOS) return null;
    final File f = File(plistPath);
    if (!await f.exists()) return null;
    final String? version = await _plistString(plistPath, 'CFBundleShortVersionString');
    final String? build = await _plistString(plistPath, 'CFBundleVersion');
    if (version == null || build == null) return null;
    return DeleteFixBundleVersion(
      version: version,
      buildNumber: build,
      sourceLabel: sourceLabel,
    );
  }

  static Future<String?> readPubspecVersionLine(String repoRoot) async {
    try {
      final File pubspec = File('$repoRoot/pubspec.yaml');
      if (!await pubspec.exists()) return null;
      final RegExp re = RegExp(r'^version:\s*(\S+)', multiLine: true);
      final RegExpMatch? m = re.firstMatch(await pubspec.readAsString());
      if (m == null) return null;
      final String raw = m.group(1)!;
      return raw.split('+').first;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _plistString(String plistPath, String key) async {
    try {
      final ProcessResult r = await Process.run(
        '/usr/libexec/PlistBuddy',
        <String>['-c', 'Print :$key', plistPath],
        runInShell: false,
      );
      if (r.exitCode != 0) return null;
      final String v = r.stdout.toString().trim();
      return v.isEmpty ? null : v;
    } catch (_) {
      return null;
    }
  }
}

enum SelfBuildFreshness {
  /// Running build matches /Applications; no newer repo artifact.
  alreadyLatest,

  /// Running binary is older than /Applications (e.g. debug / stale copy).
  runningOlderThanInstalled,

  /// A newer release exists in repo or Applications than this process.
  newerBuildAvailable,

  /// Could not read /Applications — still allow build with warning.
  unknown,
}

class SelfBuildCompareResult {
  const SelfBuildCompareResult({
    required this.running,
    this.applications,
    this.repoArtifact,
    this.pubspecVersion,
  });

  final DeleteFixBundleVersion running;
  final DeleteFixBundleVersion? applications;
  final DeleteFixBundleVersion? repoArtifact;
  final String? pubspecVersion;

  SelfBuildFreshness get freshness {
    final int? runN = running.buildNumberInt;
    final int? appN = applications?.buildNumberInt;
    final int? repoN = repoArtifact?.buildNumberInt;

    if (applications == null || runN == null || appN == null) {
      return SelfBuildFreshness.unknown;
    }

    if (runN < appN) {
      return SelfBuildFreshness.runningOlderThanInstalled;
    }

    if (repoN != null && repoN > runN) {
      return SelfBuildFreshness.newerBuildAvailable;
    }

    if (appN > runN) {
      return SelfBuildFreshness.newerBuildAvailable;
    }

    if (runN == appN && (repoN == null || repoN <= runN)) {
      if (pubspecVersion != null && pubspecVersion != running.version) {
        return SelfBuildFreshness.newerBuildAvailable;
      }
      return SelfBuildFreshness.alreadyLatest;
    }

    return SelfBuildFreshness.unknown;
  }

  bool get shouldOfferSkip => freshness == SelfBuildFreshness.alreadyLatest;

  String summaryKo() {
    final StringBuffer b = StringBuffer();
    b.writeln('실행 중: ${running.versionPlusBuild}');
    if (applications != null) {
      b.writeln('${applications!.sourceLabel}: ${applications!.versionPlusBuild}');
    } else {
      b.writeln('Applications: (읽지 못함)');
    }
    if (repoArtifact != null) {
      b.writeln('${repoArtifact!.sourceLabel}: ${repoArtifact!.versionPlusBuild}');
    }
    return b.toString().trimRight();
  }

  String headlineKo() {
    switch (freshness) {
      case SelfBuildFreshness.alreadyLatest:
        return '이미 최신 빌드입니다';
      case SelfBuildFreshness.runningOlderThanInstalled:
        return '다른 복사본이 실행 중일 수 있어요';
      case SelfBuildFreshness.newerBuildAvailable:
        return '더 새로운 빌드가 있어요';
      case SelfBuildFreshness.unknown:
        return '빌드 전 확인';
    }
  }

  String bodyKo() {
    switch (freshness) {
      case SelfBuildFreshness.alreadyLatest:
        return '지금 쓰는 Delete Fix가 /Applications 설치본과 같습니다. '
            '다시 빌드하지 않아도 됩니다.\n\n'
            '그래도 소스를 다시 컴파일·설치하려면 아래 「그래도 빌드」를 누르세요.';
      case SelfBuildFreshness.runningOlderThanInstalled:
        return '실행 중인 빌드(${running.versionPlusBuild})가 '
            '/Applications(${applications?.versionPlusBuild})보다 낮습니다.\n\n'
            '먼저 Applications 또는 바탕화면 「Delete Fix (Mac version)」으로 '
            '앱을 다시 여는 것을 권장합니다. 그래도 스크립트 빌드를 진행할 수 있습니다.';
      case SelfBuildFreshness.newerBuildAvailable:
        return '소스 쪽에 더 새로운 빌드 산출물이 있거나 버전이 달라 보입니다. '
            '재빌드하면 /Applications 에 최신이 설치됩니다.';
      case SelfBuildFreshness.unknown:
        return '설치 경로를 확인하지 못했습니다. 계속하면 '
            'scripts/build_release.sh 를 실행합니다.';
    }
  }
}

/// Dialog: skip when already latest, or proceed on confirm.
Future<bool> showSelfBuildVersionDialog(
  BuildContext context,
  SelfBuildCompareResult compare,
) async {
  final bool? proceed = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) {
      final bool latest = compare.shouldOfferSkip;
      return AlertDialog(
        icon: Icon(
          latest ? Icons.verified_rounded : Icons.info_outline_rounded,
          color: latest ? Colors.green.shade700 : Colors.lightBlue.shade700,
        ),
        title: Text(compare.headlineKo()),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(compare.bodyKo()),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  compare.summaryKo(),
                  style: TextStyle(
                    fontFamily: 'Menlo',
                    fontSize: 11,
                    color: Colors.grey.shade900,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(latest ? '닫기' : '취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(latest ? '그래도 빌드' : '빌드 진행'),
          ),
        ],
      );
    },
  );
  return proceed ?? false;
}
