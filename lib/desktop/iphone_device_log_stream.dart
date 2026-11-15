import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'agent_live_context.dart';
import 'failure_patterns.dart';
import 'iphone_hardware_udid_resolver.dart';
import 'jobs.dart';
import 'silent_log.dart';

/// Live iPhone unified log relay → job drawer, agent context, disk, clipboard.
abstract final class IphoneDeviceLogStream {
  IphoneDeviceLogStream._();

  static const String logFolderName = 'Delete Fix';
  static const String logFileName = 'iphone_live.log';

  static String get liveLogPath {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/$logFolderName/$logFileName';
  }

  static String iphoneMirroringAppPath =
      '/System/Applications/iPhone Mirroring.app';

  /// Opens iPhone Mirroring, streams [idevicesyslog] filtered by [bundleId]
  /// / [processName], mirrors into the job drawer, and auto-copies fault lines.
  static Future<void> startSession({
    required String coreDeviceUuid,
    String? bundleId,
    String? processName,
    String? projectRoot,
    String? deviceLabel,
    bool openMirroring = true,
    bool autoCopyFaults = true,
    Future<void> Function()? onLogSetupFinished,
  }) async {
    if (!Platform.isMacOS) {
      await onLogSetupFinished?.call();
      return;
    }

    final String? hardwareUdid =
        await IphoneHardwareUdidResolver.resolveFromCoreDeviceUuid(
      coreDeviceUuid,
    );
    if (hardwareUdid == null) {
      final Job j = JobController.instance.add(
        title: 'iPhone 라이브 로그',
        subtitle: bundleId ?? coreDeviceUuid,
      );
      j.appendLine(
        '✗ hardware UDID 를 devicectl 목록에서 찾지 못했어요. '
        'USB 직결·잠금 해제·「기기 다시 검색」 후 재시도하세요.',
      );
      j.markFailed();
      await onLogSetupFinished?.call();
      return;
    }

    final String ideviceSyslog = await _resolveIdeviceSyslog();
    if (ideviceSyslog.isEmpty) {
      final Job j = JobController.instance.add(
        title: 'iPhone 라이브 로그',
        subtitle: bundleId ?? coreDeviceUuid,
      );
      j.appendLine(
        '✗ idevicesyslog 없음 — `brew install libimobiledevice` 후 재시도하세요.',
      );
      j.markFailed();
      await onLogSetupFinished?.call();
      return;
    }

    if (openMirroring) {
      await _openIphoneMirroring();
    }

    final String filterLabel = bundleId ?? processName ?? '전체';
    final Job job = JobController.instance.add(
      title: 'iPhone 라이브 로그',
      subtitle: '$filterLabel · ${deviceLabel ?? hardwareUdid}',
    );
    job.setFailureActions(<JobAction>[
      JobAction(
        label: '로그 번들 복사 (Cursor용)',
        tag: 'iphone_log_copy_bundle',
        run: () async => copyLiveBundleToClipboard(job: job),
      ),
      JobAction(
        label: 'iPhone 미러링 열기',
        tag: 'iphone_log_open_mirror',
        run: () async => _openIphoneMirroring(),
      ),
      JobAction(
        label: 'agent_live_context 열기',
        tag: 'iphone_log_open_agent_ctx',
        run: () async {
          await Process.run('open', <String>[AgentLiveContext.globalMarkdownPath]);
        },
      ),
    ]);

    job.appendLine('▌ Delete Fix · iPhone 라이브 로그 세션');
    job.appendLine('▌ hardware UDID: $hardwareUdid');
    if (bundleId != null) job.appendLine('▌ 필터 번들: $bundleId');
    if (processName != null) job.appendLine('▌ 필터 프로세스: $processName');
    job.appendLine('▌ 저장: $liveLogPath');
    job.appendLine('▌ Cursor: `~/Library/Logs/Delete Fix/agent_live_context.md`');
    job.appendLine(
      '▌ 폰에서 앱을 열고 재현하세요 — 오류 줄은 자동으로 클립보드에 복사됩니다.',
    );
    job.appendLine('▌ 취소를 누르면 스트림이 멈춥니다.');

    AgentLiveContext.beginIphoneLogSession(
      bundleId: bundleId,
      projectRoot: projectRoot,
      deviceId: coreDeviceUuid,
    );

    final List<String> ring = <String>[];
    DateTime lastClipboard = DateTime.fromMillisecondsSinceEpoch(0);

    final Process proc = await Process.start(
      ideviceSyslog,
      <String>['-u', hardwareUdid],
      environment: Platform.environment,
    );
    job.bindActiveChildProcess(proc);

    bool debugLaunchDiagnosisShown = false;

    Future<void> handleLine(String line) async {
      if (!_lineMatches(line, bundleId: bundleId, processName: processName)) {
        return;
      }
      job.appendLine('│ $line', fromChild: true);
      ring.add(line);
      while (ring.length > 400) {
        ring.removeAt(0);
      }
      await _appendDisk(line);
      AgentLiveContext.noteIphoneLogLines(<String>[line]);

      if (!debugLaunchDiagnosisShown &&
          failureLogLooksLikeStandaloneDebugFlutterEngineLaunchFail(
            ring.join('\n'),
          )) {
        debugLaunchDiagnosisShown = true;
        job.appendLine('');
        job.appendLine('▌ ─── Delete Fix 자동 진단 ───');
        job.appendLine(
          '▌ 원인: 폰에 깔린 앱이 **debug 빌드**예요. Flutter debug 빌드는 '
          'Xcode/Flutter 디버거가 붙어 있어야만 엔진이 뜨고, 홈 화면에서 '
          '단독 실행하면 iOS가 ptrace 권한을 막아 스플래시 직후 죽습니다 '
          '("Cannot create a FlutterEngine instance in debug mode" / '
          '"system-debug children" deny). 앱 코드 버그가 아니라 '
          '**배포 빌드 종류**의 문제입니다.',
        );
        job.appendLine(
          '▌ Delete Fix가 연결된 같은 프로젝트와 앱 ID를 확인한 뒤 '
          '**release** 빌드로 자동 복구를 시도합니다. '
          '수동 복구도 아래 작업에서 다시 실행할 수 있어요 — '
          '`flutter build ios --debug` 로 만든 .app 을 그냥 설치하면 안 됩니다.',
        );
        job.appendLine(
          '▌ 재발 방지: Delete Fix 설치/재설치는 항상 release로 빌드하도록 '
          '고정되어 있어요 — 이 진단이 다시 뜨면 Xcode에서 직접 debug .app 을 '
          '만들어 사이드로드했는지부터 확인하세요.',
        );
        final InstallerPipeline pipeline = InstallerPipeline(
          deviceId: coreDeviceUuid,
        );
        job.appendLine(
          '▌ 확인된 Debug 엔진 실행 실패 — 안전 검사 후 자동 복구를 시작합니다.',
        );
        final bool repaired = await pipeline.repairStandaloneDebugFlutter(
          job: job,
          projectRoot: projectRoot,
          bundleId: bundleId,
        );
        if (repaired) {
          job.appendLine(
            '▌ Release 복구·설치 작업을 완료했습니다. iPhone에서 앱이 열리는지 확인하세요.',
          );
        } else {
          pipeline.offerStandaloneDebugFlutterRepair(
            job: job,
            projectRoot: projectRoot,
            bundleId: bundleId,
          );
          job.appendLine(
            '▌ 자동 복구가 완료되지 않아 수동 복구 작업을 남겼습니다.',
          );
        }
      }

      if (!autoCopyFaults || !_looksLikeFault(line)) return;
      final DateTime now = DateTime.now();
      if (now.difference(lastClipboard).inSeconds < 8) return;
      lastClipboard = now;
      final String bundle = _formatClipboardBundle(
        job: job,
        ring: ring,
        bundleId: bundleId,
        projectRoot: projectRoot,
      );
      await Clipboard.setData(ClipboardData(text: bundle));
      job.appendLine(
        '▌ Delete Fix · iPhone 오류 로그 자동 복사 (클립보드 · Cursor에 붙여넣기)',
      );
    }

    final StreamSubscription<String> outSub = proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((String line) => unawaited(handleLine(line)));
    final StreamSubscription<String> errSub = proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((String line) => unawaited(handleLine(line)));

    // Do not launch the app until the log process and both listeners are
    // ready; otherwise a fast startup failure can be missed by auto-repair.
    await onLogSetupFinished?.call();

    final int code = await proc.exitCode;
    await outSub.cancel();
    await errSub.cancel();
    job.clearActiveChildProcess();

    if (job.wasCancelled) {
      return;
    }
    if (code == 0) {
      job.markSucceeded();
    } else {
      job.appendLine('✗ idevicesyslog 종료 코드 $code');
      job.markFailed();
    }
    await AgentLiveContext.finishIphoneLogSession(
      succeeded: code == 0,
      tail: ring,
    );
  }

  static Future<void> copyLiveBundleToClipboard({Job? job}) async {
    final String tail = await _readTailFile(120);
    final String bundle = _formatClipboardBundle(
      job: job,
      ring: tail.isEmpty ? const <String>[] : tail.split('\n'),
      bundleId: null,
      projectRoot: null,
      fileTail: tail,
    );
    await Clipboard.setData(ClipboardData(text: bundle));
  }

  static String _formatClipboardBundle({
    Job? job,
    required List<String> ring,
    String? bundleId,
    String? projectRoot,
    String? fileTail,
  }) {
    final StringBuffer b = StringBuffer();
    b.writeln('=== Delete Fix · iPhone 라이브 로그 (Cursor용) ===');
    b.writeln('generated: ${DateTime.now().toIso8601String()}');
    if (bundleId != null) b.writeln('bundleId: $bundleId');
    if (projectRoot != null) b.writeln('projectRoot: $projectRoot');
    b.writeln('liveLog: $liveLogPath');
    b.writeln('agentContext: ${AgentLiveContext.globalMarkdownPath}');
    b.writeln();
    if (job != null && job.log.isNotEmpty) {
      b.writeln('## job drawer (tail)');
      for (final String line in job.log.reversed.take(60).toList().reversed) {
        b.writeln(line);
      }
      b.writeln();
    }
    b.writeln('## idevicesyslog (filtered tail)');
    if (fileTail != null && fileTail.isNotEmpty) {
      b.writeln(fileTail);
    } else {
      for (final String line in ring.reversed.take(120).toList().reversed) {
        b.writeln(line);
      }
    }
    return b.toString().trimRight();
  }

  static bool _lineMatches(
    String line, {
    String? bundleId,
    String? processName,
  }) {
    if (bundleId == null && processName == null) return true;
    final String low = line.toLowerCase();
    if (bundleId != null && low.contains(bundleId.toLowerCase())) return true;
    if (processName != null &&
        low.contains(processName.toLowerCase())) {
      return true;
    }
    if (_looksLikeFault(line)) return true;
    return false;
  }

  static bool _looksLikeFault(String line) {
    final String low = line.toLowerCase();
    return low.contains('error') ||
        low.contains('fault') ||
        low.contains('exception') ||
        low.contains('assert') ||
        low.contains('crash') ||
        low.contains('sigabrt') ||
        low.contains('terminated') ||
        low.contains('flutter') && low.contains('error');
  }

  static Future<void> _appendDisk(String line) async {
    try {
      final Directory dir = Directory(
        '${Platform.environment['HOME'] ?? '/tmp'}/Library/Logs/$logFolderName',
      );
      await dir.create(recursive: true);
      await File(liveLogPath).writeAsString(
        '${DateTime.now().toIso8601String()} $line\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {}
  }

  static Future<String> _readTailFile(int maxLines) async {
    try {
      final File f = File(liveLogPath);
      if (!await f.exists()) return '';
      final List<String> lines = await f.readAsLines();
      if (lines.length <= maxLines) return lines.join('\n');
      return lines.sublist(lines.length - maxLines).join('\n');
    } catch (_) {
      return '';
    }
  }

  static Future<String> _resolveIdeviceSyslog() async {
    const List<String> candidates = <String>[
      '/opt/homebrew/bin/idevicesyslog',
      '/usr/local/bin/idevicesyslog',
    ];
    for (final String p in candidates) {
      if (await File(p).exists()) return p;
    }
    final ProcessResult which = await Process.run('which', <String>['idevicesyslog']);
    if (which.exitCode == 0) {
      final String p = which.stdout.toString().trim();
      if (p.isNotEmpty) return p;
    }
    return '';
  }

  static Future<void> _openIphoneMirroring() async {
    try {
      if (await Directory(iphoneMirroringAppPath).exists()) {
        await Process.run('open', <String>['-a', iphoneMirroringAppPath]);
        return;
      }
      await Process.run('open', <String>['-a', 'iPhone Mirroring']);
    } catch (e) {
      await SilentLog.info('iphone_device_log_stream', 'mirror_open_failed: $e');
    }
  }
}
