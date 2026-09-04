import 'dart:io';

import 'app_build_identity.dart';
import 'silent_log.dart';

/// Refreshes Desktop aliases to `/Applications/Delete Fix.app`.
///
/// Matches [scripts/build_release.sh]: stable **Delete Fix · version+build**
/// plus Mac / iPhone companion labels.
abstract final class DeleteFixDesktopShortcuts {
  DeleteFixDesktopShortcuts._();

  static const String appPath = '/Applications/Delete Fix.app';
  static const String macLabel = 'Delete Fix (Mac version)';
  static const String iphoneLabel = 'Delete Fix (iPhone version)';

  /// Primary alias name, e.g. `Delete Fix · 1.2.0+2605181054`.
  static Future<String> latestLabel() async {
    await AppBuildIdentity.instance.ensureLoaded();
    return 'Delete Fix · ${AppBuildIdentity.instance.versionPlusBuild}';
  }

  /// Best-effort — never throws; sandbox may block Desktop writes.
  static Future<bool> refreshLatestOnDesktop({String? versionPlusBuild}) async {
    if (!Platform.isMacOS) return false;
    final Directory app = Directory(appPath);
    if (!await app.exists()) {
      await SilentLog.info(
        'desktop_shortcuts',
        'skip missing $appPath',
      );
      return false;
    }

    final String label = versionPlusBuild != null && versionPlusBuild.isNotEmpty
        ? 'Delete Fix · $versionPlusBuild'
        : await latestLabel();
    final String home = Platform.environment['HOME'] ?? '';
    if (home.isEmpty) return false;
    final String desktop = '$home/Desktop';

    try {
      await _removeStale(desktop);
      final ProcessResult r = await Process.run(
        'osascript',
        <String>[
          '-e',
          '''
tell application "Finder"
  set desktopFolder to POSIX file "$desktop"
  set appPosix to POSIX file "$appPath"

  make alias file to appPosix at desktopFolder
  set name of result to "$label"

  make alias file to appPosix at desktopFolder
  set name of result to "$macLabel"

  make alias file to appPosix at desktopFolder
  set name of result to "$iphoneLabel"
end tell
''',
        ],
      );
      if (r.exitCode != 0) {
        await SilentLog.info(
          'desktop_shortcuts',
          'osascript exit ${r.exitCode} ${r.stderr}',
        );
        return false;
      }
      await SilentLog.info('desktop_shortcuts', 'ok label=$label');
      return true;
    } catch (e, st) {
      await SilentLog.error('desktop_shortcuts', e, stackTrace: st);
      return false;
    }
  }

  static Future<void> _removeStale(String desktop) async {
    final Directory dir = Directory(desktop);
    if (!await dir.exists()) return;
    try {
      await for (final FileSystemEntity e in dir.list()) {
        final String name = e.path.split('/').last;
        if (name == 'Delete Fix') {
          await _safeDelete(e);
          continue;
        }
        if (name.startsWith('Delete Fix ·')) {
          await _safeDelete(e);
          continue;
        }
        if (name == macLabel || name == iphoneLabel) {
          await _safeDelete(e);
          continue;
        }
        if (name.startsWith('v1.DeleteFix.')) {
          await _safeDelete(e);
        }
      }
    } catch (_) {
      // Non-fatal.
    }
  }

  static Future<void> _safeDelete(FileSystemEntity e) async {
    try {
      if (e is Directory) {
        await e.delete(recursive: true);
      } else {
        await e.delete();
      }
    } catch (_) {}
  }
}
