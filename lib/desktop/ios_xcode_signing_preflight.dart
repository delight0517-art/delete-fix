import 'dart:io';

import 'ios_runner_bundle_patch.dart';
import 'native_apple_build.dart';

/// What is wrong with Xcode signing / bundle id before an iOS device build.
enum IosXcodeSigningIssueKind {
  missingDevelopmentTeam,
  placeholderBundleId,
  emptyBundleId,
}

class IosXcodeSigningIssue {
  const IosXcodeSigningIssue({
    required this.kind,
    this.bundleId,
    this.pbxprojPath,
  });

  final IosXcodeSigningIssueKind kind;
  final String? bundleId;
  final String? pbxprojPath;
}

/// Read-only audit of `project.pbxproj` (Flutter Runner or native Xcode).
class IosXcodeSigningAudit {
  const IosXcodeSigningAudit({
    required this.projectRoot,
    required this.pbxprojFile,
    required this.issues,
    this.mainBundleId,
    this.hasAnyDevelopmentTeam = false,
  });

  final String projectRoot;
  final File pbxprojFile;
  final List<IosXcodeSigningIssue> issues;
  final String? mainBundleId;

  /// At least one `DEVELOPMENT_TEAM = …` assignment exists in the file.
  final bool hasAnyDevelopmentTeam;

  bool get needsAutofix => issues.isNotEmpty;

  bool get missingTeam =>
      issues.any((IosXcodeSigningIssue i) =>
          i.kind == IosXcodeSigningIssueKind.missingDevelopmentTeam);

  bool get hasPlaceholderBundle =>
      issues.any((IosXcodeSigningIssue i) =>
          i.kind == IosXcodeSigningIssueKind.placeholderBundleId);
}

/// Scans pbxproj for Development Team + placeholder bundle IDs.
abstract final class IosXcodeSigningPreflight {
  IosXcodeSigningPreflight._();

  static final RegExp _teamRe = RegExp(
    r'DEVELOPMENT_TEAM\s*=\s*([A-Z0-9]{10})\s*;',
  );

  static final RegExp _placeholderBundleRe = RegExp(
    r'yourname|yourcompany|example\.com|com\.example\.|org\.example\.|'
    r'com\.company\.|template|\.YOUR\.|placeholder',
    caseSensitive: false,
  );

  /// True when [bundleId] is empty or still a Xcode template value.
  static bool isPlaceholderBundleId(String? bundleId) {
    final String id = (bundleId ?? '').trim();
    if (id.isEmpty) return true;
    if (_placeholderBundleRe.hasMatch(id)) return true;
    if (id.contains(r'${')) return true;
    return false;
  }

  /// Resolves the main iOS `project.pbxproj` for [projectRoot].
  static Future<File?> resolveMainPbxproj(
    String projectRoot, {
    String? productNameHint,
  }) async {
    final String root = projectRoot.trim();
    final File flutterRunner = File(
      '$root/ios/Runner.xcodeproj/project.pbxproj',
    );
    if (await flutterRunner.exists()) return flutterRunner;

    final NativeXcodeLayout? layout = discoverNativeXcodeLayout(root);
    if (layout == null) return null;
    return resolveNativeMainPbxproj(
      layout: layout,
      productNameHint: productNameHint,
    );
  }

  static Future<IosXcodeSigningAudit> auditProject(
    String projectRoot, {
    String? productNameHint,
  }) async {
    final String root = projectRoot.trim();
    final File? pbx = await resolveMainPbxproj(
      root,
      productNameHint: productNameHint,
    );
    if (pbx == null) {
      return IosXcodeSigningAudit(
        projectRoot: root,
        pbxprojFile: File('$root/ios/Runner.xcodeproj/project.pbxproj'),
        issues: const <IosXcodeSigningIssue>[
          IosXcodeSigningIssue(kind: IosXcodeSigningIssueKind.emptyBundleId),
        ],
      );
    }
    return auditPbxproj(root, pbx);
  }

  static Future<IosXcodeSigningAudit> auditPbxproj(
    String projectRoot,
    File pbxprojFile,
  ) async {
    final List<IosXcodeSigningIssue> issues = <IosXcodeSigningIssue>[];
    String? mainBundle;
    var hasTeam = false;

    if (!await pbxprojFile.exists()) {
      return IosXcodeSigningAudit(
        projectRoot: projectRoot,
        pbxprojFile: pbxprojFile,
        issues: const <IosXcodeSigningIssue>[
          IosXcodeSigningIssue(kind: IosXcodeSigningIssueKind.emptyBundleId),
        ],
      );
    }

    final String text = await pbxprojFile.readAsString();
    hasTeam = _teamRe.hasMatch(text);
    mainBundle = await readBundleIdFromPbxproj(pbxprojFile);

    if (!hasTeam) {
      issues.add(IosXcodeSigningIssue(
        kind: IosXcodeSigningIssueKind.missingDevelopmentTeam,
        pbxprojPath: pbxprojFile.path,
      ));
    }

    if (mainBundle == null || mainBundle.trim().isEmpty) {
      issues.add(IosXcodeSigningIssue(
        kind: IosXcodeSigningIssueKind.emptyBundleId,
        pbxprojPath: pbxprojFile.path,
      ));
    } else if (isPlaceholderBundleId(mainBundle)) {
      issues.add(IosXcodeSigningIssue(
        kind: IosXcodeSigningIssueKind.placeholderBundleId,
        bundleId: mainBundle,
        pbxprojPath: pbxprojFile.path,
      ));
    }

    return IosXcodeSigningAudit(
      projectRoot: projectRoot,
      pbxprojFile: pbxprojFile,
      issues: issues,
      mainBundleId: mainBundle,
      hasAnyDevelopmentTeam: hasTeam,
    );
  }

  /// `com.{user}.{slug}` from folder name when pbxproj still has a template id.
  static String suggestBundleId({
    required String projectRoot,
    String? productNameHint,
  }) {
    final String? hint = productNameHint?.trim();
    final String folder = hint != null && hint.isNotEmpty
        ? hint
        : projectRoot.split('/').last;
    final String slug = _slugify(folder);
    final String user = _macUserSlug();
    if (user.isEmpty) return 'com.deletefix.$slug';
    return 'com.$user.$slug';
  }

  static String _macUserSlug() {
    final String raw = (Platform.environment['USER'] ??
            Platform.environment['LOGNAME'] ??
            '')
        .trim()
        .toLowerCase();
    if (raw.isEmpty) return '';
    final StringBuffer b = StringBuffer();
    for (final int c in raw.codeUnits) {
      if ((c >= 97 && c <= 122) || (c >= 48 && c <= 57)) {
        b.writeCharCode(c);
      }
    }
    return b.toString();
  }

  static String _slugify(String name) {
    final String lower = name.trim().toLowerCase();
    if (lower.isEmpty) return 'app';
    final StringBuffer b = StringBuffer();
    for (final int c in lower.codeUnits) {
      if ((c >= 97 && c <= 122) || (c >= 48 && c <= 57)) {
        b.writeCharCode(c);
      } else if (c == 45 || c == 95) {
        b.writeCharCode(c);
      }
    }
    final String s = b.toString();
    return s.isEmpty ? 'app' : s;
  }
}
