import 'dart:io';

/// Reads the first `PRODUCT_BUNDLE_IDENTIFIER` from Flutter's
/// `ios/Runner.xcodeproj/project.pbxproj` (same heuristic as the UI).
Future<String?> readFlutterIosRunnerBundleId(String projectRoot) async {
  final File pbx = File('$projectRoot/ios/Runner.xcodeproj/project.pbxproj');
  return readBundleIdFromPbxproj(pbx);
}

/// Suffix on the **last** bundle-id segment (e.g. `IsleDeviceActivityMonitor`).
final RegExp _extensionLastSegmentSuffixRe = RegExp(
  r'(Extension|Service|Widget|Monitor|Report|ContentBlocker|Blocker|'
  r'Notification|Share|DeviceActivity|ScreenTime|dnsproxy|Appex|Tests|UITests)$',
  caseSensitive: false,
);

/// Last segment names that indicate an App Extension / widget target — not the
/// main Flutter Runner app bundle id.
bool bundleIdLooksLikeExtensionTarget(String bundleId) {
  final String id = bundleId.trim();
  if (id.isEmpty) return false;
  final String last = id.split('.').last;
  if (_extensionLastSegmentSuffixRe.hasMatch(last)) return true;
  final String lastLower = last.toLowerCase();
  if (lastLower == 'widget' || lastLower == 'appex') return true;
  return lastLower == 'test' || lastLower.endsWith('tests');
}

/// All concrete `PRODUCT_BUNDLE_IDENTIFIER` literals in a pbxproj.
Set<String> extractConcreteBundleIdsFromPbxText(String text) {
  final Set<String> out = <String>{};
  for (final RegExpMatch m in RegExp(
    r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*([^;]+);',
  ).allMatches(text)) {
    final String id = m.group(1)!.trim().replaceAll('"', '');
    if (id.isEmpty) continue;
    if (id.contains(r'${')) continue;
    if (id.startsWith('org.cocoapods.')) continue;
    out.add(id);
  }
  return out;
}

/// Picks the main **app** bundle id (not widget/VPN/appex) from pbxproj contents.
String? resolveMainAppBundleIdFromPbxText(String text) {
  final Set<String> ids = extractConcreteBundleIdsFromPbxText(text);
  if (ids.isEmpty) return null;

  final List<String> mains = ids
      .where((String id) => !bundleIdLooksLikeExtensionTarget(id))
      .toList();
  if (mains.isEmpty) return null;
  if (mains.length == 1) return mains.single;

  String? best;
  var bestScore = -1;
  for (final String candidate in mains) {
    var score = 0;
    for (final String other in ids) {
      if (other == candidate) continue;
      if (other.startsWith('$candidate.')) score++;
    }
    if (score > bestScore ||
        (score == bestScore &&
            best != null &&
            candidate.length < best.length) ||
        (score == bestScore && best == null)) {
      best = candidate;
      bestScore = score;
    }
  }
  return best ?? mains.reduce(
        (String a, String b) => a.length <= b.length ? a : b,
      );
}

Future<String?> resolveMainAppBundleIdFromPbxproj(File pbxprojFile) async {
  if (!await pbxprojFile.exists()) return null;
  try {
    final String text = await pbxprojFile.readAsString();
    return resolveMainAppBundleIdFromPbxText(text);
  } on FileSystemException {
    return null;
  }
}

/// When UI passes a widget/extension bundle id, normalize to the main app id.
Future<String> normalizeBundleIdForIosMainBuild({
  required String bundleIdentifierHint,
  required String projectRoot,
}) async {
  final String hint = bundleIdentifierHint.trim();
  if (hint.isEmpty) return hint;
  if (!bundleIdLooksLikeExtensionTarget(hint)) return hint;

  final File pbx = File('$projectRoot/ios/Runner.xcodeproj/project.pbxproj');
  final String? fromPbx = await resolveMainAppBundleIdFromPbxproj(pbx);
  if (fromPbx != null && fromPbx.isNotEmpty) return fromPbx;

  final List<String> parts = hint.split('.');
  if (parts.length > 2 && bundleIdLooksLikeExtensionTarget(hint)) {
    return parts.sublist(0, parts.length - 1).join('.');
  }
  return hint;
}

/// Reads the main app bundle id from any `project.pbxproj`.
Future<String?> readBundleIdFromPbxproj(File pbxprojFile) async {
  if (!await pbxprojFile.exists()) return null;
  try {
    final String text = await pbxprojFile.readAsString();
    final String? main = resolveMainAppBundleIdFromPbxText(text);
    if (main != null && main.isNotEmpty) return main;

    for (final String id in extractConcreteBundleIdsFromPbxText(text)) {
      if (bundleIdLooksLikeExtensionTarget(id)) continue;
      if (id.endsWith('.RunnerTests')) continue;
      return id;
    }
  } on FileSystemException {
    return null;
  }
  return null;
}

/// Plan for a one-off sibling bundle id patch (avoids double `.suffix.suffix`).
class SiblingBundleIdPatchPlan {
  const SiblingBundleIdPatchPlan({
    required this.buildBundleId,
    this.oldIdForPatch,
    this.newIdForPatch,
  });

  /// Bundle id to build / install / launch after patching (or as-is).
  final String buildBundleId;

  /// When both set, rewrite pbxproj from [oldIdForPatch] → [newIdForPatch].
  final String? oldIdForPatch;
  final String? newIdForPatch;

  bool get needsFilePatch =>
      oldIdForPatch != null &&
      newIdForPatch != null &&
      oldIdForPatch != newIdForPatch;
}

/// Computes patch targets from **current** pbxproj contents (not stale UI reads).
SiblingBundleIdPatchPlan planSiblingBundleIdPatch({
  required String currentInPbx,
  required String suffixSegment,
  String? hintBundleId,
}) {
  final String suffix = suffixSegment.trim();
  final String target = _targetSiblingBundleId(
    currentInPbx: currentInPbx.trim(),
    suffix: suffix,
    hintBundleId: hintBundleId?.trim(),
  );

  if (currentInPbx.trim() == target) {
    return SiblingBundleIdPatchPlan(buildBundleId: target);
  }

  return SiblingBundleIdPatchPlan(
    buildBundleId: target,
    oldIdForPatch: currentInPbx.trim(),
    newIdForPatch: target,
  );
}

String _targetSiblingBundleId({
  required String currentInPbx,
  required String suffix,
  required String? hintBundleId,
}) {
  final String normalizedCurrent =
      _stripAllTrailingSuffix(currentInPbx.trim(), suffix);
  final String? fromHint = hintBundleId != null && hintBundleId.isNotEmpty
      ? _stripAllTrailingSuffix(hintBundleId.trim(), suffix)
      : null;
  final String base = fromHint ?? normalizedCurrent;
  final String tail = '.$suffix';
  if (base.endsWith(tail)) return base;
  return '$base$tail';
}

/// Removes repeated `.$suffix` tails (`.dfbeta.dfbeta` / manual edits).
String _stripAllTrailingSuffix(String bundleId, String suffix) {
  if (bundleId.isEmpty || suffix.isEmpty) return bundleId;
  final String tail = '.$suffix';
  var id = bundleId;
  while (id.endsWith(tail)) {
    id = id.substring(0, id.length - tail.length);
  }
  return id;
}

/// True when bundle id has the same sibling segment twice in a row.
bool bundleIdLooksLikeDoubledSiblingSuffix(String bundleId, String suffix) {
  if (suffix.isEmpty) return false;
  final String tail = '.$suffix';
  return bundleId.contains('$tail$tail');
}

/// Replaces `PRODUCT_BUNDLE_IDENTIFIER` assignments equal to [oldId].
Future<bool> applyExactRunnerBundleIdPatch({
  required File pbxprojFile,
  required String oldId,
  required String newId,
}) async {
  if (!await pbxprojFile.exists()) return false;
  if (oldId == newId) return true;
  final String text = await pbxprojFile.readAsString();
  final String next = _replaceBundleIdInPbxText(text, oldId, newId);
  if (next == text) return false;
  await pbxprojFile.writeAsString(next, flush: true);
  return true;
}

/// Result of patching every app/extension target that shares [baseBundleId].
class FamilyBundleIdPatchResult {
  const FamilyBundleIdPatchResult({
    required this.patchedIds,
    required this.unchanged,
  });

  final List<String> patchedIds;
  final int unchanged;

  bool get changed => patchedIds.isNotEmpty;
}

/// Patches Runner **and** embedded targets (Share, VPN, Widget, …) so each
/// extension id is prefixed under the sibling parent bundle id.
Future<FamilyBundleIdPatchResult> applyFamilySiblingBundleIdPatch({
  required File pbxprojFile,
  required String baseBundleId,
  required String newBaseBundleId,
}) async {
  if (!await pbxprojFile.exists()) {
    return const FamilyBundleIdPatchResult(patchedIds: <String>[], unchanged: 0);
  }
  if (baseBundleId == newBaseBundleId) {
    return const FamilyBundleIdPatchResult(patchedIds: <String>[], unchanged: 0);
  }
  final String text = await pbxprojFile.readAsString();
  final Set<String> ids = _extractConcreteBundleIds(text);
  final Map<String, String> remap = <String, String>{};
  for (final String id in ids) {
    if (id == baseBundleId) {
      remap[id] = newBaseBundleId;
    } else if (id.startsWith('$baseBundleId.')) {
      remap[id] = '$newBaseBundleId${id.substring(baseBundleId.length)}';
    }
  }
  if (remap.isEmpty) {
    return FamilyBundleIdPatchResult(patchedIds: <String>[], unchanged: ids.length);
  }
  var out = text;
  final List<String> oldIds = remap.keys.toList()
    ..sort((String a, String b) => b.length.compareTo(a.length));
  for (final String oldId in oldIds) {
    out = _replaceBundleIdInPbxText(out, oldId, remap[oldId]!);
  }
  if (out == text) {
    return FamilyBundleIdPatchResult(patchedIds: <String>[], unchanged: ids.length);
  }
  await pbxprojFile.writeAsString(out, flush: true);
  return FamilyBundleIdPatchResult(
    patchedIds: remap.entries
        .map((MapEntry<String, String> e) => '${e.key} → ${e.value}')
        .toList(),
    unchanged: ids.length - remap.length,
  );
}

Set<String> _extractConcreteBundleIds(String pbxText) {
  final Set<String> out = <String>{};
  for (final RegExpMatch m in RegExp(
    r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*([^;]+);',
  ).allMatches(pbxText)) {
    final String raw = m.group(1)!.trim().replaceAll('"', '');
    if (raw.isEmpty) continue;
    if (raw.contains(r'${')) continue;
    if (raw.startsWith('org.cocoapods.')) continue;
    out.add(raw);
  }
  return out;
}

String _replaceBundleIdInPbxText(String text, String oldId, String newId) {
  var out = text
      .replaceAll(
        'PRODUCT_BUNDLE_IDENTIFIER = $oldId;',
        'PRODUCT_BUNDLE_IDENTIFIER = $newId;',
      )
      .replaceAll(
        'PRODUCT_BUNDLE_IDENTIFIER = "$oldId";',
        'PRODUCT_BUNDLE_IDENTIFIER = $newId;',
      );
  if (out == text) {
    final RegExp re = RegExp(
      r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*("?)' +
          RegExp.escape(oldId) +
          r'\1\s*;',
    );
    out = text.replaceAllMapped(re, (Match m) {
      return 'PRODUCT_BUNDLE_IDENTIFIER = $newId;';
    });
  }
  return out;
}

/// Backs up [pbxprojFile] once, applies a sibling bundle id, runs [work],
/// then restores the backup in a `finally` block.
Future<T> withPbxprojSiblingBundleId<T>({
  required File pbxprojFile,
  required String baseBundleId,
  required String suffixSegment,
  required Future<T> Function(String patchedBundleId) work,
  void Function(String line)? log,
}) async {
  final String? current = await readBundleIdFromPbxproj(pbxprojFile);
  if (current == null || current.isEmpty) {
    throw StateError('bundle_id_patch_unreadable');
  }

  final SiblingBundleIdPatchPlan plan = planSiblingBundleIdPatch(
    currentInPbx: current,
    suffixSegment: suffixSegment,
    hintBundleId: baseBundleId,
  );
  final String familyBase = _stripAllTrailingSuffix(
    baseBundleId.trim().isNotEmpty ? baseBundleId.trim() : current,
    suffixSegment,
  );

  if (bundleIdLooksLikeDoubledSiblingSuffix(current, suffixSegment)) {
    log?.call(
      '▌ 자동 복구: 번들 ID에 접미사 `.$suffixSegment` 가 **두 번** 붙어 있었어요 — '
      '한 번만 쓰도록 정리합니다.',
    );
  }

  if (!plan.needsFilePatch) {
    log?.call(
      '▌ ✓ 번들 ID가 이미 `${plan.buildBundleId}` 입니다 — '
      'project.pbxproj 패치 생략',
    );
    return work(plan.buildBundleId);
  }

  final File backup = File('${pbxprojFile.path}.deletefixbak');
  bool wroteBackup = false;
  try {
    if (await backup.exists()) {
      await backup.delete();
    }
    await pbxprojFile.copy(backup.path);
    wroteBackup = true;

    final FamilyBundleIdPatchResult family = await applyFamilySiblingBundleIdPatch(
      pbxprojFile: pbxprojFile,
      baseBundleId: familyBase,
      newBaseBundleId: plan.buildBundleId,
    );
    if (!family.changed) {
      final bool exactOk = await applyExactRunnerBundleIdPatch(
        pbxprojFile: pbxprojFile,
        oldId: plan.oldIdForPatch!,
        newId: plan.newIdForPatch!,
      );
      if (!exactOk) {
        final String? reread = await readBundleIdFromPbxproj(pbxprojFile);
        if (reread == plan.buildBundleId) {
          log?.call('▌ ✓ 번들 ID 재확인: 이미 목표 ID (`$reread`)');
          return work(plan.buildBundleId);
        }
        throw StateError('bundle_id_patch_no_match');
      }
      log?.call(
        '▌ ✓ 번들 ID 패치: `${plan.oldIdForPatch}` → `${plan.newIdForPatch}`',
      );
    } else {
      log?.call(
        '▌ ✓ 번들 ID 패밀리 패치 (${family.patchedIds.length}개 타깃 — '
        '앱 확장·Share/VPN 포함)',
      );
      for (final String line in family.patchedIds.take(6)) {
        log?.call('▌   · $line');
      }
      if (family.patchedIds.length > 6) {
        log?.call('▌   · … 외 ${family.patchedIds.length - 6}개');
      }
    }
    return await work(plan.buildBundleId);
  } finally {
    if (wroteBackup && await backup.exists()) {
      try {
        await backup.copy(pbxprojFile.path);
        await backup.delete();
      } catch (_) {}
    }
  }
}

/// Flutter Runner iOS target — same as [withPbxprojSiblingBundleId] on
/// `ios/Runner.xcodeproj/project.pbxproj`.
Future<T> withFlutterIosSiblingBundleId<T>({
  required String projectRoot,
  required String baseBundleId,
  required String suffixSegment,
  required Future<T> Function(String patchedBundleId) work,
  void Function(String line)? log,
}) async {
  final File pbx = File('$projectRoot/ios/Runner.xcodeproj/project.pbxproj');
  return withPbxprojSiblingBundleId<T>(
    pbxprojFile: pbx,
    baseBundleId: baseBundleId,
    suffixSegment: suffixSegment,
    work: work,
    log: log,
  );
}

/// Validates a bundle id suffix segment (letters/digits only, short).
/// Base bundle id before a sibling suffix (for family patching).
String siblingPatchFamilyBase(String bundleId, String suffixSegment) =>
    _stripAllTrailingSuffix(bundleId.trim(), suffixSegment.trim());

bool isValidSiblingBundleSuffix(String s) {
  final String t = s.trim();
  return RegExp(r'^[a-zA-Z][a-zA-Z0-9]{0,23}$').hasMatch(t);
}

bool failureMessageLooksLikeBundleIdPatchNoMatch(Object error) {
  return error is StateError &&
      error.message == 'bundle_id_patch_no_match';
}

/// Result of normalizing extension bundle IDs under a parent app bundle ID.
class EmbeddedBundlePrefixPatchResult {
  const EmbeddedBundlePrefixPatchResult({
    required this.parentBundleId,
    required this.patchedIds,
    required this.unchanged,
  });

  final String parentBundleId;
  final List<String> patchedIds;
  final int unchanged;

  bool get changed => patchedIds.isNotEmpty;
}

/// Fixes Xcode "Embedded binary's bundle identifier is not prefixed …" by
/// ensuring extension-like bundle IDs are prefixed with [parentBundleId].
Future<EmbeddedBundlePrefixPatchResult> applyEmbeddedBundlePrefixFix({
  required File pbxprojFile,
  required String parentBundleId,
}) async {
  if (!await pbxprojFile.exists()) {
    return EmbeddedBundlePrefixPatchResult(
      parentBundleId: parentBundleId,
      patchedIds: const <String>[],
      unchanged: 0,
    );
  }
  final String parent = parentBundleId.trim();
  if (parent.isEmpty) {
    return EmbeddedBundlePrefixPatchResult(
      parentBundleId: parentBundleId,
      patchedIds: const <String>[],
      unchanged: 0,
    );
  }

  final String text = await pbxprojFile.readAsString();
  final Set<String> ids = _extractConcreteBundleIds(text);
  final Map<String, String> remap = <String, String>{};

  bool looksExtensionId(String id) {
    final String last = id.split('.').last;
    return RegExp(
      r'(Extension|Service|Widget|Monitor|Report|ContentBlocker|'
      r'Notification|Share|DeviceActivity|dnsproxy)$',
      caseSensitive: false,
    ).hasMatch(last);
  }

  for (final String id in ids) {
    if (!looksExtensionId(id)) continue;
    if (id.startsWith('$parent.')) continue;
    final String last = id.split('.').last;
    remap[id] = '$parent.$last';
  }
  if (remap.isEmpty) {
    return EmbeddedBundlePrefixPatchResult(
      parentBundleId: parent,
      patchedIds: const <String>[],
      unchanged: ids.length,
    );
  }

  String out = text;
  final List<String> oldIds = remap.keys.toList()
    ..sort((String a, String b) => b.length.compareTo(a.length));
  for (final String oldId in oldIds) {
    out = _replaceBundleIdInPbxText(out, oldId, remap[oldId]!);
  }
  if (out == text) {
    return EmbeddedBundlePrefixPatchResult(
      parentBundleId: parent,
      patchedIds: const <String>[],
      unchanged: ids.length,
    );
  }
  await pbxprojFile.writeAsString(out, flush: true);
  return EmbeddedBundlePrefixPatchResult(
    parentBundleId: parent,
    patchedIds: remap.entries
        .map((MapEntry<String, String> e) => '${e.key} → ${e.value}')
        .toList(),
    unchanged: ids.length - remap.length,
  );
}

/// Ensures extension Info.plist files have core extension keys so iOS install
/// does not fail with `(null)` bundle-id or `MissingBundleExecutable`.
Future<List<String>> patchMissingExtensionCfBundleIdentifier({
  required String projectRoot,
}) async {
  final Directory iosDir = Directory('$projectRoot/ios');
  if (!await iosDir.exists()) return const <String>[];
  final List<String> patched = <String>[];
  await for (final FileSystemEntity e in iosDir.list(
    recursive: true,
    followLinks: false,
  )) {
    if (e is! File) continue;
    if (!e.path.endsWith('/Info.plist')) continue;
    if (e.path.contains('/Pods/')) continue;
    if (e.path.contains('/build/')) continue;
    String text;
    try {
      text = await e.readAsString();
    } on FileSystemException {
      continue;
    }
    // Only extension plists.
    if (!text.contains('<key>NSExtension</key>')) continue;
    final bool missingBundleId = !text.contains('<key>CFBundleIdentifier</key>');
    final bool missingExecutable = !text.contains('<key>CFBundleExecutable</key>');
    final bool missingName = !text.contains('<key>CFBundleName</key>');
    final bool missingPackage = !text.contains('<key>CFBundlePackageType</key>');
    if (!missingBundleId &&
        !missingExecutable &&
        !missingName &&
        !missingPackage) {
      continue;
    }
    final String marker = '<dict>';
    final int i = text.indexOf(marker);
    if (i < 0) continue;
    final String insert = '''
	<key>CFBundleExecutable</key>
	<string>\$(EXECUTABLE_NAME)</string>
	<key>CFBundleIdentifier</key>
	<string>\$(PRODUCT_BUNDLE_IDENTIFIER)</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>\$(PRODUCT_NAME)</string>
	<key>CFBundlePackageType</key>
	<string>XPC!</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
''';
    final String next = text.replaceFirst(marker, '$marker\n$insert');
    if (next == text) continue;
    await e.writeAsString(next, flush: true);
    patched.add(e.path);
  }
  return patched;
}
