import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'android_project.dart';
import 'website_project.dart';

/// Where a Flutter project was last deployed.
enum DeployPlatform {
  iphone('iPhone', 'phone_iphone'),
  mac('Mac', 'desktop_mac'),
  android('Android', 'android'),
  website('Website', 'language');

  const DeployPlatform(this.labelKo, this.iconHint);
  final String labelKo;
  final String iconHint;

  /// Where this backlog row installs — shown in grouped backlog headers.
  String get installTargetKo {
    switch (this) {
      case DeployPlatform.iphone:
        return '연결된 iPhone에 설치';
      case DeployPlatform.mac:
        return '이 Mac에 앱 설치';
      case DeployPlatform.android:
        return 'USB 연결 Android 폰에 APK 설치';
      case DeployPlatform.website:
        return '로컬 dev 서버 (브라우저)';
    }
  }
}

/// Persisted deploy / source snapshot for one project + platform.
class DeployTrackRecord {
  const DeployTrackRecord({
    required this.projectRoot,
    required this.platform,
    this.bundleId,
    this.localVersionLabel,
    this.lastSourceModifiedAt,
    this.lastDeployAt,
    this.lastDeployedVersionLabel,
    this.lastDeploySuccess = false,
    this.lastRouteLabel,
    this.excludedFromBacklog = false,
    this.installAsSeparateApp = false,
    this.siblingBundleSuffix,
    this.backlogSelected,
    this.lastBuiltGitRef,
  });

  final String projectRoot;
  final DeployPlatform platform;
  final String? bundleId;
  final String? localVersionLabel;
  final DateTime? lastSourceModifiedAt;
  final DateTime? lastDeployAt;
  final String? lastDeployedVersionLabel;
  final bool lastDeploySuccess;
  final String? lastRouteLabel;
  final bool excludedFromBacklog;
  final bool installAsSeparateApp;
  final String? siblingBundleSuffix;

  /// git `HEAD` at the moment of the last successful deploy (2026-08-13 —
  /// 참고: ReleasePilot `push_tracker.dart`). mtime 기반 `sourceNewer`보다
  /// 더 정확한 "코드가 진짜 바뀌었나" 신호 — git 저장소가 아니면 null로
  /// 남고, 그 경우 기존 mtime 신호에만 의존한다(판단 불가 시 안전하게
  /// "변경됨"으로 취급하는 원칙은 [DeployBacklogService]에서 적용).
  final String? lastBuiltGitRef;

  /// Persisted checkbox in 「Update all apps」 (null = auto from backlog rules).
  final bool? backlogSelected;

  DeployTrackRecord copyWith({
    String? localVersionLabel,
    DateTime? lastSourceModifiedAt,
    DateTime? lastDeployAt,
    String? lastDeployedVersionLabel,
    bool? lastDeploySuccess,
    String? lastRouteLabel,
    bool? excludedFromBacklog,
    bool? installAsSeparateApp,
    String? siblingBundleSuffix,
    bool? backlogSelected,
    bool clearSibling = false,
    bool clearBacklogSelected = false,
    String? lastBuiltGitRef,
  }) {
    return DeployTrackRecord(
      projectRoot: projectRoot,
      platform: platform,
      bundleId: bundleId,
      localVersionLabel: localVersionLabel ?? this.localVersionLabel,
      lastSourceModifiedAt: lastSourceModifiedAt ?? this.lastSourceModifiedAt,
      lastDeployAt: lastDeployAt ?? this.lastDeployAt,
      lastDeployedVersionLabel:
          lastDeployedVersionLabel ?? this.lastDeployedVersionLabel,
      lastDeploySuccess: lastDeploySuccess ?? this.lastDeploySuccess,
      lastRouteLabel: lastRouteLabel ?? this.lastRouteLabel,
      excludedFromBacklog: excludedFromBacklog ?? this.excludedFromBacklog,
      installAsSeparateApp: installAsSeparateApp ?? this.installAsSeparateApp,
      siblingBundleSuffix: clearSibling
          ? null
          : (siblingBundleSuffix ?? this.siblingBundleSuffix),
      backlogSelected: clearBacklogSelected
          ? null
          : (backlogSelected ?? this.backlogSelected),
      lastBuiltGitRef: lastBuiltGitRef ?? this.lastBuiltGitRef,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'bundleId': bundleId,
    'localVersionLabel': localVersionLabel,
    'lastSourceModifiedAt': lastSourceModifiedAt?.toIso8601String(),
    'lastDeployAt': lastDeployAt?.toIso8601String(),
    'lastDeployedVersionLabel': lastDeployedVersionLabel,
    'lastDeploySuccess': lastDeploySuccess,
    'lastRouteLabel': lastRouteLabel,
    'excludedFromBacklog': excludedFromBacklog,
    'installAsSeparateApp': installAsSeparateApp,
    'siblingBundleSuffix': siblingBundleSuffix,
    if (backlogSelected != null) 'backlogSelected': backlogSelected,
    if (lastBuiltGitRef != null) 'lastBuiltGitRef': lastBuiltGitRef,
  };

  static DeployTrackRecord fromJson({
    required String projectRoot,
    required DeployPlatform platform,
    required Map<String, Object?> json,
  }) {
    DateTime? parseAt(String? s) {
      if (s == null || s.isEmpty) return null;
      return DateTime.tryParse(s);
    }

    return DeployTrackRecord(
      projectRoot: projectRoot,
      platform: platform,
      bundleId: json['bundleId'] as String?,
      localVersionLabel: json['localVersionLabel'] as String?,
      lastSourceModifiedAt: parseAt(json['lastSourceModifiedAt'] as String?),
      lastDeployAt: parseAt(json['lastDeployAt'] as String?),
      lastDeployedVersionLabel: json['lastDeployedVersionLabel'] as String?,
      lastDeploySuccess: json['lastDeploySuccess'] == true,
      lastRouteLabel: json['lastRouteLabel'] as String?,
      excludedFromBacklog: json['excludedFromBacklog'] == true,
      installAsSeparateApp: json['installAsSeparateApp'] == true,
      siblingBundleSuffix: json['siblingBundleSuffix'] as String?,
      backlogSelected: json['backlogSelected'] as bool?,
      lastBuiltGitRef: json['lastBuiltGitRef'] as String?,
    );
  }
}

/// Why an entry appears in the deploy backlog.
enum DeployBacklogReason {
  neverDeployed('아직 이 기기/경로에 배포한 기록 없음'),
  versionMismatch('소스 버전 ≠ 마지막 배포/폰 버전'),
  sourceBehindDevice('소스 버전이 설치된 iPhone보다 낮아 자동 업데이트를 차단함'),
  sourceNewer('소스 수정 후 아직 재배포 안 함'),
  gitChanged('마지막 빌드 이후 git 커밋이 바뀜'),
  exportMissing('Android APK 복사본 없음/오래됨'),
  devScriptMissing('package.json에 dev/start 스크립트 없음'),
  upToDate('최신으로 보임 — 원하면 수동 배포 가능');

  const DeployBacklogReason(this.labelKo);
  final String labelKo;
}

/// One row in the deploy backlog UI (computed + selection state).
class DeployBacklogEntry {
  DeployBacklogEntry({
    required this.projectRoot,
    required this.folderName,
    required this.productName,
    required this.platform,
    required this.localVersion,
    required this.reasons,
    this.deviceVersion,
    this.lastDeployAt,
    this.lastDeployedVersion,
    this.lastSourceModified,
    this.bundleId,
    this.excluded = false,
    this.installAsSeparateApp = false,
    this.siblingBundleSuffix,
    this.selected = true,
    this.upToDate = false,
    this.macBuiltAppPath,
  });

  final String projectRoot;
  final String folderName;
  final String productName;
  final DeployPlatform platform;
  final String localVersion;
  final List<DeployBacklogReason> reasons;
  final String? deviceVersion;
  final DateTime? lastDeployAt;
  final String? lastDeployedVersion;
  final DateTime? lastSourceModified;
  final String? bundleId;
  bool excluded;
  bool installAsSeparateApp;
  String? siblingBundleSuffix;
  bool selected;
  final bool upToDate;
  final String? macBuiltAppPath;

  bool get needsDeploy => !excluded && !upToDate;

  bool get canQueue => !excluded && selected;

  /// 신규/업데이트/변경없음 배지 (2026-08-13, 사용자 요청 — 프로젝트 목록에서
  /// 한눈에 구분). null이면 "변경 없음"(칩을 아예 안 보여줘도 됨).
  ///
  /// - 신규: 한 번도 성공 배포한 적 없음.
  /// Installed rows with source changes are the installed update targets.
  bool get sourceVersionNewerThanDevice =>
      compareDeployVersions(localVersion, deviceVersion) > 0;

  /// A connected-device update must never install an older source over the
  /// app already on the phone. Keep this state explicit so the automatic
  /// updater can explain why it skipped the entry instead of silently treating
  /// the device as checked.
  bool get sourceVersionBehindDevice =>
      platform == DeployPlatform.iphone &&
      deviceVersion != null &&
      isComparableDeployVersion(localVersion) &&
      isComparableDeployVersion(deviceVersion) &&
      compareDeployVersions(localVersion, deviceVersion) < 0;

  bool get hasConfirmedUpdate =>
      sourceVersionNewerThanDevice ||
      reasons.contains(DeployBacklogReason.gitChanged) ||
      reasons.contains(DeployBacklogReason.sourceNewer);

  bool get shouldAutoUpdateInstalledIphone =>
      platform == DeployPlatform.iphone &&
      deviceVersion != null &&
      isComparableDeployVersion(localVersion) &&
      isComparableDeployVersion(deviceVersion) &&
      sourceVersionNewerThanDevice;

  bool get sourceVersionEqualsDevice =>
      platform == DeployPlatform.iphone &&
      deviceVersion != null &&
      isComparableDeployVersion(localVersion) &&
      isComparableDeployVersion(deviceVersion) &&
      compareDeployVersions(localVersion, deviceVersion) == 0;

  String? get changeBadgeKo {
    if (excluded) return null;
    if (sourceVersionBehindDevice) return '소스 낮음 · 업데이트 차단';
    if (sourceVersionEqualsDevice &&
        (reasons.contains(DeployBacklogReason.gitChanged) ||
            reasons.contains(DeployBacklogReason.sourceNewer))) {
      return '빌드 번호 올려야 업데이트';
    }
    if (reasons.contains(DeployBacklogReason.neverDeployed)) {
      if (platform == DeployPlatform.iphone && deviceVersion != null) {
        return sourceVersionNewerThanDevice ? '설치됨 · 업데이트 대상' : '설치됨 · 기준 없음';
      }
      return '신규';
    }
    if (hasConfirmedUpdate) {
      if (platform == DeployPlatform.iphone) {
        return deviceVersion == null ? '업데이트 필요 · 미설치' : '설치됨 · 업데이트 대상';
      }
      return '업데이트 있음';
    }
    if (reasons.contains(DeployBacklogReason.versionMismatch) &&
        platform == DeployPlatform.iphone) {
      return '기기 버전이 더 높음';
    }
    return null;
  }

  bool get isNew =>
      !excluded && reasons.contains(DeployBacklogReason.neverDeployed);

  /// Parent/leaf path for nested apps (e.g. `6VPN_Image_Blocker/mobile`).
  String get backlogPathLabel {
    final List<String> segments = projectRoot
        .replaceAll('\\', '/')
        .split('/')
        .where((String s) => s.isNotEmpty)
        .toList();
    if (segments.length >= 2) {
      return '${segments[segments.length - 2]}/${segments.last}';
    }
    return folderName;
  }

  String get displayTitle {
    final String pathLabel = backlogPathLabel;
    if (productName.trim().isNotEmpty && productName != folderName) {
      return '$productName · $pathLabel';
    }
    return pathLabel;
  }

  String get reasonsKo {
    final List<String> labels = reasons
        .map((DeployBacklogReason r) => r.labelKo)
        .toList();
    if (sourceVersionBehindDevice) {
      labels.add('자동 설치 보류: 소스 $localVersion < 기기 $deviceVersion');
    } else if (sourceVersionEqualsDevice &&
        (reasons.contains(DeployBacklogReason.gitChanged) ||
            reasons.contains(DeployBacklogReason.sourceNewer))) {
      labels.add('자동 설치 보류: 소스와 기기 버전이 같음 ($localVersion); 빌드 번호를 올려야 합니다');
    }
    if (labels.isEmpty) return DeployBacklogReason.upToDate.labelKo;
    return labels.join(' · ');
  }
}

int compareDeployVersions(String? local, String? device) {
  if (local == null || device == null) return 0;
  final RegExp pattern = RegExp(
    r'^v?(\d+(?:\.\d+)*)(?:-([^+]+))?(?:\+(\d+))?$',
  );
  final RegExpMatch? a = pattern.firstMatch(local.trim());
  final RegExpMatch? b = pattern.firstMatch(device.trim());
  if (a == null || b == null) return 0;
  final List<int> aCore = a[1]!.split('.').map(int.parse).toList();
  final List<int> bCore = b[1]!.split('.').map(int.parse).toList();
  for (var i = 0; i < aCore.length || i < bCore.length; i++) {
    final int x = i < aCore.length ? aCore[i] : 0;
    final int y = i < bCore.length ? bCore[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  final String? aPre = a[2];
  final String? bPre = b[2];
  if (aPre == null && bPre != null) return 1;
  if (aPre != null && bPre == null) return -1;
  if (aPre != null && bPre != null) {
    final List<String> aa = aPre.split('.');
    final List<String> bb = bPre.split('.');
    for (var i = 0; i < aa.length || i < bb.length; i++) {
      if (i >= aa.length) return -1;
      if (i >= bb.length) return 1;
      final int? an = int.tryParse(aa[i]);
      final int? bn = int.tryParse(bb[i]);
      final int c = an != null && bn != null
          ? an.compareTo(bn)
          : an != null
          ? -1
          : bn != null
          ? 1
          : aa[i].compareTo(bb[i]);
      if (c != 0) return c;
    }
  }
  final int? aBuild = int.tryParse(a[3] ?? '');
  final int? bBuild = int.tryParse(b[3] ?? '');
  if (aBuild == null || bBuild == null) return 0;
  return aBuild.compareTo(bBuild);
}

bool isComparableDeployVersion(String? version) =>
    version != null &&
    RegExp(r'^v?\d+(?:\.\d+)*(?:-[^+]+)?(?:\+\d+)?$').hasMatch(version.trim());

/// Persists deploy history and backlog preferences per project/platform.
class DeployTrackStore extends ChangeNotifier {
  DeployTrackStore._();
  static final DeployTrackStore instance = DeployTrackStore._();

  static const String _prefsKey = 'deletefix_deploy_track_v1';

  final Map<String, DeployTrackRecord> _records = <String, DeployTrackRecord>{};
  bool _loaded = false;

  bool get loaded => _loaded;

  static String recordKey(String projectRoot, DeployPlatform platform) {
    String norm;
    try {
      norm = Directory(projectRoot.trim()).resolveSymbolicLinksSync();
    } catch (_) {
      norm = projectRoot.trim();
    }
    return '$norm|${platform.name}';
  }

  DeployTrackRecord? getRecord(String projectRoot, DeployPlatform platform) {
    return _records[recordKey(projectRoot, platform)];
  }

  Future<void> load() async {
    if (_loaded) return;
    final SharedPreferences sp = await SharedPreferences.getInstance();
    final String? raw = sp.getString(_prefsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final Map<String, dynamic> decoded =
            jsonDecode(raw) as Map<String, dynamic>;
        for (final MapEntry<String, dynamic> e in decoded.entries) {
          final List<String> parts = e.key.split('|');
          if (parts.length != 2) continue;
          DeployPlatform? platform;
          for (final DeployPlatform p in DeployPlatform.values) {
            if (p.name == parts[1]) {
              platform = p;
              break;
            }
          }
          if (platform == null) continue;
          if (e.value is! Map) continue;
          _records[e.key] = DeployTrackRecord.fromJson(
            projectRoot: parts[0],
            platform: platform,
            json: Map<String, Object?>.from(e.value as Map),
          );
        }
      } catch (_) {
        /* ignore */
      }
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> recordDeploy({
    required String projectRoot,
    required DeployPlatform platform,
    required String localVersionLabel,
    String? bundleId,
    DateTime? sourceModifiedAt,
    bool success = true,
    String? routeLabel,
  }) async {
    await load();
    final String key = recordKey(projectRoot, platform);
    final DeployTrackRecord? prev = _records[key];
    // 성공 시 현재 git HEAD를 "이 시점까지 반영됨"으로 기록 — 다음 스캔에서
    // HEAD가 바뀌었는지로 "업데이트 있음"을 판단 (2026-08-13).
    final String? gitRef = success
        ? await deployCurrentGitRef(projectRoot)
        : null;
    _records[key] =
        (prev ??
                DeployTrackRecord(projectRoot: projectRoot, platform: platform))
            .copyWith(
              localVersionLabel: localVersionLabel,
              lastSourceModifiedAt:
                  sourceModifiedAt ?? prev?.lastSourceModifiedAt,
              lastDeployAt: DateTime.now(),
              lastDeployedVersionLabel: success
                  ? localVersionLabel
                  : prev?.lastDeployedVersionLabel,
              lastDeploySuccess: success,
              lastRouteLabel: routeLabel,
              lastBuiltGitRef: gitRef ?? prev?.lastBuiltGitRef,
            );
    if (bundleId != null && bundleId.isNotEmpty) {
      _records[key] = DeployTrackRecord(
        projectRoot: _records[key]!.projectRoot,
        platform: platform,
        bundleId: bundleId,
        localVersionLabel: _records[key]!.localVersionLabel,
        lastSourceModifiedAt: _records[key]!.lastSourceModifiedAt,
        lastDeployAt: _records[key]!.lastDeployAt,
        lastDeployedVersionLabel: _records[key]!.lastDeployedVersionLabel,
        lastDeploySuccess: _records[key]!.lastDeploySuccess,
        lastRouteLabel: _records[key]!.lastRouteLabel,
        excludedFromBacklog: _records[key]!.excludedFromBacklog,
        installAsSeparateApp: _records[key]!.installAsSeparateApp,
        siblingBundleSuffix: _records[key]!.siblingBundleSuffix,
        backlogSelected: _records[key]!.backlogSelected,
        lastBuiltGitRef: _records[key]!.lastBuiltGitRef,
      );
    }
    await _persist();
    notifyListeners();
  }

  Future<void> touchSource({
    required String projectRoot,
    required DeployPlatform platform,
    required String localVersionLabel,
    DateTime? sourceModifiedAt,
    String? bundleId,
  }) async {
    await load();
    final String key = recordKey(projectRoot, platform);
    final DeployTrackRecord? prev = _records[key];
    _records[key] =
        (prev ??
                DeployTrackRecord(projectRoot: projectRoot, platform: platform))
            .copyWith(
              localVersionLabel: localVersionLabel,
              lastSourceModifiedAt: sourceModifiedAt,
            );
    if (bundleId != null && bundleId.isNotEmpty) {
      _records[key] = DeployTrackRecord(
        projectRoot: _records[key]!.projectRoot,
        platform: platform,
        bundleId: bundleId,
        localVersionLabel: _records[key]!.localVersionLabel,
        lastSourceModifiedAt: _records[key]!.lastSourceModifiedAt,
        lastDeployAt: _records[key]!.lastDeployAt,
        lastDeployedVersionLabel: _records[key]!.lastDeployedVersionLabel,
        lastDeploySuccess: _records[key]!.lastDeploySuccess,
        lastRouteLabel: _records[key]!.lastRouteLabel,
        excludedFromBacklog: _records[key]!.excludedFromBacklog,
        installAsSeparateApp: _records[key]!.installAsSeparateApp,
        siblingBundleSuffix: _records[key]!.siblingBundleSuffix,
        backlogSelected: _records[key]!.backlogSelected,
        lastBuiltGitRef: _records[key]!.lastBuiltGitRef,
      );
    }
    await _persist();
    notifyListeners();
  }

  int get persistedSelectedCount => _records.values
      .where((DeployTrackRecord r) => r.backlogSelected == true)
      .length;

  List<DeployTrackRecord> excludedRecords() => _records.values
      .where((DeployTrackRecord r) => r.excludedFromBacklog)
      .toList(growable: false);

  Future<void> setBacklogSelected({
    required String projectRoot,
    required DeployPlatform platform,
    required bool selected,
  }) async {
    await load();
    final String key = recordKey(projectRoot, platform);
    final DeployTrackRecord? prev = _records[key];
    _records[key] =
        (prev ??
                DeployTrackRecord(projectRoot: projectRoot, platform: platform))
            .copyWith(backlogSelected: selected);
    await _persist();
    notifyListeners();
  }

  Future<void> restoreAllExcluded() async {
    await load();
    var changed = false;
    for (final MapEntry<String, DeployTrackRecord> e in _records.entries) {
      if (!e.value.excludedFromBacklog) continue;
      _records[e.key] = e.value.copyWith(excludedFromBacklog: false);
      changed = true;
    }
    if (changed) {
      await _persist();
      notifyListeners();
    }
  }

  Future<void> setExcluded({
    required String projectRoot,
    required DeployPlatform platform,
    required bool excluded,
  }) async {
    await load();
    final String key = recordKey(projectRoot, platform);
    final DeployTrackRecord? prev = _records[key];
    _records[key] =
        (prev ??
                DeployTrackRecord(projectRoot: projectRoot, platform: platform))
            .copyWith(excludedFromBacklog: excluded);
    await _persist();
    notifyListeners();
  }

  Future<void> setInstallMode({
    required String projectRoot,
    required DeployPlatform platform,
    required bool separateApp,
    String? siblingSuffix,
  }) async {
    await load();
    final String key = recordKey(projectRoot, platform);
    final DeployTrackRecord? prev = _records[key];
    _records[key] =
        (prev ??
                DeployTrackRecord(projectRoot: projectRoot, platform: platform))
            .copyWith(
              installAsSeparateApp: separateApp,
              siblingBundleSuffix: siblingSuffix,
              clearSibling: siblingSuffix == null,
            );
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    final Map<String, Object?> out = <String, Object?>{};
    for (final MapEntry<String, DeployTrackRecord> e in _records.entries) {
      out[e.key] = e.value.toJson();
    }
    final String encoded = jsonEncode(out);
    await sp.setString(_prefsKey, encoded);
    await _writeBackupMirror(encoded);
  }

  static Future<void> _writeBackupMirror(String encoded) async {
    try {
      final String home = Platform.environment['HOME'] ?? '/tmp';
      final Directory dir = Directory('$home/Library/Logs/Delete Fix');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final File f = File('${dir.path}/deploy_track_backup.json');
      await f.writeAsString(encoded);
    } catch (_) {
      // Non-fatal — SharedPreferences remains primary store.
    }
  }
}

/// Compares `1.0.1+24` style labels (loose).
bool deployVersionLabelsDiffer(String? a, String? b) {
  if (a == null || b == null) return a != b;
  final String x = a.trim();
  final String y = b.trim();
  if (x.isEmpty || y.isEmpty) return x != y;
  return x != y;
}

Future<String> deployLocalVersionLabel(String projectRoot) async {
  final String? v = await readPubspecVersionLabel(projectRoot);
  if (v != null) return v;
  final String? web = await readPackageJsonVersionLabel(projectRoot);
  if (web != null) return web;
  return await readNativeAppleVersionLabel(projectRoot) ?? '?';
}

/// Reads native Apple app versions from the same project metadata Xcode uses.
/// XcodeGen projects often keep these in `project.yml`; plain Xcode projects
/// keep them in `project.pbxproj`. RiseSync also maintains `version.json` as a
/// shared release manifest.
Future<String?> readNativeAppleVersionLabel(String projectRoot) async {
  final File manifest = File('$projectRoot/version.json');
  if (await manifest.exists()) {
    try {
      final Object? decoded = jsonDecode(await manifest.readAsString());
      if (decoded is Map<String, dynamic>) {
        final Object? rawVersion = decoded['version'];
        final Object? rawBuild = decoded['build'];
        final String version = rawVersion?.toString().trim() ?? '';
        final String build = rawBuild?.toString().trim() ?? '';
        if (version.isNotEmpty && RegExp(r'^\d').hasMatch(version)) {
          return build.isEmpty ? version : '$version+$build';
        }
      }
    } on FormatException {
      // Fall through to Xcode project settings.
    } on FileSystemException {
      // Fall through to Xcode project settings.
    }
  }

  final List<File> settingsFiles = <File>[];
  final File xcodegen = File('$projectRoot/project.yml');
  if (await xcodegen.exists()) settingsFiles.add(xcodegen);
  final Directory root = Directory(projectRoot);
  if (await root.exists()) {
    try {
      await for (final FileSystemEntity entity in root.list(
        followLinks: false,
      )) {
        if (entity is Directory && entity.path.endsWith('.xcodeproj')) {
          final File pbxproj = File('${entity.path}/project.pbxproj');
          if (await pbxproj.exists()) settingsFiles.add(pbxproj);
        }
      }
    } on FileSystemException {
      // An unreadable Xcode package should not hide metadata in another file.
    }
  }

  String? marketingVersion;
  String? buildNumber;
  for (final File file in settingsFiles) {
    try {
      final String text = await file.readAsString();
      marketingVersion ??= _readXcodeSetting(text, 'MARKETING_VERSION');
      buildNumber ??= _readXcodeSetting(text, 'CURRENT_PROJECT_VERSION');
    } on FileSystemException {
      continue;
    }
  }
  if (marketingVersion == null || !RegExp(r'^\d').hasMatch(marketingVersion)) {
    return null;
  }
  final String build = buildNumber?.trim() ?? '';
  if (build.isNotEmpty && RegExp(r'^\d+$').hasMatch(build)) {
    return '$marketingVersion+$build';
  }
  return marketingVersion;
}

String? _readXcodeSetting(String text, String key) {
  final RegExpMatch? match = RegExp(
    r'^\s*' + RegExp.escape(key) + r'\s*[:=]\s*["\x27]?([^"\x27\s;#]+)',
    multiLine: true,
  ).firstMatch(text);
  final String? value = match?.group(1)?.trim();
  if (value == null || value.isEmpty || value.startsWith(r'$(')) return null;
  return value;
}

/// git `HEAD` (short/full hash) — null if not a git repo or `git` fails.
/// 참고 구현: ReleasePilot `app_release_copilot/client/lib/features/
/// ota_deploy/services/push_tracker.dart` `currentGitRef` (2026-08-13 이식).
Future<String?> deployCurrentGitRef(String projectRoot) async {
  try {
    if (!await Directory('$projectRoot/.git').exists()) {
      // 하위 폴더가 모노레포의 일부일 수 있음 — git rev-parse가 상위 저장소도
      // 찾아주므로 .git 부재만으로 단정하지 않고 실제로 시도해본다.
    }
    final ProcessResult r = await Process.run('git', <String>[
      'rev-parse',
      'HEAD',
    ], workingDirectory: projectRoot);
    if (r.exitCode != 0) return null;
    final String ref = r.stdout.toString().trim();
    return ref.isEmpty ? null : ref;
  } catch (_) {
    return null;
  }
}

Future<DateTime?> deploySourceModifiedAt(String projectRoot) async {
  DateTime? newest;
  for (final String rel in <String>[
    'pubspec.yaml',
    'package.json',
    'package-lock.json',
    'version.json',
    'project.yml',
  ]) {
    final File f = File('$projectRoot/$rel');
    if (!await f.exists()) continue;
    try {
      final DateTime m = (await f.stat()).modified;
      if (newest == null || m.isAfter(newest)) newest = m;
    } catch (_) {}
  }
  if (newest != null) return newest;
  try {
    return (await Directory(projectRoot).stat()).modified;
  } catch (_) {
    return null;
  }
}
