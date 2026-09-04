import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'app_build_identity.dart';
import 'app_navigator.dart';
import 'silent_log.dart';

/// Periodic self-check: am **I** (the running Delete Fix process) the same
/// build as the one currently installed at `/Applications/Delete Fix.app`?
///
/// Why this exists: `cp -R` over the bundle replaces the on-disk binary
/// while the old process keeps running in RAM. The user then sees a
/// stale version label and thinks the build didn't take. Even worse:
/// `pgrep` showed **5** Delete Fix processes coexisting on 2026-05-21 —
/// the user can't tell which window is which.
///
/// This check runs every 60s. When it detects the on-disk bundle is
/// newer than us, it:
///   1) Logs `zombie_self_detected` to errors.log (incl. our build vs disk build)
///   2) Posts a persistent banner via the messenger key offering to
///      quit-and-relaunch
///
/// The detector reads `/Applications/Delete Fix.app/Contents/Info.plist`'s
/// CFBundleVersion — the most reliable source of the on-disk build id
/// (matches AppBuildIdentity's stamp format `YYMMDDHHmm`).
class ZombieBuildSelfCheck {
  ZombieBuildSelfCheck._();

  static const String _installedAppPath = '/Applications/Delete Fix.app';
  static const Duration _interval = Duration(seconds: 60);
  static Timer? _timer;
  static bool _alreadyWarned = false;

  /// Call once at boot, after [AppBuildIdentity.ensureLoaded].
  static void start() {
    _timer?.cancel();
    _timer = Timer.periodic(_interval, (_) => unawaited(_checkOnce()));
    // First check right away so a stale process is flagged immediately.
    unawaited(_checkOnce());
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
  }

  static Future<void> _checkOnce() async {
    if (_alreadyWarned) return; // Don't re-warn every minute.
    try {
      final String? diskBuild = await _readDiskBundleVersion();
      if (diskBuild == null) return;
      final String myBuild = AppBuildIdentity.instance.versionPlusBuild;
      // `versionPlusBuild` is "1.2.0+2605210156"; the disk Info.plist
      // CFBundleVersion is just "2605210156". Extract the build suffix
      // from mine for an apples-to-apples compare.
      final String myBuildSuffix = myBuild.contains('+')
          ? myBuild.split('+').last
          : myBuild;
      if (myBuildSuffix == diskBuild) return; // we are the on-disk build

      // Numeric YYMMDDHHmm comparison — disk newer than us = we're stale.
      final int myN = int.tryParse(myBuildSuffix) ?? 0;
      final int diskN = int.tryParse(diskBuild) ?? 0;
      if (diskN <= myN) {
        // Disk is same or older (we're newer, e.g. running from a debug
        // build pointing at an older `/Applications` copy). Don't warn —
        // the user's running process is the freshest in their session.
        return;
      }

      _alreadyWarned = true;
      await SilentLog.info(
        'zombie_self_detected',
        'me=$myBuildSuffix disk=$diskBuild '
            '— /Applications has a newer build than this process.',
      );

      // Show a persistent banner. The messenger key may not be ready on
      // the very first tick at cold boot; fall back to a delayed retry.
      _surfaceBanner(meBuild: myBuildSuffix, diskBuild: diskBuild);
    } catch (e, st) {
      debugPrint('ZombieBuildSelfCheck error: $e\n$st');
    }
  }

  static void _surfaceBanner({
    required String meBuild,
    required String diskBuild,
  }) {
    final ScaffoldMessengerState? m =
        DeleteFixNavigator.messengerKey.currentState;
    if (m == null) {
      // Try again in 5s if the UI isn't ready yet.
      Timer(const Duration(seconds: 5), () {
        _surfaceBanner(meBuild: meBuild, diskBuild: diskBuild);
      });
      return;
    }
    m.clearMaterialBanners();
    m.showMaterialBanner(
      MaterialBanner(
        backgroundColor: const Color(0xFFFFF8E1),
        leading: const Icon(Icons.update_rounded, color: Color(0xFF8B6E00)),
        content: Text(
          '▌ 새 Delete Fix 빌드가 /Applications 에 깔려 있어요\n'
          '   이 창은 옛 빌드 (+$meBuild) · 디스크는 +$diskBuild\n'
          '   왼쪽 「지금 재실행」 으로 새 빌드를 띄우면 좀비 프로세스가 사라집니다.',
          style: const TextStyle(fontSize: 13, height: 1.4),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () async {
              m.clearMaterialBanners();
              await _quitAndRelaunch();
            },
            child: const Text('지금 재실행'),
          ),
          TextButton(
            onPressed: () => m.clearMaterialBanners(),
            child: const Text('나중에'),
          ),
        ],
      ),
    );
  }

  /// Spawn a detached helper that waits for our PID to exit, then opens
  /// `/Applications/Delete Fix.app`. Then we politely quit ourselves so
  /// the helper can take over.
  static Future<void> _quitAndRelaunch() async {
    try {
      final int myPid = pid;
      // Detached background shell: wait for our PID to disappear, then
      // open the new build. `disown` so the script lives past our exit.
      await Process.start(
        '/bin/bash',
        <String>[
          '-c',
          'while kill -0 $myPid 2>/dev/null; do sleep 1; done; '
              'sleep 1; '
              "open '/Applications/Delete Fix.app'",
        ],
        mode: ProcessStartMode.detached,
      );
      await SilentLog.info(
        'zombie_self_detected',
        'quit_and_relaunch helper spawned (waitFor pid=$myPid)',
      );
    } catch (e) {
      debugPrint('quit_and_relaunch helper failed: $e');
    }
    // Exit ourselves so the helper can launch the fresh build.
    exit(0);
  }

  /// Read CFBundleVersion from the installed bundle's Info.plist using
  /// the `defaults` CLI (no plist parsing needed). Returns null on any
  /// failure — caller treats null as "can't tell, skip".
  static Future<String?> _readDiskBundleVersion() async {
    final File info = File('$_installedAppPath/Contents/Info.plist');
    if (!await info.exists()) return null;
    try {
      final ProcessResult r = await Process.run(
        'defaults',
        <String>['read', '$_installedAppPath/Contents/Info', 'CFBundleVersion'],
      ).timeout(const Duration(seconds: 3));
      if (r.exitCode != 0) return null;
      final String out = r.stdout.toString().trim();
      return out.isEmpty ? null : out;
    } catch (_) {
      return null;
    }
  }
}
