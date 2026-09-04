import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

/// Tracks how often each known failure pattern occurred (persisted) so we can
/// tell the user when the same Xcode/Flutter issue happened again.
class FailurePatternMemory {
  FailurePatternMemory._();

  static const String _prefix = 'fp_hit_';

  /// In-session + disk-backed counts.
  static final Map<String, int> _hits = <String, int>{};

  static Future<void> bootstrap() async {
    try {
      final SharedPreferences p = await SharedPreferences.getInstance();
      for (final String k in p.getKeys()) {
        if (k.startsWith(_prefix)) {
          _hits[k.substring(_prefix.length)] = p.getInt(k) ?? 0;
        }
      }
    } catch (_) {/* ignore */}
  }

  /// Increments hit count for [patternId]. Returns true if this pattern had
  /// been seen before (previous count ≥ 1), i.e. likely repeat for the user.
  static bool recordAndWasRepeated(String patternId) {
    final int prev = _hits[patternId] ?? 0;
    final int next = prev + 1;
    _hits[patternId] = next;
    unawaited(_persist(patternId, next));
    return prev > 0;
  }

  static Future<void> _persist(String patternId, int n) async {
    try {
      final SharedPreferences p = await SharedPreferences.getInstance();
      await p.setInt('$_prefix$patternId', n);
    } catch (_) {/* ignore */}
  }
}
