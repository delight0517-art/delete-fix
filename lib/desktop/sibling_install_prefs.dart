import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'ios_runner_bundle_patch.dart';
import 'sibling_suffix_allocator.dart';

/// Default suffix for "install as sibling app" (Flutter iOS) reinstalls.
class SiblingInstallPrefs {
  SiblingInstallPrefs._();

  static const String _k = 'df_ios_sibling_suffix_v1';
  static const String _kByProject = 'df_ios_sibling_suffix_by_project_v1';

  /// iPhone 탭 · Flutter 행: 「별도 앱으로 설치」 체크 기본값 (프로젝트별, projectRoot로 keyed).
  ///
  /// 과거엔 이 값이 전역 bool 하나(`df_ios_flutter_phone_separate_default_v1`)로
  /// 저장돼서, 한 프로젝트에서 sibling install을 켜면 그 값이 전역으로 남아
  /// 무관한 다른 프로젝트(예: growth_tree_viewer)까지 다음 빌드에서 sibling
  /// 모드(다른 번들 ID)로 빌드돼 별개 앱으로 깔리고 크래시 루프에 빠지는 사고가
  /// 있었다(2026-08-13). 반드시 [projectRoot]별로 분리 저장할 것 — 전역 bool로
  /// 되돌리지 말 것.
  static const String _kFlutterPhoneSeparateDefaultByProject =
      'df_ios_flutter_phone_separate_default_by_project_v1';
  static const String defaultSuffix = 'dfbeta';

  static Future<String> getSuffix() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return (p.getString(_k)?.trim().isNotEmpty ?? false)
        ? p.getString(_k)!.trim()
        : defaultSuffix;
  }

  static Future<void> setSuffix(String value) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setString(_k, value.trim());
  }

  static String _normProjectRoot(String r) =>
      r.trim().replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');

  static Future<Map<String, String>> _readProjectMap(
    SharedPreferences p,
  ) async {
    final String? raw = p.getString(_kByProject);
    if (raw == null || raw.isEmpty) return <String, String>{};
    try {
      final Object? d = jsonDecode(raw);
      if (d is Map) {
        return d.map(
          (Object? k, Object? v) => MapEntry(k.toString(), v.toString()),
        );
      }
    } catch (_) {}
    return <String, String>{};
  }

  static Future<void> _writeProjectMap(
    SharedPreferences p,
    Map<String, String> m,
  ) =>
      p.setString(_kByProject, jsonEncode(m));

  /// Per-[projectRoot] suffix for sibling installs — auto-allocated, stable,
  /// and distinct across different project folders (no manual typing).
  static Future<String> suffixForProject({
    required String projectRoot,
    required String baseBundleId,
  }) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    final String key = _normProjectRoot(projectRoot);
    final Map<String, String> map = await _readProjectMap(p);
    final String? existing = map[key];
    if (existing != null && isValidSiblingBundleSuffix(existing)) {
      return existing;
    }
    final String gen = SiblingSuffixAllocator.deterministic(
      projectRoot: key,
      baseBundleId: baseBundleId,
    );
    map[key] = gen;
    await _writeProjectMap(p, map);
    return gen;
  }

  static Future<Map<String, bool>> _readFlutterSeparateMap(
    SharedPreferences p,
  ) async {
    final String? raw = p.getString(_kFlutterPhoneSeparateDefaultByProject);
    if (raw == null || raw.isEmpty) return <String, bool>{};
    try {
      final Object? d = jsonDecode(raw);
      if (d is Map) {
        return d.map(
          (Object? k, Object? v) => MapEntry(k.toString(), v == true),
        );
      }
    } catch (_) {}
    return <String, bool>{};
  }

  static Future<void> _writeFlutterSeparateMap(
    SharedPreferences p,
    Map<String, bool> m,
  ) =>
      p.setString(_kFlutterPhoneSeparateDefaultByProject, jsonEncode(m));

  /// Whether this [projectRoot]'s iPhone-tab Flutter row defaults to sibling
  /// (non-overwriting) deploy. Per-project — see comment on
  /// [_kFlutterPhoneSeparateDefaultByProject] for why this must not be global.
  static Future<bool> getFlutterPhoneSeparateDefault({
    required String projectRoot,
  }) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    final Map<String, bool> map = await _readFlutterSeparateMap(p);
    return map[_normProjectRoot(projectRoot)] ?? false;
  }

  static Future<void> setFlutterPhoneSeparateDefault(
    bool value, {
    required String projectRoot,
  }) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    final Map<String, bool> map = await _readFlutterSeparateMap(p);
    map[_normProjectRoot(projectRoot)] = value;
    await _writeFlutterSeparateMap(p, map);
  }

  /// Stores acknowledgements of sibling-install safety warnings, keyed by
  /// `projectRoot|riskFingerprint`. Once a user clicks "이해함" for a given
  /// (project, risk-set) pair, we don't re-prompt until the risk set changes.
  static const String _kSiblingSafetyAcks =
      'df_ios_sibling_safety_acks_v1';

  static Future<bool> isSafetyAcknowledged({
    required String projectRoot,
    required String riskFingerprint,
  }) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    final List<String> acks =
        p.getStringList(_kSiblingSafetyAcks) ?? const <String>[];
    return acks.contains('$projectRoot|$riskFingerprint');
  }

  static Future<void> acknowledgeSafety({
    required String projectRoot,
    required String riskFingerprint,
  }) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    final List<String> acks =
        List<String>.from(p.getStringList(_kSiblingSafetyAcks) ?? <String>[]);
    final String entry = '$projectRoot|$riskFingerprint';
    if (!acks.contains(entry)) {
      acks.add(entry);
      // Cap list size — keep most-recent 50.
      while (acks.length > 50) {
        acks.removeAt(0);
      }
      await p.setStringList(_kSiblingSafetyAcks, acks);
    }
  }
}
