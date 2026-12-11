import 'dart:convert';
import 'dart:io';

/// Durable, append-only history for iPhone build/install attempts started by
/// Delete Fix. The live job log remains useful for detail; this records the
/// version and outcome after that log is replaced by a later task.
abstract final class IosBuildInstallHistory {
  static String get logPath {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/Delete Fix/iphone_install_attempts.jsonl';
  }

  static Future<void> recordStarted({
    required String attemptId,
    required String projectRoot,
    required String bundleId,
    required String deviceId,
    required String sourceVersion,
    required String route,
    required String logPath,
  }) => _append(<String, Object?>{
    'event': 'started',
    'attemptId': attemptId,
    'at': DateTime.now().toUtc().toIso8601String(),
    'projectRoot': projectRoot,
    'bundleId': bundleId,
    'deviceId': deviceId,
    'sourceVersion': sourceVersion,
    'route': route,
    'terminalLog': logPath,
  });

  static Future<void> recordPreflightFailure({
    required String attemptId,
    required String projectRoot,
    required String bundleId,
    required String deviceId,
    required String sourceVersion,
    required String route,
    required String reason,
  }) => _append(<String, Object?>{
    'event': 'finished',
    'attemptId': attemptId,
    'at': DateTime.now().toUtc().toIso8601String(),
    'projectRoot': projectRoot,
    'bundleId': bundleId,
    'deviceId': deviceId,
    'sourceVersion': sourceVersion,
    'route': route,
    'installStatus': 'not_started',
    'launchStatus': 'not_started',
    'result': 'failed',
    'failureStage': 'preflight',
    'reason': reason,
  });

  static Future<void> recordInAppInstallFinished({
    required String attemptId,
    required String projectRoot,
    required String bundleId,
    required String deviceId,
    required String sourceVersion,
    required String route,
    required String builtBuild,
    required int exitCode,
    required bool cancelled,
  }) => _append(<String, Object?>{
    'event': 'finished',
    'attemptId': attemptId,
    'at': DateTime.now().toUtc().toIso8601String(),
    'projectRoot': projectRoot,
    'bundleId': bundleId,
    'deviceId': deviceId,
    'sourceVersion': sourceVersion,
    'builtBuild': builtBuild,
    'route': route,
    'installStatus': cancelled
        ? 'cancelled'
        : exitCode == 0
        ? 'installed'
        : 'failed',
    'launchStatus': 'not_recorded',
    'result': cancelled ? 'cancelled' : exitCode == 0 ? 'success' : 'failed',
    'exitCode': exitCode,
  });

  static Future<void> _append(Map<String, Object?> event) async {
    try {
      final File file = File(logPath);
      await file.parent.create(recursive: true);
      final RandomAccessFile out = await file.open(mode: FileMode.append);
      try {
        await out.lock(FileLock.exclusive);
        await out.writeString('${jsonEncode(event)}\n');
        await out.flush();
      } finally {
        await out.unlock();
        await out.close();
      }
    } catch (_) {
      // Diagnostics must never block a requested installation.
    }
  }

  /// Shell run after the terminal wrapper has its final exit status. It adds
  /// the built version, device-installed version readback, and launch state.
  static String terminalFinishBlock({
    required String attemptId,
    required String projectRoot,
    required String bundleId,
    required String deviceId,
    required String sourceVersion,
    required String route,
    required String logPath,
  }) {
    String q(String value) => "'${value.replaceAll("'", "'\\''")}'";
    final String home = Platform.environment['HOME'] ?? '/tmp';
    final String historyPath =
        '$home/Library/Logs/Delete Fix/iphone_install_attempts.jsonl';
    return '''
DF_IOS_HISTORY_ATTEMPT=${q(attemptId)}
DF_IOS_HISTORY_PROJECT=${q(projectRoot)}
DF_IOS_HISTORY_BUNDLE=${q(bundleId)}
DF_IOS_HISTORY_DEVICE=${q(deviceId)}
DF_IOS_HISTORY_SOURCE_VERSION=${q(sourceVersion)}
DF_IOS_HISTORY_ROUTE=${q(route)}
DF_IOS_HISTORY_TERMINAL_LOG=${q(logPath)}
DF_IOS_HISTORY_EXIT="\$DELETEFIX_STATUS"
DF_IOS_HISTORY_BUILT_VERSION="\$(/usr/bin/sed -nE 's/.*>> built app version: ([^[:space:]]+).*/\\1/p' "\$DELETEFIX_LOG" 2>/dev/null | /usr/bin/tail -n 1)"
DF_IOS_HISTORY_BUILT_BUILD="\$(/usr/bin/sed -nE 's/.*>> built app version: [^+[:space:]]+\\+([^[:space:]]+).*/\\1/p' "\$DELETEFIX_LOG" 2>/dev/null | /usr/bin/tail -n 1)"
DF_IOS_HISTORY_INSTALLED_BUILD="\$(/usr/bin/sed -nE 's/.*>> installed app build \\(device\\): ([^[:space:]]+).*/\\1/p' "\$DELETEFIX_LOG" 2>/dev/null | /usr/bin/tail -n 1)"
if /usr/bin/grep -q 'OK: app process is running on device' "\$DELETEFIX_LOG" 2>/dev/null; then
  DF_IOS_HISTORY_LAUNCH=running
elif /usr/bin/grep -Eq 'app still exits immediately|app process is not running now' "\$DELETEFIX_LOG" 2>/dev/null; then
  DF_IOS_HISTORY_LAUNCH=exited
elif /usr/bin/grep -q '설치 완료 · 자동 실행만 폰 잠금' "\$DELETEFIX_LOG" 2>/dev/null; then
  DF_IOS_HISTORY_LAUNCH=locked
elif /usr/bin/grep -q 'OK: app launched on device' "\$DELETEFIX_LOG" 2>/dev/null; then
  DF_IOS_HISTORY_LAUNCH=launched_unverified
else
  DF_IOS_HISTORY_LAUNCH=unknown
fi
if /usr/bin/grep -Eq 'iPhone 설치 실패|FAIL: devicectl install|flutter install 실패' "\$DELETEFIX_LOG" 2>/dev/null; then
  DF_IOS_HISTORY_INSTALL=failed
elif [ -n "\$DF_IOS_HISTORY_INSTALLED_BUILD" ] || /usr/bin/grep -Eq 'installed bundle id \\(per devicectl\\): [^?]' "\$DELETEFIX_LOG" 2>/dev/null; then
  DF_IOS_HISTORY_INSTALL=installed
elif [ "\$DF_IOS_HISTORY_EXIT" = 0 ]; then
  DF_IOS_HISTORY_INSTALL=completed_unverified
elif [ -n "\$DF_IOS_HISTORY_BUILT_VERSION" ]; then
  DF_IOS_HISTORY_INSTALL=failed_after_build
else
  DF_IOS_HISTORY_INSTALL=not_confirmed
fi
export DF_IOS_HISTORY_ATTEMPT DF_IOS_HISTORY_PROJECT DF_IOS_HISTORY_BUNDLE
export DF_IOS_HISTORY_DEVICE DF_IOS_HISTORY_SOURCE_VERSION DF_IOS_HISTORY_ROUTE
export DF_IOS_HISTORY_TERMINAL_LOG DF_IOS_HISTORY_EXIT
export DF_IOS_HISTORY_BUILT_VERSION DF_IOS_HISTORY_BUILT_BUILD
export DF_IOS_HISTORY_INSTALLED_BUILD DF_IOS_HISTORY_INSTALL DF_IOS_HISTORY_LAUNCH
export DELETEFIX_IOS_HISTORY_PATH=${q(historyPath)}
python3 - <<'DELETEFIX_IOS_INSTALL_HISTORY_PY' 2>/dev/null || true
import datetime, fcntl, json, os, re, subprocess, tempfile

bundle = os.environ.get('DF_IOS_HISTORY_BUNDLE', '')
device = os.environ.get('DF_IOS_HISTORY_DEVICE', '')
installed_build = os.environ.get('DF_IOS_HISTORY_INSTALLED_BUILD') or None
installed_short = None
if device and bundle:
    try:
        with tempfile.NamedTemporaryFile(suffix='.json') as tmp:
            result = subprocess.run(
                ['xcrun', 'devicectl', 'device', 'info', 'apps', '--device', device,
                 '--json-output', tmp.name], capture_output=True, text=True, timeout=30)
            if result.returncode == 0:
                with open(tmp.name, encoding='utf-8') as source:
                    data = json.load(source)
                def find_app(node):
                    if isinstance(node, dict):
                        bid = node.get('bundleIdentifier') or node.get('bundleID') or node.get('identifier')
                        if bid == bundle:
                            return node
                        for value in node.values():
                            found = find_app(value)
                            if found is not None:
                                return found
                    elif isinstance(node, list):
                        for value in node:
                            found = find_app(value)
                            if found is not None:
                                return found
                    return None
                app = find_app(data)
                if app:
                    installed_build = (app.get('buildVersion') or app.get('bundleVersion')
                                       or app.get('CFBundleVersion') or installed_build)
                    installed_short = (app.get('shortVersionString')
                                       or app.get('CFBundleShortVersionString')
                                       or app.get('shortVersion') or app.get('marketingVersion'))
    except Exception:
        pass

def optional(value):
    value = (value or '').strip()
    return value or None

event = {
    'event': 'finished',
    'attemptId': os.environ.get('DF_IOS_HISTORY_ATTEMPT'),
    'at': datetime.datetime.now(datetime.timezone.utc).isoformat(),
    'projectRoot': os.environ.get('DF_IOS_HISTORY_PROJECT'),
    'bundleId': bundle or None,
    'deviceId': device or None,
    'sourceVersion': optional(os.environ.get('DF_IOS_HISTORY_SOURCE_VERSION')),
    'builtVersion': optional(os.environ.get('DF_IOS_HISTORY_BUILT_VERSION')),
    'builtBuild': optional(os.environ.get('DF_IOS_HISTORY_BUILT_BUILD')),
    'installedVersion': optional(installed_short),
    'installedBuild': optional(str(installed_build) if installed_build else None),
    'route': os.environ.get('DF_IOS_HISTORY_ROUTE'),
    'installStatus': os.environ.get('DF_IOS_HISTORY_INSTALL'),
    'launchStatus': os.environ.get('DF_IOS_HISTORY_LAUNCH'),
    'result': 'success' if (os.environ.get('DF_IOS_HISTORY_EXIT') == '0'
                            and os.environ.get('DF_IOS_HISTORY_INSTALL') != 'failed')
              else 'failed',
    'exitCode': os.environ.get('DF_IOS_HISTORY_EXIT'),
    'terminalLog': os.environ.get('DF_IOS_HISTORY_TERMINAL_LOG'),
}
path = os.environ.get('DELETEFIX_IOS_HISTORY_PATH', '')
if path:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    raw = (json.dumps(event, ensure_ascii=False, separators=(',', ':')) + '\\n').encode()
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        os.write(fd, raw)
        os.fsync(fd)
    finally:
        fcntl.flock(fd, fcntl.LOCK_UN)
        os.close(fd)
DELETEFIX_IOS_INSTALL_HISTORY_PY
''';
  }
}
