import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Last Android device serial used for `adb install` per project.
class LastKnownAndroidPerProject {
  LastKnownAndroidPerProject._();

  static const String _k = 'df_last_known_android_per_project_v1';

  static Future<void> remember({
    required String projectRoot,
    required String adbSerial,
    String? deviceLabel,
    String? applicationId,
  }) async {
    if (projectRoot.trim().isEmpty || adbSerial.trim().isEmpty) return;
    final SharedPreferences p = await SharedPreferences.getInstance();
    final Map<String, dynamic> all = _read(p);
    all[projectRoot] = <String, dynamic>{
      'adbSerial': adbSerial.trim(),
      if (deviceLabel != null && deviceLabel.trim().isNotEmpty)
        'deviceLabel': deviceLabel.trim(),
      if (applicationId != null && applicationId.trim().isNotEmpty)
        'applicationId': applicationId.trim(),
      'lastSeenAtIso': DateTime.now().toIso8601String(),
    };
    await p.setString(_k, jsonEncode(all));
  }

  static Future<LastKnownAndroidRecord?> get(String projectRoot) async {
    if (projectRoot.trim().isEmpty) return null;
    final SharedPreferences p = await SharedPreferences.getInstance();
    final Object? raw = _read(p)[projectRoot];
    if (raw is! Map<String, dynamic>) return null;
    final String? serial = raw['adbSerial'] as String?;
    if (serial == null || serial.isEmpty) return null;
    return LastKnownAndroidRecord(
      adbSerial: serial,
      deviceLabel: raw['deviceLabel'] as String?,
      applicationId: raw['applicationId'] as String?,
      lastSeenAt:
          DateTime.tryParse(raw['lastSeenAtIso'] as String? ?? ''),
    );
  }

  static Future<LastKnownAndroidRecord?> globalMostRecent() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    final Map<String, dynamic> all = _read(p);
    LastKnownAndroidRecord? best;
    DateTime bestAt = DateTime(2000);
    for (final MapEntry<String, dynamic> e in all.entries) {
      final Object? raw = e.value;
      if (raw is! Map<String, dynamic>) continue;
      final String? serial = raw['adbSerial'] as String?;
      if (serial == null || serial.isEmpty) continue;
      final DateTime at =
          DateTime.tryParse(raw['lastSeenAtIso'] as String? ?? '') ??
              DateTime(2000);
      if (at.isAfter(bestAt)) {
        bestAt = at;
        best = LastKnownAndroidRecord(
          adbSerial: serial,
          deviceLabel: raw['deviceLabel'] as String?,
          applicationId: raw['applicationId'] as String?,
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
    } catch (_) {}
    return <String, dynamic>{};
  }
}

class LastKnownAndroidRecord {
  const LastKnownAndroidRecord({
    required this.adbSerial,
    this.deviceLabel,
    this.applicationId,
    this.lastSeenAt,
  });

  final String adbSerial;
  final String? deviceLabel;
  final String? applicationId;
  final DateTime? lastSeenAt;

  String oneLineKo() {
    final StringBuffer b = StringBuffer();
    b.write(deviceLabel ?? adbSerial);
    if (lastSeenAt != null) {
      final Duration ago = DateTime.now().difference(lastSeenAt!);
      if (ago.inDays > 0) {
        b.write(' · ${ago.inDays}일 전');
      } else if (ago.inHours > 0) {
        b.write(' · ${ago.inHours}시간 전');
      }
    }
    return b.toString();
  }
}
