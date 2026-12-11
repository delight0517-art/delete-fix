import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Result of one `check_app_icon.sh` run for a project.
class AppIconAuditResult {
  const AppIconAuditResult({
    required this.projectRoot,
    required this.ok,
    required this.problems,
    required this.checkedAt,
    this.placeholderGenerated = false,
  });

  final String projectRoot;
  final bool ok;
  final List<String> problems;
  final DateTime checkedAt;

  /// 2026-08-13: 자리표시자 생성 후에도 "진짜 완료"로 착각하지 않게 별도
  /// 표시 — [ok]는 원본 검사 결과를 그대로 유지한다 (자리표시자를 만들었다고
  /// ok를 true로 바꾸지 않음, 사용자가 재검사를 눌러야 반영됨).
  final bool placeholderGenerated;

  AppIconAuditResult copyWith({bool? placeholderGenerated}) =>
      AppIconAuditResult(
        projectRoot: projectRoot,
        ok: ok,
        problems: problems,
        checkedAt: checkedAt,
        placeholderGenerated: placeholderGenerated ?? this.placeholderGenerated,
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'ok': ok,
    'problems': problems,
    'checkedAt': checkedAt.toIso8601String(),
    'placeholderGenerated': placeholderGenerated,
  };

  static AppIconAuditResult fromJson(
    String projectRoot,
    Map<String, Object?> json,
  ) {
    return AppIconAuditResult(
      projectRoot: projectRoot,
      ok: json['ok'] == true,
      problems: (json['problems'] as List<dynamic>? ?? <dynamic>[])
          .map((Object? e) => e.toString())
          .toList(),
      checkedAt:
          DateTime.tryParse(json['checkedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      placeholderGenerated: json['placeholderGenerated'] == true,
    );
  }
}

/// Delete Fix "아이콘 전체 점검"은 로컬 스크립트만 실행한다. API 호출 없음:
///  - check_app_icon.sh (bash+python3, 파일 존재 여부만 검사)
///  - generate_placeholder_icon.py (Pillow, 로컬 자리표시자 생성)
///
/// 결과는 프로젝트별로 캐싱 — 매 화면 렌더마다 스크립트를 다시 돌리지 않고,
/// "아이콘 전체 점검" 버튼을 눌렀을 때만 실제로 재검사한다(사용자 지침:
/// "실시간 강제보다 정확하고 사용자가 원할 때 도는 쪽").
class AppIconAuditService extends ChangeNotifier {
  AppIconAuditService._();
  static final AppIconAuditService instance = AppIconAuditService._();

  static const String _prefsKey = 'delete_fix_app_icon_audit_v1';
  // shortcut: helper scripts default to the existing local folder; set
  // DELETE_FIX_ICON_SCRIPTS when they live elsewhere.
  static String get _scriptsDir =>
      Platform.environment['DELETE_FIX_ICON_SCRIPTS'] ??
      '${Platform.environment['HOME'] ?? ''}/Desktop/appDev/scripts';

  final Map<String, AppIconAuditResult> _results =
      <String, AppIconAuditResult>{};
  bool _loaded = false;
  bool _auditing = false;

  bool get loaded => _loaded;
  bool get auditing => _auditing;

  static String _key(String projectRoot) {
    try {
      return Directory(projectRoot.trim()).resolveSymbolicLinksSync();
    } catch (_) {
      return projectRoot.trim();
    }
  }

  AppIconAuditResult? resultFor(String projectRoot) =>
      _results[_key(projectRoot)];

  int get missingCount =>
      _results.values.where((AppIconAuditResult r) => !r.ok).length;
  int get okCount =>
      _results.values.where((AppIconAuditResult r) => r.ok).length;

  Future<void> load() async {
    if (_loaded) return;
    final SharedPreferences sp = await SharedPreferences.getInstance();
    final String? raw = sp.getString(_prefsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final Map<String, dynamic> decoded =
            jsonDecode(raw) as Map<String, dynamic>;
        for (final MapEntry<String, dynamic> e in decoded.entries) {
          if (e.value is! Map) continue;
          _results[e.key] = AppIconAuditResult.fromJson(
            e.key,
            Map<String, Object?>.from(e.value as Map),
          );
        }
      } catch (_) {
        /* ignore */
      }
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> _persist() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    final Map<String, Object?> out = <String, Object?>{};
    for (final MapEntry<String, AppIconAuditResult> e in _results.entries) {
      out[e.key] = e.value.toJson();
    }
    await sp.setString(_prefsKey, jsonEncode(out));
  }

  /// 프로젝트 하나만 검사(캐시 갱신). UI에서 개별 새로고침 시 사용.
  Future<AppIconAuditResult> checkOne(String projectRoot) async {
    final String script = '$_scriptsDir/check_app_icon.sh';
    AppIconAuditResult result;
    try {
      final ProcessResult r = await Process.run('bash', <String>[
        script,
        projectRoot,
      ]);
      final String out = (r.stdout?.toString() ?? '').trim();
      final bool ok = r.exitCode == 0;
      final List<String> problems = ok
          ? <String>[]
          : out
                .split('\n')
                .map((String s) => s.trim())
                .where((String s) => s.isNotEmpty)
                .toList();
      result = AppIconAuditResult(
        projectRoot: projectRoot,
        ok: ok,
        problems: problems,
        checkedAt: DateTime.now(),
      );
    } catch (e) {
      result = AppIconAuditResult(
        projectRoot: projectRoot,
        ok: false,
        problems: <String>['검사 스크립트 실행 실패: $e'],
        checkedAt: DateTime.now(),
      );
    }
    _results[_key(projectRoot)] = result;
    await _persist();
    notifyListeners();
    return result;
  }

  /// "아이콘 전체 점검" — 등록된 프로젝트 전체 순회. [projectRoots]는 호출
  /// 측(Delete Fix 프로젝트 목록/배포 큐)이 이미 스캔해둔 경로 목록을 그대로
  /// 넘긴다 — 이 서비스는 프로젝트 탐색 로직을 새로 갖지 않는다.
  Future<void> auditAll(List<String> projectRoots) async {
    if (_auditing) return;
    _auditing = true;
    notifyListeners();
    try {
      for (final String root in projectRoots) {
        await checkOne(root);
      }
    } finally {
      _auditing = false;
      notifyListeners();
    }
  }

  /// 누락된 아이콘에 로컬 자리표시자 생성 — 진짜 디자인 대체 아님, 사용자가
  /// 명확히 인지하도록 [AppIconAuditResult.placeholderGenerated]만 세우고
  /// [AppIconAuditResult.ok]는 건드리지 않는다(재검사해야 정상 반영).
  Future<String?> generatePlaceholder({
    required String projectRoot,
    required String appName,
  }) async {
    final String script = '$_scriptsDir/generate_placeholder_icon.py';
    try {
      final ProcessResult r = await Process.run('python3', <String>[
        script,
        projectRoot,
        appName,
      ]);
      if (r.exitCode != 0) {
        return '자리표시자 생성 실패: ${r.stderr}';
      }
      final AppIconAuditResult? prev = _results[_key(projectRoot)];
      if (prev != null) {
        _results[_key(projectRoot)] = prev.copyWith(placeholderGenerated: true);
        await _persist();
        notifyListeners();
      }
      return null; // 성공 — 에러 메시지 없음
    } catch (e) {
      return '자리표시자 생성 실패: $e';
    }
  }
}
