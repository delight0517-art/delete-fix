import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Per-project memory of the last iPhone Delete Fix successfully spoke to.
///
/// Why this exists: when Finder *can* see the iPhone but the in-app
/// connectivity probe says "not connected", the Terminal-build command
/// disappears from the UI — even though the user could run the same `xcrun
/// devicectl install ...` command manually and have it work. This store
/// gives the UI a safe fallback: show the command with the **last-known**
/// UDID + bundle id and let the user copy/run it, with a small banner
/// explaining the source.
///
/// The record is updated every time a build or install actually starts
/// against a device — so it always reflects something that genuinely
/// worked at least once. There's no expiration: even a week-old record is
/// useful because the iPhone UDID typically doesn't change.
class LastKnownIphonePerProject {
  LastKnownIphonePerProject._();

  static const String _k = 'df_last_known_iphone_per_project_v1';

  /// Slot for "last iPhone seen on this Mac" (device scan / devicectl).
  static const String globalSlotKey = '__df_global_last_iphone__';

  /// Saved info for one project. `deviceId` is the CoreDevice UUID format
  /// (e.g. `FF688590-6923-...`) which is what `xcrun devicectl` wants.
  static Future<void> remember({
    required String projectRoot,
    required String deviceId,
    String? deviceName,
    String? bundleId,
  }) async {
    if (projectRoot.trim().isEmpty || deviceId.trim().isEmpty) return;
    final SharedPreferences p = await SharedPreferences.getInstance();
    final Map<String, dynamic> all = _read(p);
    all[projectRoot] = <String, dynamic>{
      'deviceId': deviceId,
      if (deviceName != null && deviceName.trim().isNotEmpty)
        'deviceName': deviceName.trim(),
      if (bundleId != null && bundleId.trim().isNotEmpty)
        'bundleId': bundleId.trim(),
      'lastSeenAtIso': DateTime.now().toIso8601String(),
    };
    // Cap at 30 entries — oldest projects drop out first.
    if (all.length > 30) {
      final List<MapEntry<String, dynamic>> byAge = all.entries
          .toList()
        ..sort((MapEntry<String, dynamic> a, MapEntry<String, dynamic> b) {
          final String ai =
              (a.value as Map<String, dynamic>?)?['lastSeenAtIso'] as String? ??
                  '';
          final String bi =
              (b.value as Map<String, dynamic>?)?['lastSeenAtIso'] as String? ??
                  '';
          return ai.compareTo(bi);
        });
      while (byAge.length > 30) {
        all.remove(byAge.removeAt(0).key);
      }
    }
    await p.setString(_k, jsonEncode(all));
  }

  static Future<LastKnownIphoneRecord?> get(String projectRoot) async {
    if (projectRoot.trim().isEmpty) return null;
    final SharedPreferences p = await SharedPreferences.getInstance();
    final Map<String, dynamic> all = _read(p);
    final Object? raw = all[projectRoot];
    if (raw is! Map<String, dynamic>) return null;
    final String? id = raw['deviceId'] as String?;
    if (id == null || id.isEmpty) return null;
    return LastKnownIphoneRecord(
      deviceId: id,
      deviceName: raw['deviceName'] as String?,
      bundleId: raw['bundleId'] as String?,
      lastSeenAt: DateTime.tryParse(raw['lastSeenAtIso'] as String? ?? ''),
    );
  }

  static Future<void> rememberGlobal({
    required String deviceId,
    String? deviceName,
    String? bundleId,
  }) =>
      remember(
        projectRoot: globalSlotKey,
        deviceId: deviceId,
        deviceName: deviceName,
        bundleId: bundleId,
      );

  /// The most recently seen iPhone across all projects — used as a final
  /// fallback when the per-project lookup is empty.
  static Future<LastKnownIphoneRecord?> globalMostRecent() async {
    final LastKnownIphoneRecord? slot = await get(globalSlotKey);
    if (slot != null) return slot;
    final SharedPreferences p = await SharedPreferences.getInstance();
    final Map<String, dynamic> all = _read(p);
    LastKnownIphoneRecord? best;
    DateTime bestAt = DateTime(2000);
    for (final MapEntry<String, dynamic> e in all.entries) {
      final Object? raw = e.value;
      if (raw is! Map<String, dynamic>) continue;
      final String? id = raw['deviceId'] as String?;
      if (id == null || id.isEmpty) continue;
      final DateTime at =
          DateTime.tryParse(raw['lastSeenAtIso'] as String? ?? '') ??
              DateTime(2000);
      if (at.isAfter(bestAt)) {
        bestAt = at;
        best = LastKnownIphoneRecord(
          deviceId: id,
          deviceName: raw['deviceName'] as String?,
          bundleId: raw['bundleId'] as String?,
          lastSeenAt: at,
        );
      }
    }
    return best;
  }

  static Map<String, dynamic> _read(SharedPreferences p) {
    final String? raw = p.getString(_k);
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {/* fall through */}
    return <String, dynamic>{};
  }
}

class LastKnownIphoneRecord {
  const LastKnownIphoneRecord({
    required this.deviceId,
    this.deviceName,
    this.bundleId,
    this.lastSeenAt,
  });

  final String deviceId;
  final String? deviceName;
  final String? bundleId;
  final DateTime? lastSeenAt;

  /// One-line Korean summary for "we're using a remembered device" banners.
  String oneLineKo() {
    final StringBuffer b = StringBuffer();
    b.write(deviceName ?? '(이름 모름)');
    b.write(' · UDID ${deviceId.length > 12 ? deviceId.substring(0, 12) : deviceId}…');
    if (bundleId != null && bundleId!.isNotEmpty) {
      b.write(' · ${bundleId!}');
    }
    if (lastSeenAt != null) {
      final Duration ago = DateTime.now().difference(lastSeenAt!);
      b.write(' · ${_humanAgo(ago)} 전 마지막 사용');
    }
    return b.toString();
  }

  static String _humanAgo(Duration d) {
    if (d.inMinutes < 1) return '방금';
    if (d.inHours < 1) return '${d.inMinutes}분';
    if (d.inDays < 1) return '${d.inHours}시간';
    return '${d.inDays}일';
  }
}
