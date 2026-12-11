import 'dart:async';
import 'dart:io';

/// Helpers for the third-party `ios-deploy` CLI — the lockdownd-path install
/// tool that works when CoreDevice / `devicectl` is broken. Finder uses the
/// same lockdownd stack, so any time the user can see the iPhone in Finder
/// `ios-deploy` should also be able to install onto it.
///
/// `ios-deploy` is a Homebrew formula maintained by the Cordova community,
/// installed without sudo via `brew install ios-deploy`. We'll check for it
/// and, if missing, offer to bootstrap it.
class IosDeployBootstrap {
  IosDeployBootstrap._();

  /// Resolves `ios-deploy` on PATH. Returns its absolute path or null.
  static Future<String?> resolvePath() async {
    try {
      final ProcessResult r =
          await Process.run('which', const <String>['ios-deploy']);
      if (r.exitCode != 0) return null;
      final String p = r.stdout.toString().trim().split('\n').first.trim();
      return p.isEmpty ? null : p;
    } catch (_) {
      return null;
    }
  }

  /// Resolves Homebrew's `brew` binary on PATH. Apple Silicon Macs install
  /// brew at `/opt/homebrew/bin/brew`; Intel Macs use `/usr/local/bin/brew`.
  /// We check both explicit locations as fallbacks for users whose login
  /// shell hasn't been sourced (e.g. when Delete Fix is launched from
  /// Finder rather than from a terminal).
  static Future<String?> resolveBrewPath() async {
    try {
      final ProcessResult r =
          await Process.run('which', const <String>['brew']);
      if (r.exitCode == 0) {
        final String p = r.stdout.toString().trim().split('\n').first.trim();
        if (p.isNotEmpty) return p;
      }
    } catch (_) {/* fall through */}
    for (final String candidate in const <String>[
      '/opt/homebrew/bin/brew',
      '/usr/local/bin/brew',
    ]) {
      if (await File(candidate).exists()) return candidate;
    }
    return null;
  }

  /// True iff `ios-deploy` is already on PATH.
  static Future<bool> isInstalled() async {
    return (await resolvePath()) != null;
  }

  /// Attempts to install `ios-deploy` via Homebrew. Streams each line to
  /// [log]. Returns a [IosDeployBootstrapResult] with the final binary path
  /// (if any) and elapsed time. **Never throws** — install failures are
  /// reported in `result.error`.
  ///
  /// This is safe to call from anywhere: brew installs to a user-writable
  /// prefix on Apple Silicon (`/opt/homebrew`) and the user's home prefix on
  /// Intel, no sudo needed.
  static Future<IosDeployBootstrapResult> installViaBrew({
    void Function(String line)? log,
  }) async {
    final void Function(String) put = log ?? ((_) {});
    final DateTime t0 = DateTime.now();

    final String? brew = await resolveBrewPath();
    if (brew == null) {
      put('▌ ✗ Homebrew(`brew`) 를 찾지 못했어요. 먼저 brew.sh 의 안내대로 '
          'Homebrew 를 설치해 주세요. 그 다음 「재설치」를 다시 누르면 '
          'Delete Fix 가 ios-deploy 를 자동으로 설치합니다.');
      return IosDeployBootstrapResult(
        binaryPath: null,
        durationMs: DateTime.now().difference(t0).inMilliseconds,
        error: 'brew_not_found',
      );
    }

    put('▌ → ios-deploy 설치 중 (`$brew install ios-deploy`) — 30초~2분');
    try {
      final Process proc = await Process.start(
        brew,
        const <String>['install', 'ios-deploy'],
      );
      final Future<void> stdoutDone = proc.stdout.transform(
        const SystemEncoding().decoder,
      ).listen((String chunk) {
        for (final String line in chunk.split('\n')) {
          final String t = line.trim();
          if (t.isEmpty) continue;
          put('   $t');
        }
      }).asFuture<void>();
      final Future<void> stderrDone = proc.stderr.transform(
        const SystemEncoding().decoder,
      ).listen((String chunk) {
        for (final String line in chunk.split('\n')) {
          final String t = line.trim();
          if (t.isEmpty) continue;
          put('   $t');
        }
      }).asFuture<void>();
      final int exitCode = await proc.exitCode
          .timeout(const Duration(minutes: 5), onTimeout: () {
        proc.kill(ProcessSignal.sigterm);
        return -1;
      });
      await stdoutDone;
      await stderrDone;
      final int ms = DateTime.now().difference(t0).inMilliseconds;
      if (exitCode != 0) {
        put('▌ ✗ ios-deploy 설치 실패 (exit $exitCode). 직접 `brew install '
            'ios-deploy` 를 터미널에서 실행해 보세요.');
        return IosDeployBootstrapResult(
          binaryPath: null,
          durationMs: ms,
          error: 'brew_exit_$exitCode',
        );
      }
      final String? path = await resolvePath();
      if (path == null) {
        put('▌ ⚠ brew install 은 성공으로 보이는데 ios-deploy 가 PATH 에 없어요. '
            'shell 을 다시 켜고 시도하거나 터미널에서 `which ios-deploy` 를 확인하세요.');
        return IosDeployBootstrapResult(
          binaryPath: null,
          durationMs: ms,
          error: 'installed_but_not_on_path',
        );
      }
      put('▌ ✓ ios-deploy 설치 완료 (`$path`) — '
          '소요 ${(ms / 1000).toStringAsFixed(1)}초');
      return IosDeployBootstrapResult(
        binaryPath: path,
        durationMs: ms,
        error: null,
      );
    } catch (e) {
      return IosDeployBootstrapResult(
        binaryPath: null,
        durationMs: DateTime.now().difference(t0).inMilliseconds,
        error: 'exception: $e',
      );
    }
  }
}

class IosDeployBootstrapResult {
  const IosDeployBootstrapResult({
    required this.binaryPath,
    required this.durationMs,
    required this.error,
  });

  final String? binaryPath;
  final int durationMs;
  final String? error;

  bool get installed => binaryPath != null;
}
