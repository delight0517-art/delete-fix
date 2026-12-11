import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'build_route_memory.dart';
import 'flutter_ios_space_safe_build_link.dart';
import 'generated_terminal_script_validator.dart';
import 'ios_terminal_build_orchestrator.dart';
import 'ios_terminal_recipe_guard.dart';
import 'ios_build_install_history.dart';
import 'ios_xcode_signing_autofix.dart';
import 'native_ios_terminal_orchestrator.dart';
import 'project_ios_install_script.dart';
import 'project_rebuild_script.dart';
import 'silent_log.dart';
import 'deploy_track_store.dart';
import 'terminal_autofix_wrapper.dart';
import 'terminal_build_watchdog.dart';
import 'terminal_script_header.dart';

Future<bool> _projectRootIsFlutter(String root) =>
    File('$root/pubspec.yaml').exists();

/// Opens a new Terminal.app window and runs the Flutter iOS build + install
/// entirely outside Delete Fix's process space.
///
/// Because the build runs in a separate OS process (Terminal.app → bash),
/// macOS jetsam cannot kill Delete Fix to free RAM for xcodebuild or dart.
/// The app stays alive; the Terminal window shows live output.
///
/// Completion is detected by a sentinel file written by the script.
/// Live output is mirrored to a log file that Delete Fix tails into the job drawer.
class ExternalTerminalRunner {
  ExternalTerminalRunner._();

  static String _cacheDir() {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Caches/dev.rogan.deletefix';
  }

  static String _scriptPath(String projectName) =>
      '${_cacheDir()}/term_build_$projectName.sh';

  static String _sentinelPath(String projectName) =>
      '${_cacheDir()}/term_build_$projectName.result';

  static String logPathFor(String projectName) =>
      '${_cacheDir()}/term_build_$projectName.log';

  /// Generate and open a Terminal.app window that runs the full
  /// build → install → launch pipeline for [projectRoot].
  ///
  /// Returns a [ExternalTerminalJob] that can be polled for completion, or
  /// null if Terminal could not be opened.
  ///
  /// Sibling bundle-id patching is done in Dart before launch — not via shell
  /// `sed` (macOS BSD sed breaks on `}`).
  static Future<ExternalTerminalJob?> launch({
    required String projectRoot,
    required String coreDeviceUuid,
    required String bundleIdentifier,
    String? deviceNameHint,
    String? productNameHint,
    /// When set, [effectiveBundleId] uses the suffix; pbxproj must already be
    /// patched by the caller for the duration of the Terminal build.
    String? siblingBundleSuffix,
    /// Skip rsync mirror / pod install in Delete Fix (RAM 절약 — Terminal only).
    bool skipHeavyDartPrep = false,
    void Function(String line)? log,
  }) async {
    final String attemptId = DateTime.now().toUtc().microsecondsSinceEpoch.toString();
    final String sourceVersion = await deployLocalVersionLabel(projectRoot);
    final String projectName = projectRoot.split('/').last;
    final bool isSibling =
        siblingBundleSuffix != null && siblingBundleSuffix.trim().isNotEmpty;
    final String suffix = siblingBundleSuffix?.trim() ?? '';

    final String effectiveBundleId = isSibling
        ? _siblingBundleId(bundleIdentifier, suffix)
        : bundleIdentifier;

    final Directory cacheDir = Directory(_cacheDir());
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }

    final bool flutter = await _projectRootIsFlutter(projectRoot);

    final IosXcodeSigningEnsureResult signing =
        await IosXcodeSigningAutofix.ensure(
      projectRoot: projectRoot,
      bundleIdentifierHint: effectiveBundleId,
      productNameHint: productNameHint ?? projectName,
      log: log,
    );
    if (!signing.ready) {
      log?.call(
        '✗ Terminal 빌드 전 **서명·번들 ID** 자동 점검 실패 — '
        'Xcode → Signing & Capabilities → Team 을 설정한 뒤 다시 시도하세요.',
      );
      return null;
    }
    final String signedBundleId = signing.effectiveBundleId;

    final BuildRoutePlan routePlan = await BuildRouteMemory.planForTerminal(
      projectRoot: projectRoot,
      bundleId: signedBundleId,
      flutter: flutter,
    );
    for (final String line in BuildRouteMemory.formatPlanLinesKo(routePlan)) {
      log?.call(line);
    }

    final IosTerminalBuildBundle bundle;
    switch (routePlan.primary.id) {
      case BuildRouteId.projectSelfHealInstall:
        final ProjectRebuildRoute route =
            routePlan.primary.rebuildRoute ??
                (await ProjectRebuildScript.resolveNativeIosDeviceRoute(
                      projectRoot,
                    )) ??
                ProjectRebuildScript.findNativeIosDeviceRouteSync(projectRoot)!;
        log?.call(
          '▌ Terminal · 학습 경로 1순위: ${routePlan.primary.labelKo}',
        );
        bundle = ProjectRebuildScript.terminalBuildBundle(
          projectRoot: projectRoot,
          route: route,
          coreDeviceUuid: coreDeviceUuid,
        );
      case BuildRouteId.projectInstallScript:
        final String rel = routePlan.primary.installScriptRel ??
            ProjectIosInstallScript.findRelativePathSync(projectRoot)!;
        log?.call('▌ Terminal · 학습 경로 1순위: ${routePlan.primary.labelKo}');
        bundle = ProjectIosInstallScript.terminalBuildBundle(
          projectRoot: projectRoot,
          relativePath: rel,
          coreDeviceUuid: coreDeviceUuid,
        );
      case BuildRouteId.deletefixFlutterTerminal:
        log?.call(
          '▌ Terminal 자동화: PATH·CocoaPods·경로 미러·bash 래퍼를 '
          '앱과 동일하게 적용합니다…',
        );
        bundle = await IosTerminalBuildOrchestrator.prepare(
          projectRoot: projectRoot,
          coreDeviceUuid: coreDeviceUuid,
          bundleIdentifier: signedBundleId,
          deviceNameHint: deviceNameHint,
          lightweightDartPrep: skipHeavyDartPrep,
          log: log,
        );
        if (FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild(
              projectRoot,
            ) &&
            !bundle.usedMirror) {
          log?.call(
            '▌ ⚠ 경로에 공백·쉼표인데 미러가 적용되지 않았어요 — '
            '스크립트에 경로 self-heal 을 넣었지만 「Terminal에서 빌드」를 '
            '다시 눌러 미러 준비본을 받는 것이 가장 안전합니다.',
          );
        }
        try {
          IosTerminalRecipeGuard.assertExecutableLinesUseSafeRoot(
            recipe: bundle.bashBody,
            canonicalRoot: bundle.canonicalRoot,
            safeBuildRoot: bundle.buildRoot,
            usedMirror: bundle.usedMirror,
          );
        } on StateError catch (e) {
          log?.call('▌ ⚠ 스크립트 경로 검증: $e');
        }
      case BuildRouteId.deletefixNativeTerminal:
        log?.call('▌ Terminal · Delete Fix 네이티브 xcodebuild (학습 폴백)');
        bundle = await NativeIosTerminalOrchestrator.prepare(
          projectRoot: projectRoot,
          coreDeviceUuid: coreDeviceUuid,
          bundleIdentifier: signedBundleId,
          productNameHint: productNameHint,
          log: log,
        );
    }

    // Each Terminal attempt needs its own files. Reusing project-only paths
    // lets an older retry overwrite the newer run's log/result sentinel.
    final String runStem =
        '${projectName}__dfRun_${DateTime.now().microsecondsSinceEpoch}';
    final String scriptPath = _scriptPath(runStem);
    final String sentinelPath = _sentinelPath(runStem);
    final String cancelPath = '${_cacheDir()}/term_build_$runStem.cancel';
    final String pidFilePath = '${_cacheDir()}/term_build_$runStem.pid';
    final String logPath = logPathFor(runStem);
    final String metaPath = '${_cacheDir()}/term_build_$runStem.meta.json';

    final String siblingNote = isSibling
        ? '''
echo "▶ 별도 앱 모드: 번들 ID $effectiveBundleId (Delete Fix가 pbxproj 패치 완료)"
'''
        : '';

    final String pipelineNote = switch (routePlan.primary.id) {
      BuildRouteId.projectSelfHealInstall =>
        '# 프로젝트 검증 경로: self-heal-install (route memory)',
      BuildRouteId.projectInstallScript =>
        '# 프로젝트 설치 스크립트 (route memory)',
      BuildRouteId.deletefixFlutterTerminal =>
        '# 자동화: PATH·pod install·경로 미러·bash flutter 래퍼',
      BuildRouteId.deletefixNativeTerminal =>
        '# Delete Fix 네이티브 xcodebuild (route memory 폴백)',
    };
    final String? siblingExtra = isSibling
        ? 'Sibling app bundle: $effectiveBundleId'
        : null;
    final String sanitizedBody =
        GeneratedTerminalScriptValidator.healBeforeTerminalWrite(bundle.bashBody);

    await IosBuildInstallHistory.recordStarted(
      attemptId: attemptId,
      projectRoot: projectRoot,
      bundleId: signedBundleId,
      deviceId: coreDeviceUuid,
      sourceVersion: sourceVersion,
      route: routePlan.primary.id.name,
      logPath: logPath,
    );

    final String pipelineBody = '''
$siblingNote
${sanitizedBody.trimRight()}
''';

    final File cancelMarker = File(cancelPath);
    if (await cancelMarker.exists()) await cancelMarker.delete();
    final File pidFile = File(pidFilePath);
    if (await pidFile.exists()) await pidFile.delete();

    var script = GeneratedTerminalScriptValidator.healBeforeTerminalWrite(
      TerminalAutofixWrapper.compose(
        preamble: TerminalScriptHeader.bashPreamble(
          scriptKind:
              'iPhone build & install (external Terminal)${isSibling ? ' [sibling app]' : ''}',
          extraComment: siblingExtra != null
              ? '$siblingExtra · ${pipelineNote.replaceFirst('# ', '')}'
              : pipelineNote.replaceFirst('# ', ''),
        ),
        setOptions: 'set -uo pipefail',
        body: pipelineBody.trimRight(),
        projectRoot: projectRoot,
        logPath: logPath,
        scriptKindKo: 'iPhone 빌드·설치 (external Terminal)',
        bodyRunsWithSetE: true,
        sentinelPath: sentinelPath,
        cancelPath: cancelPath,
        pidFilePath: pidFilePath,
        completionHook: IosBuildInstallHistory.terminalFinishBlock(
          attemptId: attemptId,
          projectRoot: projectRoot,
          bundleId: signedBundleId,
          deviceId: coreDeviceUuid,
          sourceVersion: sourceVersion,
          route: routePlan.primary.id.name,
          logPath: logPath,
        ),
        successKoMessage: '빌드·설치가 완료됐어요. 이 창을 닫아도 됩니다.',
      ),
    );

    await File(metaPath).writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
        ...bundle.toMetaJson(),
        'buildRouteId': routePlan.primary.id.name,
        'fallbackRouteIds':
            routePlan.fallbacks.map((c) => c.id.name).toList(growable: false),
        'routeStartedAt': DateTime.now().toUtc().toIso8601String(),
        'bundleId': signedBundleId,
      })}\n',
    );

    final File sentinel = File(sentinelPath);
    if (await sentinel.exists()) await sentinel.delete();
    // Keep previous log — script truncates with a session header. Deleting here
    // left a 0-byte file when users opened the path before Terminal started.

    final int healedSiblings =
        await TerminalBuildWatchdog.healAllCachedTerminalScripts();
    if (healedSiblings > 0) {
      log?.call(
        '▌ Delete Fix self-heal: 캐시된 Terminal 스크립트 $healedSiblings개 '
        '(번들 ID 따옴표·/bin/wait·progress emit) 패치됨',
      );
    }

    await File(scriptPath).writeAsString(script);

    if (await TerminalBuildWatchdog.healStaleScriptOnDisk(scriptPath)) {
      log?.call(
        '▌ Delete Fix self-heal · 생성 스크립트 디스크 sanitize '
        '(parallelizeTargets·preamble 등)',
      );
    }

    final List<String> integrityIssues =
        GeneratedTerminalScriptValidator.describeIssues(script);
    if (integrityIssues.isNotEmpty) {
      script = GeneratedTerminalScriptValidator.healBeforeTerminalWrite(script);
      await File(scriptPath).writeAsString(script);
      log?.call(
        '▌ Delete Fix self-heal · 생성 스크립트 helper 누락 자동 삽입 '
        '(${integrityIssues.join(' · ')})',
      );
    }

    // Self-heal: validate bash before Terminal exec (same as IphoneBuildTerminal).
    final ProcessResult syntax = await Process.run(
      'bash',
      <String>['-n', scriptPath],
    );
    if (syntax.exitCode != 0) {
      final String stderr =
          (syntax.stderr is String ? syntax.stderr as String : '').trim();
      final String diagnostic = '''#!/bin/bash
# Delete Fix · generated-script self-check failed (bash -n)
set +e
echo "▶ Delete Fix · 생성된 빌드 스크립트에 bash 문법 오류가 있어요."
echo ""
echo "검증 실패 위치: $scriptPath"
echo ""
echo "── bash -n 출력 ─────────────────────────────────────────"
cat <<'DELETEFIX_SYNTAX_EOF'
$stderr
DELETEFIX_SYNTAX_EOF
echo "─────────────────────────────────────────────────────────"
echo ""
echo "Delete Fix 앱에서 「Terminal에서 빌드」를 다시 눌러 재생성해 주세요."
echo "문제가 반복되면 로그를 그대로 캡쳐해 보내 주세요 — 생성기 버그입니다."
read -r -p "Enter 키로 닫기…" _ || true
exit 1
''';
      await File(scriptPath).writeAsString(diagnostic);
      await IosBuildInstallHistory.recordPreflightFailure(
        attemptId: attemptId,
        projectRoot: projectRoot,
        bundleId: signedBundleId,
        deviceId: coreDeviceUuid,
        sourceVersion: sourceVersion,
        route: routePlan.primary.id.name,
        reason: 'Generated terminal script failed bash -n: $stderr',
      );
      log?.call(
        '▌ Delete Fix self-heal · 생성 스크립트 bash -n 실패 — 진단 스크립트로 교체',
      );
    }

    await Process.run('chmod', <String>['+x', scriptPath]);

    log?.call('▌ 외부 터미널에서 빌드를 시작합니다 — Terminal 창이 열립니다.');
    log?.call('▌ 스크립트: $scriptPath');
    log?.call('▌ 로그(Delete Fix가 읽음): $logPath');

    final ProcessResult openResult = await Process.run(
      'osascript',
      <String>[
        '-e',
        'tell application "Terminal"\n'
            '  do script "exec bash ${_shellEscape(scriptPath)}"\n'
            '  activate\n'
            'end tell',
      ],
    );

    if (openResult.exitCode != 0) {
      await IosBuildInstallHistory.recordPreflightFailure(
        attemptId: attemptId,
        projectRoot: projectRoot,
        bundleId: signedBundleId,
        deviceId: coreDeviceUuid,
        sourceVersion: sourceVersion,
        route: routePlan.primary.id.name,
        reason: 'Terminal open failed: ${openResult.stderr}',
      );
      await SilentLog.info(
        'external_terminal_runner',
        'open_failed err=${openResult.stderr}',
      );
      return null;
    }

    await SilentLog.info(
      'external_terminal_runner',
      'launched project=$projectName sentinel=$sentinelPath log=$logPath',
    );

    return ExternalTerminalJob(
      projectName: projectName,
      scriptPath: scriptPath,
      sentinelPath: sentinelPath,
      cancelPath: cancelPath,
      pidFilePath: pidFilePath,
      logPath: logPath,
      metaPath: metaPath,
      routePlan: routePlan,
      buildRouteId: routePlan.primary.id,
      startedAt: DateTime.now(),
    );
  }

  static String _shellEscape(String path) =>
      "'${path.replaceAll("'", "'\\''")}'";

  static String _siblingBundleId(String bundleId, String suffix) {
    final String tail = '.$suffix';
    var base = bundleId.trim();
    while (base.endsWith(tail)) {
      base = base.substring(0, base.length - tail.length);
    }
    return '$base$tail';
  }
}

/// A handle to an in-progress external terminal build.
class ExternalTerminalJob {
  ExternalTerminalJob({
    required this.projectName,
    required this.scriptPath,
    required this.sentinelPath,
    this.cancelPath,
    this.pidFilePath,
    required this.logPath,
    this.metaPath,
    this.routePlan,
    this.buildRouteId,
    this.startedAt,
  });

  final String projectName;
  final String scriptPath;
  final String sentinelPath;
  final String? cancelPath;
  final String? pidFilePath;
  final String logPath;
  final String? metaPath;
  final BuildRoutePlan? routePlan;
  final BuildRouteId? buildRouteId;
  final DateTime? startedAt;

  int _readOffset = 0;

  Future<void> requestCancel() async {
    final File sentinel = File(sentinelPath);
    if (await sentinel.exists()) return;
    final String? cancellationFilePath = cancelPath;
    final String? processIdFilePath = pidFilePath;
    if (cancellationFilePath == null || processIdFilePath == null) return;
    final File cancelMarker = File(cancellationFilePath);
    if (!await cancelMarker.exists()) {
      await cancelMarker.writeAsString('cancel requested\n');
    }

    final File pidFile = File(processIdFilePath);
    if (!await pidFile.exists()) return;
    final int? rootPid = int.tryParse((await pidFile.readAsString()).trim());
    if (rootPid == null || rootPid <= 1) return;
    final ProcessResult processList = await Process.run(
      '/bin/ps',
      <String>['-axo', 'pid=,ppid=,lstart=,command='],
    );
    if (processList.exitCode != 0) return;
    final Map<int, ({int parent, String startedAt, String command})>
        processes = <int, ({int parent, String startedAt, String command})>{};
    for (final String line in processList.stdout.toString().split('\n')) {
      final RegExpMatch? match = RegExp(
        r'^\s*(\d+)\s+(\d+)\s+(\w+\s+\w+\s+\d+\s+[\d:]+\s+\d{4})\s+(.*)$',
      ).firstMatch(line);
      if (match == null) continue;
      final int? pid = int.tryParse(match.group(1)!);
      final int? parent = int.tryParse(match.group(2)!);
      if (pid == null || parent == null) continue;
      processes[pid] = (
        parent: parent,
        startedAt: match.group(3)!,
        command: match.group(4)!,
      );
    }
    final ({int parent, String startedAt, String command})? root =
        processes[rootPid];
    if (root == null || !root.command.contains(scriptPath)) return;

    final List<int> processTree = <int>[];
    void collect(int parentPid) {
      for (final MapEntry<int,
              ({int parent, String startedAt, String command})> entry
          in processes.entries) {
        if (entry.value.parent == parentPid) collect(entry.key);
      }
      if (processes.containsKey(parentPid)) processTree.add(parentPid);
    }

    collect(rootPid);
    processTree.remove(rootPid);
    if (processTree.isEmpty) return;
    for (final int pid in processTree) {
      if (await _processMatches(pid, processes[pid]!)) {
        await Process.run('/bin/kill', <String>['-TERM', '$pid']);
      }
    }
    for (int attempt = 0; attempt < 8; attempt++) {
      final List<int> alive = <int>[];
      for (final int pid in processTree) {
        if (await _processMatches(pid, processes[pid]!)) alive.add(pid);
      }
      if (alive.isEmpty) return;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    for (final int pid in processTree) {
      if (await _processMatches(pid, processes[pid]!)) {
        await Process.run('/bin/kill', <String>['-KILL', '$pid']);
      }
    }
  }

  Future<bool> _processMatches(
    int pid,
    ({int parent, String startedAt, String command}) expected,
  ) async {
    final ProcessResult result = await Process.run(
      '/bin/ps',
      <String>['-p', '$pid', '-o', 'lstart=,command='],
    );
    if (result.exitCode != 0) return false;
    final RegExpMatch? match = RegExp(
      r'^\s*(\w+\s+\w+\s+\d+\s+[\d:]+\s+\d{4})\s+(.*)$',
    ).firstMatch(result.stdout.toString().trimRight());
    return match != null &&
        match.group(1) == expected.startedAt &&
        match.group(2) == expected.command;
  }

  /// New lines appended to [logPath] since the last call.
  Future<List<String>> readNewLogLines() async {
    final File file = File(logPath);
    if (!await file.exists()) return <String>[];
    final int size = await file.length();
    if (size <= _readOffset) return <String>[];
    final RandomAccessFile raf = await file.open();
    try {
      await raf.setPosition(_readOffset);
      final List<int> bytes = await raf.read(size - _readOffset);
      _readOffset = size;
      final String chunk = utf8.decode(bytes, allowMalformed: true);
      return chunk
          .split('\n')
          .map((String s) => s.trimRight())
          .where((String s) => s.isNotEmpty)
          .toList();
    } finally {
      await raf.close();
    }
  }

  Future<String> readFullLog() async {
    final File file = File(logPath);
    if (!await file.exists()) return '';
    try {
      return await file.readAsString();
    } on FileSystemException {
      return '';
    }
  }

  Future<({bool isDone, bool succeeded})> pollSentinel() async {
    final File sentinel = File(sentinelPath);
    if (!await sentinel.exists()) {
      return (isDone: false, succeeded: false);
    }
    final String result = (await sentinel.readAsString()).trim();
    if (result == 'success') {
      return (isDone: true, succeeded: true);
    }
    if (result == 'failed') {
      return (isDone: true, succeeded: false);
    }
    if (result == 'cancelled') {
      return (isDone: true, succeeded: false);
    }
    return (isDone: false, succeeded: false);
  }

  /// True when [logPath] was modified within [window] (build still emitting).
  Future<bool> logRecentlyActive({
    Duration window = const Duration(minutes: 3),
  }) async {
    final File file = File(logPath);
    if (!await file.exists()) return false;
    try {
      final DateTime mod = await file.lastModified();
      return DateTime.now().difference(mod) < window;
    } on FileSystemException {
      return false;
    }
  }

  /// Waits for Terminal completion, **extending** when the log is still live.
  ///
  /// Avoids marking the job failed at 30–45 min while a heavy Firebase/appex
  /// project is still compiling in Terminal.app.
  Future<bool> watchUntilDone({
    required Duration initialTimeout,
    Duration interval = const Duration(seconds: 5),
    void Function(ExternalTerminalTick tick)? onTick,
    void Function(String lineKo)? onExtend,
    Duration extendChunk = const Duration(minutes: 15),
    Duration maxTotal = const Duration(hours: 3),
  }) async {
    final Stopwatch total = Stopwatch()..start();
    var chunkTimeout = initialTimeout;
    while (total.elapsed < maxTotal) {
      await for (final ExternalTerminalTick tick in watch(
        interval: interval,
        timeout: chunkTimeout,
      )) {
        onTick?.call(tick);
        if (tick.isDone) return tick.succeeded;
      }

      final ({bool isDone, bool succeeded}) sentinel = await pollSentinel();
      if (sentinel.isDone) return sentinel.succeeded;

      if (!await logRecentlyActive()) {
        return false;
      }

      onExtend?.call(
        '▌ Delete Fix self-heal: **긴 빌드 진행 중** — Terminal 로그가 '
        '${extendChunk.inMinutes}분 전까지 갱신됨 · 앱 대기 **${extendChunk.inMinutes}분 연장** '
        '(빌드는 Terminal에서 계속 · 취소해도 Terminal은 안 멈춤)',
      );
      chunkTimeout = extendChunk;
    }
    final ({bool isDone, bool succeeded}) finalSentinel = await pollSentinel();
    if (finalSentinel.isDone) return finalSentinel.succeeded;
    return false;
  }

  Future<bool> waitForCompletion({
    Duration interval = const Duration(seconds: 5),
    Duration timeout = const Duration(minutes: 30),
    void Function(Duration elapsed)? onTick,
  }) async {
    final Stopwatch sw = Stopwatch()..start();
    while (sw.elapsed < timeout) {
      await Future<void>.delayed(interval);
      onTick?.call(sw.elapsed);
      final ({bool isDone, bool succeeded}) s = await pollSentinel();
      if (s.isDone) return s.succeeded;
    }
    return false;
  }

  Stream<ExternalTerminalTick> watch({
    Duration interval = const Duration(seconds: 3),
    Duration timeout = const Duration(minutes: 30),
  }) async* {
    final Stopwatch sw = Stopwatch()..start();
    while (sw.elapsed < timeout) {
      await Future<void>.delayed(interval);
      final List<String> newLines = await readNewLogLines();
      final ({bool isDone, bool succeeded}) s = await pollSentinel();
      yield ExternalTerminalTick(
        elapsed: sw.elapsed,
        isDone: s.isDone,
        succeeded: s.succeeded,
        newLogLines: newLines,
      );
      if (s.isDone) return;
    }
    yield ExternalTerminalTick(
      elapsed: sw.elapsed,
      isDone: true,
      succeeded: false,
      newLogLines: await readNewLogLines(),
    );
  }
}

class ExternalTerminalTick {
  const ExternalTerminalTick({
    required this.elapsed,
    required this.isDone,
    required this.succeeded,
    this.newLogLines = const <String>[],
  });

  final Duration elapsed;
  final bool isDone;
  final bool succeeded;
  final List<String> newLogLines;
}
