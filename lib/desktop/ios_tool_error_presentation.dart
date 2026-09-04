import 'package:flutter/material.dart';

import '../l10n/delete_fix_strings.dart';

/// Turns long `devicectl` / CoreDevice stderr into a short headline + tips, and
/// keeps the raw text for an expandable "technical details" panel.
class IosToolErrorPresentation {
  const IosToolErrorPresentation({
    required this.headline,
    required this.bodyLines,
    required this.raw,
  });

  final String headline;
  final List<String> bodyLines;
  final String raw;

  static IosToolErrorPresentation fromRaw(String raw, DeleteFixStrings s) {
    final String t = raw.trim();
    final String lower = t.toLowerCase();

    final bool coreDevice =
        lower.contains('coredeviceerror') ||
        lower.contains('com.apple.dt.coredeviceerror') ||
        lower.contains('error 4000') ||
        lower.contains('0xfa0');
    final bool invalidated =
        lower.contains('connection was invalidated') ||
        lower.contains('could not be established') ||
        lower.contains('transport error') ||
        lower.contains('operation timed out');

    if (coreDevice || invalidated) {
      return IosToolErrorPresentation(
        headline: s.errorCoreDeviceHeadline,
        bodyLines: <String>[
          s.errorCoreDeviceLine1,
          s.errorCoreDeviceLine2,
          s.errorCoreDeviceLine3,
          s.errorCoreDeviceLine4,
          s.errorCoreDeviceLine5,
          s.errorCoreDeviceLine6,
        ],
        raw: t,
      );
    }

    if (lower.contains('xcrun') && lower.contains('devicectl')) {
      return IosToolErrorPresentation(
        headline: s.errorDevicectlHeadline,
        bodyLines: <String>[
          s.errorDevicectlLine1,
          s.errorDevicectlLine2,
        ],
        raw: t,
      );
    }

    return IosToolErrorPresentation(
      headline: s.errorGenericHeadline,
      bodyLines: <String>[
        s.errorGenericLine1,
        s.errorGenericLine2,
      ],
      raw: t,
    );
  }

  static Widget richBody(BuildContext _, List<String> lines) {
    final TextStyle base = TextStyle(
      fontSize: 13,
      height: 1.4,
      color: Colors.grey.shade800,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: lines.map((String line) {
        if (line.contains('**')) {
          final parts = line.split('**');
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text.rich(
              TextSpan(
                style: base,
                children: _spansFromBoldParts(parts, base),
              ),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(line, style: base),
        );
      }).toList(),
    );
  }

  static List<InlineSpan> _spansFromBoldParts(
    List<String> parts,
    TextStyle base,
  ) {
    final List<InlineSpan> out = <InlineSpan>[];
    for (var i = 0; i < parts.length; i++) {
      final bool bold = i.isOdd;
      out.add(
        TextSpan(
          text: parts[i],
          style: bold
              ? base.copyWith(fontWeight: FontWeight.w800)
              : base,
        ),
      );
    }
    return out;
  }
}
