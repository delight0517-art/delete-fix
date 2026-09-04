import 'dart:io';
import 'dart:math' show min;

import 'build_solution_memory.dart';
import 'flutter_ios_device_id_resolver.dart';
import 'flutter_ios_space_safe_build_link.dart';
import 'ios_build_duration_budget.dart';
import 'ios_deploy_bootstrap.dart';
import 'ios_device_connectivity_probe.dart';
import 'ios_device_install_gate.dart';
import 'ios_device_rebuild_history.dart';
import 'ios_native_dep_tier.dart';
import 'ios_install_stall_guard.dart';
import 'ios_install_watchdog.dart';
import 'ios_problem_classifier.dart';
import 'job_silence_phase.dart';
import 'job_subprocess_diagnostics.dart';
import 'jobs.dart';

/// In-app **problem solver** (rules + memory, no API key): reads the situation,
/// tries **different** install methods, remembers what worked.
class IosInstallProblemSolver {
  IosInstallProblemSolver._();

  /// Not an install result — prep step done, try next strategy.
  static const int codePrepStepDone = -998;

  static const List<String> _allStrategies = <String>[
    BuildSolutionMemory.solutionWaitParallel,
    BuildSolutionMemory.solutionFlutterInstall,
    BuildSolutionMemory.solutionShortPathInstall,
    BuildSolutionMemory.solutionWakeDevice,
    BuildSolutionMemory.solutionUninstallThenInstall,
    BuildSolutionMemory.solutionInstallTimeoutRetry,
    BuildSolutionMemory.solutionIosDeploy,
  ];

  static Future<int> solveInstall({
    required Job job,
    required String deviceId,
    required String appPath,
    required String bundleId,
    required String? sourceProjectRoot,
    required String? flutterProjectRoot,
    required String flutterPath,
    required Duration hardTimeout,
    String? deviceDisplayName,
  }) async {
    final InstallSituation situation = _diagnose(
      appPath: appPath,
      sourceProjectRoot: sourceProjectRoot,
      jobLog: job.log.join('\n'),
    );

    job.appendLine('▌ ═══ Delete Fix 문제 해결 AI (앱 내장) ═══');
    job.appendLine('▌ 진단: ${situation.diagnosisKo}');

    // Two-layer connectivity probe. When the iPhone is reachable via
    // lockdownd (Finder sees it) but CoreDevice/devicectl can't reach it,
    // every devicectl-based strategy will fail the same way — skip them
    // and use ios-deploy (the lockdownd-path tool) instead. Auto-install
    // ios-deploy via brew if it's missing.
    final IosDeviceConnectivityReport conn =
        await IosDeviceConnectivityProbe.probe(expectedUdid: deviceId);
    job.appendLine('▌ 연결 상태: ${conn.oneLineKo()}');
    for (final String line in conn.verboseLinesKo()) {
      job.appendLine(line);
    }
    final IosProblemKind kind = IosProblemClassifier.fromConnectivity(conn);
    job.appendLine('▌ 자동 분류: ${IosProblemClassifier.labelKo(kind)}');
    job.appendLine('▌ ${IosProblemClassifier.immunityKo()}');
    final bool flutterDeployReady =
        await _hasFlutterDeployableProjectRoot(
      flutterProjectRoot: flutterProjectRoot,
      sourceProjectRoot: sourceProjectRoot,
    );
    if (flutterDeployReady && situation.preferMirrorWorkarounds) {
      job.appendLine(
        '▌ 구조: 미러·경로 패턴에서는 **`flutter install`** 을 '
        '`devicectl` 단축 경로보다 먼저 시도합니다 — '
        '이전에 여기서 반복 정체가 많았습니다.',
      );
    }
    if (conn.preferLockdowndInstallPath) {
      final bool already = await IosDeployBootstrap.isInstalled();
      if (!already) {
        job.appendLine(
          '▌ ios-deploy 가 설치돼 있지 않아요. CoreDevice 가 끊긴 지금은 '
          '이 도구로 우회해야 합니다 — 자동 설치를 시도합니다.',
        );
        await IosDeployBootstrap.installViaBrew(log: job.appendLine);
      }
    }

    job.appendLine(
      '▌ 같은 방법만 반복하지 않습니다 — 아래 **서로 다른** 설치 경로를 '
      '자동으로 순서대로 시도합니다.',
    );

    final List<String> order = await _buildStrategyOrder(
      situation,
      connectivity: conn,
      flutterDeployReady: flutterDeployReady,
    );
    job.appendLine('▌ 시도 순서: ${order.map(_strategyLabelKo).join(" → ")}');

    job.appendLine(
      '▌ [설치 목표] CoreDevice ID=`$deviceId` · 표시 이름=${deviceDisplayName ?? "—"} · '
      '번들=`$bundleId` · 설치 하드 타임아웃=${hardTimeout.inSeconds}s',
    );
    job.appendLine('▌ [설치 목표] 빌드 산출물: `$appPath`');
    try {
      // Flutter outputs `Runner.app` as a **bundle directory**. Dart's
      // `File(path).exists()` is false for directories — never treat that as
      // “missing” (job logs falsely showed 빌드 직후 “디스크에 없음”).
      final Directory bundleDir = Directory(appPath);
      if (await bundleDir.exists()) {
        final int? bytes = await _iosAppBundleByteTotal(bundleDir);
        if (bytes != null) {
          final double mb = bytes / (1024 * 1024);
          job.appendLine(
            '▌ [설치 목표] Runner.app 크기: ${mb.toStringAsFixed(2)} MB ($bytes bytes)',
          );
        } else {
          job.appendLine(
            '▌ [설치 목표] ✓ Runner.app 번들 폴더 확인됨 (바이트 합계는 생략)',
          );
        }
      } else if (await File(appPath).exists()) {
        final int bytes = await File(appPath).length();
        final double mb = bytes / (1024 * 1024);
        job.appendLine(
            '▌ [설치 목표] 산출물 파일 크기: ${mb.toStringAsFixed(2)} MB ($bytes bytes)',
        );
      } else {
        job.appendLine('▌ [설치 목표] ⚠ Runner.app 경로가 디스크에 없음');
      }
    } catch (e) {
      job.appendLine('▌ [설치 목표] 크기 확인 실패: $e');
    }

    final int? lastWall = sourceProjectRoot != null
        ? await IosDeviceRebuildHistory.lastSuccessDurationSeconds(
            sourceProjectRoot,
          )
        : null;

    int lastCode = -1;
    for (var i = 0; i < order.length; i++) {
      if (job.wasCancelled) return -1;
      final String strategy = order[i];
      job.appendLine(
        '▌ ── 해결 시도 ${i + 1}/${order.length}: ${_strategyLabelKo(strategy)} ──',
      );

      final InstallAttemptContext ctx = InstallAttemptContext(
        job: job,
        deviceId: deviceId,
        appPath: appPath,
        bundleId: bundleId,
        sourceProjectRoot: sourceProjectRoot,
        flutterProjectRoot: flutterProjectRoot,
        flutterPath: flutterPath,
        hardTimeout: hardTimeout,
        situation: situation,
        deviceDisplayName: deviceDisplayName,
      );

      lastCode = await _runStrategy(strategy, ctx, lastWall);
      if (lastCode == codePrepStepDone) {
        continue;
      }
      if (lastCode == 0) {
        if (job.installDeployWatchdogKilledChild) {
          job.appendLine(
            '▌ ⚠ 무응답 타이머로 배포 프로세스를 끊었는데 exit 코드가 0입니다. '
            '폰에 실제로 반영됐는지 불확실해 **다음 방법**으로 계속합니다.',
          );
          job.clearInstallDeployWatchdogKillFlag();
          continue;
        }
        await BuildSolutionMemory.recordSuccess(
          patternId: situation.patternId,
          solutionId: strategy,
          noteKo: situation.diagnosisKo,
        );
        job.appendLine(
          '▌ ✓ 문제 해결됨 — 다음에 같은 유형이면 '
          '「${_strategyLabelKo(strategy)}」을(를) 먼저 씁니다 (기억 저장).',
        );
        return 0;
      }
      if (job.wasCancelled) return -1;
      job.appendLine(
        '▌ 이번 방법 실패 · exit=$lastCode '
        '(${JobSubprocessDiagnostics.interpretExitKo(lastCode)}) — '
        '${i + 1 < order.length ? "다른 방법으로 계속" : "모든 방법 소진"} '
        '(직전 `← subprocess 종료` 줄에 도구·시간·시그널 요약)',
      );
    }

    job.appendLine(
      '▌ ✗ 문제 해결 AI: ${order.length}가지 방법 모두 실패. '
      'USB·잠금·다른 재설치 취소 후 다시 시도하거나 앱 콘솔 로그를 복사하세요.',
    );
    return lastCode;
  }

  /// `.app` bundles are directories — sum contained files for diagnostics.
  static Future<int?> _iosAppBundleByteTotal(Directory root) async {
    var total = 0;
    try {
      await for (final FileSystemEntity e
          in root.list(recursive: true, followLinks: false)) {
        if (e is File) total += await e.length();
      }
    } catch (_) {
      return null;
    }
    return total;
  }

  static InstallSituation _diagnose({
    required String appPath,
    required String? sourceProjectRoot,
    required String jobLog,
  }) {
    final bool mirror = appPath.contains('flutter_space_safe_paths') ||
        appPath.contains('/Library/Caches/DeleteFix/');
    final bool sourceHasCommas = sourceProjectRoot != null &&
        FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild(
          sourceProjectRoot,
        );
    final bool parallel = jobLog.contains('다른 재설치') ||
        jobLog.contains('동시에 돌고');

    if (mirror || sourceHasCommas) {
      return InstallSituation(
        patternId: BuildSolutionMemory.patternMirrorInstallStall,
        diagnosisKo: mirror
            ? '원본 경로에 **쉼표/공백** → 미러 빌드 후 **`devicectl install`** 이 '
                '자주 멈추므로 **`flutter install`** 을 먼저 시도합니다'
            : '프로젝트 경로 특수문자 → 설치 경로를 바꿔야 함',
        preferMirrorWorkarounds: true,
        hadParallelJobs: parallel,
      );
    }
    return InstallSituation(
      patternId: BuildSolutionMemory.patternInstallStuck,
      diagnosisKo: parallel
          ? '폰 설치 중 **다른 재설치**와 겹침 가능'
          : 'Xcode 빌드 후 `devicectl` 폰 복사가 멈춤',
      preferMirrorWorkarounds: false,
      hadParallelJobs: parallel,
    );
  }

  /// True when we can run `flutter install` from the repo we built (pubspec).
  static Future<bool> _hasFlutterDeployableProjectRoot({
    required String? flutterProjectRoot,
    required String? sourceProjectRoot,
  }) async {
    final Set<String> roots = <String>{
      if (flutterProjectRoot != null && flutterProjectRoot.trim().isNotEmpty)
        flutterProjectRoot.trim(),
      if (sourceProjectRoot != null && sourceProjectRoot.trim().isNotEmpty)
        sourceProjectRoot.trim(),
    };
    for (final String r in roots) {
      try {
        if (await File('$r/pubspec.yaml').exists()) return true;
      } catch (_) {}
    }
    return false;
  }

  /// Moves `flutter_install_deploy` right after `wait_parallel_install_clear`
  /// so we do not burn a minute on stuck devicectl before Flutter's toolchain.
  static List<String> _promoteFlutterInstallEarly({
    required List<String> order,
    required bool flutterDeployReady,
  }) {
    if (!flutterDeployReady) return order;
    const String flutter = BuildSolutionMemory.solutionFlutterInstall;
    const String waitParallel =
        BuildSolutionMemory.solutionWaitParallel;
    if (!order.contains(flutter)) return order;

    final List<String> withoutFlutter =
        order.where((String id) => id != flutter).toList();
    final int waitIdx = withoutFlutter.indexOf(waitParallel);

    if (waitIdx >= 0) {
      final List<String> next = List<String>.from(withoutFlutter);
      next.insert(waitIdx + 1, flutter);
      return next;
    }
    return <String>[flutter, ...withoutFlutter];
  }

  static Future<List<String>> _buildStrategyOrder(
    InstallSituation s, {
    IosDeviceConnectivityReport? connectivity,
    required bool flutterDeployReady,
  }) async {
    final List<String> fromMemory =
        await BuildSolutionMemory.strategyOrderByMemory(s.patternId);
    final List<String> base = s.preferMirrorWorkarounds
        ? <String>[
            BuildSolutionMemory.solutionWaitParallel,
            BuildSolutionMemory.solutionFlutterInstall,
            BuildSolutionMemory.solutionShortPathInstall,
            BuildSolutionMemory.solutionWakeDevice,
            BuildSolutionMemory.solutionUninstallThenInstall,
            BuildSolutionMemory.solutionInstallTimeoutRetry,
            BuildSolutionMemory.solutionIosDeploy,
          ]
        : List<String>.from(_allStrategies);

    final List<String> out = <String>[];
    for (final String id in fromMemory) {
      if (base.contains(id) && !out.contains(id)) out.add(id);
    }
    for (final String id in base) {
      if (!out.contains(id)) out.add(id);
    }

    final List<String> promoted = _promoteFlutterInstallEarly(
      order: out,
      flutterDeployReady: flutterDeployReady,
    );

    // Layer-mismatch override: when the connectivity probe says lockdownd
    // works but CoreDevice is broken, move `ios-deploy` (the lockdownd-path
    // tool) to the front. Pure-devicectl strategies go to the end — they
    // would just sit there spinning until SIGTERM otherwise.
    if (connectivity != null && connectivity.preferLockdowndInstallPath) {
      const Set<String> devicectlOnly = <String>{
        BuildSolutionMemory.solutionShortPathInstall,
        BuildSolutionMemory.solutionWakeDevice,
        BuildSolutionMemory.solutionUninstallThenInstall,
        BuildSolutionMemory.solutionInstallTimeoutRetry,
      };
      final List<String> head = <String>[
        BuildSolutionMemory.solutionWaitParallel,
        BuildSolutionMemory.solutionIosDeploy,
      ];
      final List<String> middle = <String>[
        BuildSolutionMemory.solutionFlutterInstall,
      ];
      final List<String> tail = promoted
          .where((String id) => devicectlOnly.contains(id))
          .toList();
      final List<String> reordered = <String>[
        ...head,
        ...middle.where((String id) => promoted.contains(id)),
        ...tail,
      ];
      // Dedupe while preserving order.
      final List<String> seen = <String>[];
      for (final String id in reordered) {
        if (!seen.contains(id)) seen.add(id);
      }
      return seen;
    }

    return promoted;
  }

  static String _strategyLabelKo(String id) => switch (id) {
        BuildSolutionMemory.solutionWaitParallel => '다른 설치 끝날 때까지 대기',
        BuildSolutionMemory.solutionShortPathInstall => '짧은 경로로 복사 후 설치',
        BuildSolutionMemory.solutionFlutterInstall => 'flutter install (다른 도구)',
        BuildSolutionMemory.solutionWakeDevice => '기기 연결 깨우기 후 devicectl',
        BuildSolutionMemory.solutionUninstallThenInstall => '기존 앱 제거 후 재설치',
        BuildSolutionMemory.solutionInstallTimeoutRetry => 'devicectl 표준',
        BuildSolutionMemory.solutionIosDeploy => 'ios-deploy (있으면)',
        _ => id,
      };

  static Future<int> _runStrategy(
    String strategy,
    InstallAttemptContext ctx,
    int? lastWall,
  ) async {
    switch (strategy) {
      case BuildSolutionMemory.solutionWaitParallel:
        return _waitForParallelInstalls(ctx.job);
      case BuildSolutionMemory.solutionShortPathInstall:
        return _installViaShortPath(ctx, lastWall);
      case BuildSolutionMemory.solutionFlutterInstall:
        return _installViaFlutter(ctx, lastWall);
      case BuildSolutionMemory.solutionWakeDevice:
        await _wakeDevice(ctx);
        return _installViaDevicectl(ctx, lastWall, ctx.appPath);
      case BuildSolutionMemory.solutionUninstallThenInstall:
        await _uninstallBundle(ctx);
        return _installViaDevicectl(ctx, lastWall, ctx.appPath);
      case BuildSolutionMemory.solutionIosDeploy:
        return _installViaIosDeploy(ctx, lastWall);
      case BuildSolutionMemory.solutionInstallTimeoutRetry:
      default:
        return _installViaDevicectl(ctx, lastWall, ctx.appPath);
    }
  }

  static Future<int> _waitForParallelInstalls(Job job) async {
    try {
      final int maxSec = IosBuildDurationBudget.parallelInstallWaitMaxSeconds(
        job.iosNativeDepTier ?? IosNativeDepTier.medium,
      );
      final int ticks = (maxSec / 5).ceil().clamp(1, 96);
      for (int i = 0; i < ticks; i++) {
        final int others =
            JobController.instance.runningIosRebuildCount(excludingJobId: job.id);
        if (others == 0) {
          if (i > 0) {
            job.appendLine('▌ ✓ 다른 폰 설치가 끝났습니다 — 다음 방법으로 설치합니다.');
          }
          return codePrepStepDone;
        }
        job.setInstallQueueWait(true);
        final int maxMin = (maxSec / 60).ceil();
        job.appendLine(
          '▌ 다른 재설치 $others개 설치 중… ${(i + 1) * 5}초 대기 (최대 ${maxMin}분)',
        );
        await Future<void>.delayed(const Duration(seconds: 5));
        if (job.wasCancelled) return -1;
      }
      job.appendLine('▌ 대기 시간 초과 — 다른 방법으로 계속합니다.');
      return codePrepStepDone;
    } finally {
      job.setInstallQueueWait(false);
    }
  }

  static Future<void> _wakeDevice(InstallAttemptContext ctx) async {
    ctx.job.appendLine('▌ 기기 USB 터널 확인 (`devicectl device info`)…');
    await ctx.job.run(
      'xcrun',
      <String>[
        'devicectl',
        'device',
        'info',
        'apps',
        '--device',
        ctx.deviceId,
      ],
      silencePhase: JobSilencePhase.phoneInstall,
      hardTimeout: const Duration(seconds: 45),
    );
    await Future<void>.delayed(const Duration(seconds: 2));
  }

  static Future<void> _uninstallBundle(InstallAttemptContext ctx) async {
    ctx.job.appendLine(
      '▌ 기존 번들 제거 후 재설치 (`${ctx.bundleId}`) — 꼬인 설치 정리',
    );
    await ctx.job.run(
      'xcrun',
      <String>[
        'devicectl',
        'device',
        'uninstall',
        'app',
        '--device',
        ctx.deviceId,
        ctx.bundleId,
      ],
      silencePhase: JobSilencePhase.phoneInstall,
      hardTimeout: const Duration(seconds: 60),
    );
    await Future<void>.delayed(const Duration(seconds: 2));
  }

  static Future<String?> _shortPath(InstallAttemptContext ctx) async {
    try {
      final Directory src = Directory(ctx.appPath);
      if (!await src.exists()) return null;
      final String home = Platform.environment['HOME'] ?? '/tmp';
      final Directory dest = Directory(
        '$home/Library/Caches/DeleteFix/install_staging/${ctx.job.subtitle}',
      );
      if (await dest.exists()) await dest.delete(recursive: true);
      await dest.create(recursive: true);
      final String destApp = '${dest.path}/Runner.app';
      await Process.run('cp', <String>['-R', ctx.appPath, destApp]);
      if (await Directory(destApp).exists()) return destApp;
    } catch (e) {
      ctx.job.appendLine('▌ 짧은 경로 복사 실패: $e');
    }
    return null;
  }

  static Future<int> _installViaShortPath(
    InstallAttemptContext ctx,
    int? lastWall,
  ) async {
    final String? short = await _shortPath(ctx);
    if (short == null) return -1;
    ctx.job.appendLine('▌ 설치 경로: `$short`');
    return _installViaDevicectl(ctx, lastWall, short);
  }

  static Future<int> _installViaDevicectl(
    InstallAttemptContext ctx,
    int? lastWall,
    String path,
  ) async {
    await _pkillDevicectl();
    return _runWithWatchdog(
      ctx: ctx,
      lastWall: lastWall,
      run: () => IosDeviceInstallGate.run(
        jobId: ctx.job.id,
        installQueueWaitSignal: ctx.job.setInstallQueueWait,
        projectLabel: ctx.job.subtitle,
        log: ctx.job.appendLine,
        work: () => ctx.job.run(
          'xcrun',
          <String>[
            'devicectl',
            'device',
            'install',
            'app',
            '--device',
            ctx.deviceId,
            path,
          ],
          silencePhase: JobSilencePhase.phoneInstall,
          hardTimeout: ctx.hardTimeout,
        ),
      ),
    );
  }

  static Future<int> _installViaFlutter(
    InstallAttemptContext ctx,
    int? lastWall,
  ) async {
    final String? root = ctx.flutterProjectRoot ?? ctx.sourceProjectRoot;
    if (root == null || root.isEmpty) return -1;
    if (!await Directory(root).exists()) return -1;
    ctx.job.appendLine(
      '▌ `flutter install` 로 배포 (Flutter 도구 경로 — '
      'CoreDevice UUID 와 **다른** Flutter 기기 ID가 있으면 자동 매핑)',
    );
    final String? flutterTargetId =
        await FlutterIosDeviceIdResolver.resolveFlutterInstallDeviceId(
      flutterExecutable: ctx.flutterPath,
      coreDeviceId: ctx.deviceId,
      deviceNameHint: ctx.deviceDisplayName,
      log: ctx.job.appendLine,
    );
    if (flutterTargetId == null) {
      ctx.job.appendLine(
        '▌ ✗ flutter devices 에 이 iPhone 이 안 보입니다 — '
        'USB 재연결 후 「새로 고침」, 또는 Xcode 한 번 실행 후 재시도.',
      );
      return -1;
    }
    await _pkillDevicectl();
    return _runWithWatchdog(
      ctx: ctx,
      lastWall: lastWall,
      run: () => IosDeviceInstallGate.run(
        jobId: ctx.job.id,
        installQueueWaitSignal: ctx.job.setInstallQueueWait,
        projectLabel: ctx.job.subtitle,
        log: ctx.job.appendLine,
        work: () => ctx.job.run(
          ctx.flutterPath,
          <String>[
            'install',
            '--release',
            '-d',
            flutterTargetId,
            '--device-timeout=120',
            '--device-connection=attached',
          ],
          workingDirectory: root,
          silencePhase: JobSilencePhase.phoneInstall,
          hardTimeout: ctx.hardTimeout,
        ),
      ),
    );
  }

  static Future<int> _installViaIosDeploy(
    InstallAttemptContext ctx,
    int? lastWall,
  ) async {
    final ProcessResult which =
        await Process.run('which', <String>['ios-deploy']);
    if (which.exitCode != 0) {
      ctx.job.appendLine('▌ ios-deploy 없음 — 이 방법 건너뜀');
      return -1;
    }
    final String bin = (which.stdout as String).trim().split('\n').first;
    ctx.job.appendLine('▌ `ios-deploy` 로 설치 (서드파티 도구)');
    return _runWithWatchdog(
      ctx: ctx,
      lastWall: lastWall,
      run: () => ctx.job.run(
        bin,
        <String>[
          '--bundle',
          ctx.appPath,
          '--id',
          ctx.deviceId,
          '--justlaunch',
          '--no-wifi',
        ],
        silencePhase: JobSilencePhase.phoneInstall,
        hardTimeout: ctx.hardTimeout,
      ),
    );
  }

  static Future<int> _runWithWatchdog({
    required InstallAttemptContext ctx,
    required int? lastWall,
    required Future<int> Function() run,
  }) async {
    ctx.job.resetInstallPhaseClock();
    final int baseStall = IosInstallStallGuard.stallAutopilotSeconds(
      lastSuccessWallSeconds: lastWall,
    );
    final int stallSeconds = ctx.situation.preferMirrorWorkarounds
        ? min(baseStall, 38)
        : baseStall;
    final IosInstallWatchdog watchdog = IosInstallWatchdog(
      job: ctx.job,
      stallSeconds: stallSeconds,
      tickSeconds: ctx.situation.preferMirrorWorkarounds ? 10 : 15,
    );
    watchdog.start();
    try {
      return await run();
    } finally {
      watchdog.stop();
    }
  }

  static Future<void> _pkillDevicectl() async {
    try {
      await Process.run('pkill', <String>['-f', 'devicectl']);
    } catch (_) {}
    await Future<void>.delayed(const Duration(seconds: 2));
  }
}

class InstallSituation {
  const InstallSituation({
    required this.patternId,
    required this.diagnosisKo,
    required this.preferMirrorWorkarounds,
    required this.hadParallelJobs,
  });

  final String patternId;
  final String diagnosisKo;
  final bool preferMirrorWorkarounds;
  final bool hadParallelJobs;
}

class InstallAttemptContext {
  const InstallAttemptContext({
    required this.job,
    required this.deviceId,
    required this.appPath,
    required this.bundleId,
    required this.sourceProjectRoot,
    required this.flutterProjectRoot,
    required this.flutterPath,
    required this.hardTimeout,
    required this.situation,
    this.deviceDisplayName,
  });

  final Job job;
  final String deviceId;
  final String appPath;
  final String bundleId;
  final String? sourceProjectRoot;
  final String? flutterProjectRoot;
  final String flutterPath;
  final Duration hardTimeout;
  final InstallSituation situation;
  final String? deviceDisplayName;

  void appendLine(String line) => job.appendLine(line);
}

/// Test hook for strategy reorder (`ios_install_problem_solver_test.dart`).
List<String> promoteFlutterInstallEarlyForTesting({
  required List<String> order,
  required bool flutterDeployReady,
}) =>
    IosInstallProblemSolver._promoteFlutterInstallEarly(
      order: order,
      flutterDeployReady: flutterDeployReady,
    );
