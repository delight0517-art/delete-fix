import 'dart:convert';

import '../desktop/deploy_track_store.dart';

Map<String, dynamic>? parseIosInstallIntent(String response) {
  final int start = response.indexOf('{');
  final int end = response.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    final dynamic value = jsonDecode(response.substring(start, end + 1));
    if (value is! Map<String, dynamic>) return null;
    const List<String> flags = <String>[
      'install',
      'persistent',
      'confirm',
      'reject',
      'all',
      'exclude',
      'iphone',
    ];
    if (flags.any((String key) => value[key] is! bool) ||
        value['targets'] is! List) {
      return null;
    }
    return <String, dynamic>{
      for (final String key in flags) key: value[key],
      'targets': (value['targets'] as List)
          .whereType<String>()
          .map((String name) => name.trim())
          .where((String name) => name.isNotEmpty)
          .toList(growable: false),
    };
  } on FormatException {
    return null;
  }
}

bool isPhoneAppInstallRequest(String request, {bool hasCandidates = false}) {
  final String lower = request.toLowerCase();
  if (lower.contains('android') ||
      lower.contains('안드로이드') ||
      lower.contains('갤럭시')) {
    return false;
  }
  final bool namesPhone =
      lower.contains('아이폰') ||
      lower.contains('iphone') ||
      lower.contains('핸드폰') ||
      lower.contains('휴대폰') ||
      lower.contains('폰') ||
      lower.contains('폰 앱') ||
      lower.contains('phone') ||
      lower.contains('mobile') ||
      hasCandidates;
  return namesPhone &&
      (lower.contains('설치') ||
          lower.contains('깔') ||
          lower.contains('install'));
}

/// Avoids a separate intent-classification request for unrelated chat.
/// Keep this broader than the deterministic install matcher so natural-language
/// phone requests can still be classified, and keep pending-list replies live.
bool shouldClassifyIosInstallIntent(
  String request, {
  bool hasPendingInstallRequest = false,
  bool hasCandidates = false,
}) {
  if (hasPendingInstallRequest) return true;

  final String lower = request.toLowerCase();
  if (lower.contains('android') ||
      lower.contains('안드로이드') ||
      lower.contains('갤럭시')) {
    return false;
  }

  if (isPhoneAppInstallRequest(lower, hasCandidates: hasCandidates) ||
      isPhoneAppUpdateRequest(lower) ||
      isPersistentIosInstallPreferenceRequest(lower)) {
    return true;
  }

  final bool hasPhoneContext = <String>[
    '아이폰',
    'iphone',
    'ios',
    '핸드폰',
    '휴대폰',
    '폰',
    'phone',
    'mobile',
  ].any(lower.contains);
  final bool hasInstallAction = <String>[
    '설치',
    '깔',
    'install',
    'update',
    '업데이트',
    '추가',
    'add',
    'download',
    '다운로드',
    '넣어',
    '받아',
    '올려',
    '가져',
    'put',
    'upload',
    'push',
    'sideload',
    '앞으로',
    '항상',
    '연결하면',
    '연결되면',
  ].any(lower.contains);
  final bool hasCandidateAction = hasCandidates &&
      <String>[
        '제외',
        '빼줘',
        '빼 줘',
        '설치하지',
        '깔지 말',
        'exclude',
        'skip',
        'install',
        '설치',
      ].any(lower.contains);
  return (hasPhoneContext && hasInstallAction) || hasCandidateAction;
}

bool isPhoneAppUpdateRequest(String request) {
  final String lower = request.toLowerCase();
  if (lower.contains('android') ||
      lower.contains('안드로이드') ||
      lower.contains('갤럭시')) {
    return false;
  }
  final bool namesPhone =
      lower.contains('아이폰') ||
      lower.contains('iphone') ||
      lower.contains('핸드폰') ||
      lower.contains('휴대폰') ||
      lower.contains('폰') ||
      lower.contains('phone') ||
      lower.contains('mobile');
  final bool namesApps =
      lower.contains('앱') || lower.contains('app') || lower.contains('software');
  final bool asksForUpdates =
      lower.contains('업데이트') || lower.contains('update') || lower.contains('최신');
  return namesPhone && namesApps && asksForUpdates;
}

bool isPersistentIosInstallPreferenceRequest(String request) {
  final String lower = request.toLowerCase();
  final bool namesPhone =
      lower.contains('아이폰') ||
      lower.contains('iphone') ||
      lower.contains('핸드폰') ||
      lower.contains('휴대폰') ||
      lower.contains('폰') ||
      lower.contains('phone') ||
      lower.contains('mobile');
  return namesPhone &&
      !lower.contains('android') &&
      !lower.contains('안드로이드') &&
      !lower.contains('갤럭시') &&
      (lower.contains('앞으로') ||
          lower.contains('항상') ||
          lower.contains('연결하면') ||
          lower.contains('연결할 때') ||
          lower.contains('연결되면') ||
          lower.contains('자동으로') ||
          RegExp(
            r'when\s+(?:my\s+)?(?:iphone|phone|mobile)\s+(?:connects|is connected)',
          ).hasMatch(lower) ||
          lower.contains('when it connects') ||
          lower.contains('keep installed') ||
          lower.contains('whenever') ||
          lower.contains('when connected'));
}

bool isNumberedIosInstallSelection(String request) =>
    RegExp(r'^\s*\d+(?:\s*[,，]\s*\d+)*\s*$').hasMatch(request);

bool isIosInstallConfirmation(String request) {
  final String lower = request.trim().toLowerCase();
  if (isIosInstallRejection(lower)) return false;
  return <String>['네', '응', '예', 'yes', 'ok'].contains(lower) ||
      lower.contains('진행해') ||
      lower.contains('설치해') ||
      lower.contains('깔아');
}

bool isIosInstallRejection(String request) {
  final String lower = request.trim().toLowerCase();
  return lower.contains('취소') ||
      lower.contains('아니') ||
      lower.contains('하지 말') ||
      lower.contains('나중에') ||
      lower == 'no';
}

List<Map<String, String>> namedIosInstallCandidates(
  String request,
  List<Map<String, String>> candidates,
) {
  final String normalizedRequest = request.toLowerCase();
  return candidates
      .where((Map<String, String> app) {
        final String name = app['name']?.trim().toLowerCase() ?? '';
        return name.length > 1 && normalizedRequest.contains(name);
      })
      .toList(growable: false);
}

List<Map<String, String>> namedIosInstallCandidatesByNames(
  List<String> names,
  List<Map<String, String>> candidates,
) {
  final Set<String> targets = names
      .map((String name) => name.trim().toLowerCase())
      .where((String name) => name.length > 1)
      .toSet();
  return candidates
      .where((Map<String, String> app) {
        final String name = app['name']?.trim().toLowerCase() ?? '';
        return name.isNotEmpty &&
            targets.any(
              (String target) =>
                  name == target ||
                  name.contains(target) ||
                  target.contains(name),
            );
      })
      .toList(growable: false);
}

List<String> excludedIosProjectRoots(
  String request,
  List<Map<String, String>> candidates,
) {
  final Set<int> numbers = <int>{};
  for (final RegExpMatch match in RegExp(
    r'\d+(?:\s*[,，]\s*\d+)+',
  ).allMatches(request)) {
    numbers.addAll(match.group(0)!.split(RegExp(r'\s*[,，]\s*')).map(int.parse));
  }
  for (final RegExpMatch match in RegExp(
    r'(?:앱|목록|번호)\s*(\d+)|(?<!\d)(\d+)\s*번',
  ).allMatches(request)) {
    numbers.add(int.parse(match.group(1) ?? match.group(2)!));
  }
  if (isNumberedIosInstallSelection(request)) {
    numbers.addAll(
      request
          .split(RegExp(r'\s*[,，]\s*'))
          .map((String number) => int.parse(number.trim())),
    );
  }
  return numbers
      .where((int n) => n > 0 && n <= candidates.length)
      .map((int n) => candidates[n - 1]['projectRoot'] ?? '')
      .where((String root) => root.isNotEmpty)
      .toSet()
      .toList(growable: false);
}

List<Map<String, String>> missingIosInstallCandidates(
  List<Map<String, String>> candidates,
  List<Map<String, String>> installedApps,
) {
  final Set<String> installedBundleIds = installedApps
      .map((Map<String, String> app) => app['bundleId']?.trim() ?? '')
      .where((String id) => id.isNotEmpty)
      .toSet();
  return candidates
      .where((Map<String, String> app) {
        final String bundleId = app['bundleId']?.trim() ?? '';
        return bundleId.isNotEmpty && !installedBundleIds.contains(bundleId);
      })
      .toList(growable: false);
}

List<Map<String, String>> iosInstallActions(
  List<Map<String, String>> candidates,
  List<Map<String, String>> installedApps,
) {
  final Map<String, String> installedVersions = <String, String>{
    for (final Map<String, String> app in installedApps)
      if ((app['bundleId']?.trim().isNotEmpty ?? false))
        app['bundleId']!.trim(): app['version']?.trim() ?? '',
  };
  return candidates
      .where((Map<String, String> app) {
        final String bundleId = app['bundleId']?.trim() ?? '';
        if (bundleId.isEmpty) return false;
        final String? installedVersion = installedVersions[bundleId];
        return installedVersion == null ||
            (app['version']?.isNotEmpty == true &&
                compareDeployVersions(app['version'], installedVersion) > 0);
      })
      .map((Map<String, String> app) {
        final String? installedVersion = installedVersions[app['bundleId']];
        return <String, String>{
          ...app,
          'action': installedVersion == null ? 'install' : 'update',
          'installedVersion': installedVersion ?? '',
        };
      })
      .toList(growable: false);
}
