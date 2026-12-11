import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_build_identity.dart';
import 'error_actions.dart';
import '../l10n/delete_fix_strings.dart';

/// Canonical install path used by [scripts/build_release.sh].
const String kDeleteFixInstalledAppPath = '/Applications/Delete Fix.app';

/// Explains which row to enable in macOS Full Disk Access (vs unrelated
/// "applet" entries).
Future<void> showFullDiskAccessGuideSheet(BuildContext context) async {
  final DeleteFixStrings s = DeleteFixStrings.current();
  final AppBuildIdentity id = AppBuildIdentity.instance;
  final String displayName = id.appName;
  final String stamp = id.uiStamp;
  final String bundleId = id.bundleIdentifier;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext ctx) {
      final MediaQueryData mq = MediaQuery.of(ctx);
      return Padding(
        padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.12),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      Icons.verified_user_outlined,
                      color: Colors.lightBlue.shade700,
                      size: 28,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        s.whichFullDiskEntry,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  s.fdaGuideLead(displayName),
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.45,
                    color: Colors.grey.shade800,
                  ),
                ),
                const SizedBox(height: 14),
                _Bullet(text: s.fdaGuideLookFor(displayName, stamp)),
                _Bullet(text: s.fdaGuideNotApplet),
                _Bullet(text: s.fdaGuidePlusPath(kDeleteFixInstalledAppPath)),
                const SizedBox(height: 8),
                SelectableText(
                  '${s.fdaCopyBundleId}: $bundleId',
                  style: TextStyle(
                    fontSize: 12,
                    fontFamily: 'Menlo',
                    color: Colors.grey.shade800,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () =>
                      unawaited(FixShortcuts.openFullDiskAccessSettings()),
                  icon: const Icon(Icons.open_in_new_rounded),
                  label: Text(s.fullDiskAccess),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    if (await Directory(kDeleteFixInstalledAppPath).exists()) {
                      await FixShortcuts.revealInFinder(
                        kDeleteFixInstalledAppPath,
                      );
                    } else {
                      if (!ctx.mounted) return;
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        SnackBar(
                          content: Text(
                            s.fdaMissingInstall(kDeleteFixInstalledAppPath),
                          ),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.folder_open_rounded),
                  label: Text(s.fdaRevealInFinder),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: bundleId));
                    if (!ctx.mounted) return;
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(content: Text(s.fdaCopiedBundle(bundleId))),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded),
                  label: Text(s.fdaCopyBundleId),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _Bullet extends StatelessWidget {
  const _Bullet({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '• ',
            style: TextStyle(fontSize: 14, color: Colors.grey.shade800),
          ),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: Colors.grey.shade900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
