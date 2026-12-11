import 'failure_patterns.dart';

/// Safe `Icons.*` replacements when Flutter SDK lacks a newer Material name.
abstract final class DartMaterialIconAutofix {
  DartMaterialIconAutofix._();

  /// `missingName` → `replacementName` (both without `Icons.` prefix).
  static const Map<String, String> knownReplacements = <String, String>{
    'headphones_off': 'headset_off',
  };

  static final RegExp _memberNotFoundRe = RegExp(
    r"Member not found: '([^']+)'",
  );

  static bool messageLooksLikeMissingIcon(String message) =>
      failureLogLooksLikeDartMissingMaterialIcon(message);

  static String? replacementForMessage(String message) {
    final RegExpMatch? m = _memberNotFoundRe.firstMatch(message);
    if (m == null) return null;
    final String? missing = m.group(1);
    if (missing == null || missing.isEmpty) return null;
    return knownReplacements[missing];
  }

  /// Replaces `Icons.<missing>` with `Icons.<replacement>` on [line].
  static String? patchLineForMissingIcon({
    required String line,
    required String missingName,
    required String replacementName,
  }) {
    final String from = 'Icons.$missingName';
    final String to = 'Icons.$replacementName';
    if (!line.contains(from)) return null;
    final String next = line.replaceAll(from, to);
    return next == line ? null : next;
  }

  static const String pythonAutofixSource = r'''
"""Delete Fix · missing Material Icons.* member — safe known replacements."""
import re
import sys

REPLACEMENTS = {
    "headphones_off": "headset_off",
}

def main():
    if len(sys.argv) < 3:
        sys.exit(2)
    root, log_path = sys.argv[1], sys.argv[2]
    try:
        with open(log_path, "r", encoding="utf-8", errors="replace") as f:
            log = f.read()
    except OSError:
        sys.exit(2)

    m = re.search(
        r"lib/[^\s:]+\.dart:(\d+):\d+:\s*Error:\s*Member not found: '([^']+)'",
        log,
    )
    if not m:
        sys.exit(2)

    line_no = int(m.group(1))
    missing = m.group(2)
    replacement = REPLACEMENTS.get(missing)
    if not replacement:
        sys.exit(2)

    path_m = re.search(
        r"(lib/[^\s:]+\.dart):\d+:\d+:\s*Error:\s*Member not found: '" + re.escape(missing) + r"'",
        log,
    )
    if not path_m:
        sys.exit(2)
    rel = path_m.group(1)

    import os
    full = rel if rel.startswith("/") else os.path.join(root, rel)
    if not os.path.isfile(full):
        sys.exit(2)

    with open(full, "r", encoding="utf-8") as f:
        lines = f.readlines()
    idx = line_no - 1
    if idx < 0 or idx >= len(lines):
        sys.exit(2)

    old_from = "Icons." + missing
    new_to = "Icons." + replacement
    if old_from not in lines[idx]:
        sys.exit(2)

    lines[idx] = lines[idx].replace(old_from, new_to)
    with open(full, "w", encoding="utf-8") as f:
        f.writelines(lines)

    print(f"[dart-icon-autofix] Icons.{missing} -> Icons.{replacement} @ {rel}:{line_no}")
    sys.exit(0)

if __name__ == "__main__":
    main()
''';
}
