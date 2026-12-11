import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'agent_diagnostic_bundle.dart';
import 'app_navigator.dart';
import 'build_routing_prefs.dart';
import 'comma_path_auto_relocate.dart';
import 'crash_session_tracker.dart';
import 'external_terminal_install_queue.dart';
import 'global_error_debugger.dart';
import 'mac_build_terminal.dart';
import 'terminal_only_build_policy.dart';
import 'failure_log_sheet.dart';
import 'failure_patterns.dart';
import 'ios_project_path_risk.dart';
import 'ios_rebuild_auto_resume.dart';
import 'ios_rebuild_crash_immunity.dart';
import 'memory_safe_mode.dart';
import 'ios_rebuild_survival.dart';
import 'root_cause_diagnostic.dart';
import 'only_chat_repair_journal.dart';

/// Shows after an unclean quit on the previous run (build crash / force quit).
Future<void> showCrashRecoverySheetIfNeeded(BuildContext context) async {
  final Map<String, dynamic>? crash =
      CrashSessionTracker.instance.pendingCrashReport;
  if (crash == null) return;

  final BuildContext? navCtx =
      DeleteFixNavigator.rootKey.currentContext ?? context;
  if (navCtx == null || Navigator.maybeOf(navCtx) == null) return;

  await showModalBottomSheet<void>(
    context: navCtx,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    isDismissible: true,
    builder: (BuildContext ctx) => _CrashRecoverySheet(crash: crash),
  );
}

class _CrashRecoverySheet extends StatefulWidget {
  const _CrashRecoverySheet({required this.crash});

  final Map<String, dynamic> crash;

  @override
  State<_CrashRecoverySheet> createState() => _CrashRecoverySheetState();
}

class _CrashRecoverySheetState extends State<_CrashRecoverySheet> {
  String? _fullReport;
  RootCauseReport? _rootCause;
  bool _terminalOnlyBuilds = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadReport());
    unawaited(_loadRootCause());
    unawaited(_loadTerminalOnlyPref());
  }

  Future<void> _loadTerminalOnlyPref() async {
    final bool v = await BuildRoutingPrefs.getTerminalOnlyBuilds();
    if (!mounted) return;
    setState(() => _terminalOnlyBuilds = v);
  }

  Future<void> _loadReport() async {
    final String text =
        await CrashSessionTracker.instance.buildCrashReportClipboardText();
    if (!mounted) return;
    setState(() => _fullReport = text);
  }

  Future<void> _loadRootCause() async {
    try {
      final RootCauseReport rc =
          await RootCauseDiagnostic.analyze(crashSession: widget.crash);
      if (!mounted) return;
      setState(() => _rootCause = rc);
    } catch (_) {
      // Sheet still works without the diagnosis card.
    }
  }


  Future<void> _addToLocalDebug() async {
    final String text = _fullReport ??
        await CrashSessionTracker.instance.buildCrashReportClipboardText();
    final String sessionId = 'crash_${DateTime.now().microsecondsSinceEpoch}';
    final Object? activeTitle = widget.crash['activeJobTitle'];
    final Object? activeSub = widget.crash['activeJobSubtitle'];
    final String titleStr = (activeTitle != null || activeSub != null) ? '$activeTitle · $activeSub' : '이전 비정상 종료 (크래시 리포트)';
    final String defaultHome = Platform.environment['HOME'] ?? '/tmp';
    final String projectPath = (widget.crash['activeProjectPath'] as String?) ?? defaultHome;
    
    await OnlyChatRepairJournal.saveSessionLog(
      sessionId: sessionId,
      jobTitle: titleStr,
      projectRoot: projectPath,
      status: '크래시 리포트가 Local 디버그 아카이브에 자동 저장됨',
      messages: <Map<String, String>>[
        <String, String>{
          'role': 'progress',
          'text': text,
        }
      ],
      successfulEdits: <String>{},
      failureReason: (widget.crash['lastUncaughtError'] as String?) ?? '비정상 종료 감지',
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('✓ Local 디버그에 자동 추가되었습니다 (3일간 보존).'),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 3),
      ),
    );
  }

  Future<void> _copyFull() async {
    final String text = _fullReport ??
        await CrashSessionTracker.instance.buildCrashReportClipboardText();
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('크래시 리포트 + errors.log 꼬리를 복사했어요.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _buildInTerminal() async {
    final String? project = widget.crash['activeProjectPath'] as String?;
    final String? deviceId = widget.crash['activeDeviceId'] as String?;
    final String? bundleId = widget.crash['activeBundleId'] as String?;
    if (project == null || project.trim().isEmpty ||
        deviceId == null || deviceId.trim().isEmpty ||
        bundleId == null || bundleId.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            '크래시 리포트에 기기 ID 또는 번들 ID가 없어요. '
            '「전체 진단 복사」 후 수동으로 터미널에서 실행해 주세요.',
          ),
        ),
      );
      return;
    }
    if (!context.mounted) return;
    Navigator.of(context).pop(); // close the sheet first
    final bool ok = await ExternalTerminalInstallQueue.enqueue(
      projectRoot: project.trim(),
      deviceId: deviceId.trim(),
      bundleId: bundleId.trim(),
    );
    if (!ok) {
      DeleteFixNavigator.messengerKey.currentState?.showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Terminal을 시작하지 못했어요. 수동으로 열어 주세요.'),
        ),
      );
      return;
    }
    DeleteFixNavigator.messengerKey.currentState?.showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 8),
        content: Text(
          '✓ Terminal 대기열에 넣었어요. '
          '작업 서랍에서 진행·대기(노란 ⏸)를 확인하세요.',
        ),
      ),
    );
  }

  Future<void> _autoRelocateCommaPath() async {
    final String? project = widget.crash['activeProjectPath'] as String?;
    if (project == null || project.trim().isEmpty) return;
    final CommaRelocatePlan? plan = CommaPathAutoRelocate.planFor(project);
    if (plan == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('이 경로에 쉼표가 포함된 상위 폴더를 찾지 못했어요.'),
        ),
      );
      return;
    }
    final String? gate = await CommaPathAutoRelocate.preflight(plan);
    if (!mounted) return;
    if (gate != null) {
      await showDialog<void>(
        context: context,
        builder: (BuildContext dCtx) => AlertDialog(
          title: const Text('지금은 이동할 수 없어요'),
          content: Text(gate),
          actions: <Widget>[
            FilledButton(
              onPressed: () => Navigator.of(dCtx).pop(),
              child: const Text('확인'),
            ),
          ],
        ),
      );
      return;
    }
    final bool? go = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dCtx) => AlertDialog(
        title: const Text('폴더 이름에서 쉼표 제거 + 단축키 만들기'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text(
                '쉼표(,)가 들어간 폴더는 Xcode·미러 rsync가 겹칠 때 '
                'Mac이 Delete Fix를 강제 종료하는 원인이 됩니다. '
                '아래대로 정리할게요:',
                style: TextStyle(height: 1.35),
              ),
              const SizedBox(height: 10),
              SelectableText(
                '이전: ${plan.oldAncestor}\n새 이름: ${plan.newAncestor}\n'
                '단축키: ${plan.oldAncestor} → ${plan.newAncestor}\n'
                '(이전 경로로 cd / 즐겨찾기 그대로 사용 가능)',
                style: const TextStyle(fontFamily: 'Menlo', fontSize: 11),
              ),
              const SizedBox(height: 10),
              const Text(
                '▌ Delete Fix가 기억하는 프로젝트 경로 · 빌드 기록 · '
                '미러 설정도 새 경로로 자동 옮깁니다. Isle 등 소스 파일은 '
                '건드리지 않아요.',
                style: TextStyle(height: 1.35, fontSize: 12),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dCtx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dCtx).pop(true),
            child: const Text('진행'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;

    final CommaRelocateResult res = await CommaPathAutoRelocate.execute(plan);
    if (!mounted) return;
    if (!res.success) {
      await showDialog<void>(
        context: context,
        builder: (BuildContext dCtx) => AlertDialog(
          title: const Text('이동 실패'),
          content: Text(res.errorKo ?? '알 수 없는 오류'),
          actions: <Widget>[
            FilledButton(
              onPressed: () => Navigator.of(dCtx).pop(),
              child: const Text('확인'),
            ),
          ],
        ),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
        content: Text(
          '✓ 이동 완료: ${plan.newAncestor}\n'
          '단축키: ${plan.oldAncestor}\n'
          '저장된 경로 ${res.migrated}개 새 위치로 갱신했어요.',
        ),
      ),
    );
    setState(() {});
  }

  Future<void> _applyStructuralMitigations() async {
    final String? project = widget.crash['activeProjectPath'] as String?;
    if (project == null || project.trim().isEmpty) return;
    await IosRebuildCrashImmunity.applyAutomaticMitigations(project);
    await TerminalOnlyBuildPolicy.enableAfterCrashRecovery();
    if (!mounted) return;
    setState(() => _terminalOnlyBuilds = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          '자동 완화 적용됨: **Terminal 전용 (모든 빌드)** · 메모리 절약 모드 · '
          '쉼표 경로 미러 · CoreDevice 대기. 더보기 → 빌드 설정에서 끌 수 있어요.',
        ),
      ),
    );
    setState(() {});
  }

  Future<void> _launchMacInTerminal() async {
    final String? project = widget.crash['activeProjectPath'] as String?;
    if (project == null || project.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('크래시 리포트에 프로젝트 경로가 없어요.'),
        ),
      );
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    final projectModel =
        await TerminalOnlyBuildPolicy.resolveProjectForMacBuild(project.trim());
    final bool ok = await MacBuildTerminal.launch(project: projectModel);
    DeleteFixNavigator.messengerKey.currentState?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 8),
        content: Text(
          ok
              ? '✓ Mac 빌드를 **외부 Terminal**에서 시작했어요.'
              : 'Terminal을 열지 못했어요. Mac 탭 → 「Terminal에서 빌드」를 눌러주세요.',
        ),
      ),
    );
  }

  Future<void> _copyAgentBundle() async {
    final String agent = await AgentDiagnosticBundle.buildClipboardBundle();
    final String crash =
        _fullReport ??
            await CrashSessionTracker.instance.buildCrashReportClipboardText();
    await Clipboard.setData(ClipboardData(text: '$crash\n\n$agent'));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('크래시 + 전체 진단 번들을 복사했어요.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _dismiss() {
    IosRebuildSurvival.clearPendingResume();
    CrashSessionTracker.instance.clearPendingCrashReport();
    Navigator.of(context).pop();
  }

  Future<void> _resumeReinstall() async {
    if (IosRebuildSurvival.pendingResume == null) return;
    if (!mounted) return;
    Navigator.of(context).pop();
    final bool fired = await IosRebuildAutoResume.manualResume();
    if (!fired && mounted) {
      DeleteFixNavigator.messengerKey.currentState?.showSnackBar(
        const SnackBar(
          content: Text(
            '▌ 자동 재시도 한도(10분 안 3회) 초과 — 다른 RAM 사용 앱을 닫고 '
            '직접 「재설치」를 다시 눌러주세요.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final String job =
        '${widget.crash['activeJobTitle'] ?? '—'} · ${widget.crash['activeJobSubtitle'] ?? ''}';
    final String project =
        (widget.crash['activeProjectPath'] as String?) ?? '(없음)';
    final String phase = (widget.crash['phase'] as String?) ?? 'unknown';
    final String build = (widget.crash['appBuild'] as String?) ?? '?';
    final String? lastErr = widget.crash['lastUncaughtError'] as String?;
    final bool scrollStorageBug =
        phase == 'scroll_storage_corruption' ||
        (lastErr != null &&
            failureLogLooksLikeScrollRestoreBoolDoubleCast(lastErr));
    final bool iosRebuildKill =
        IosRebuildSurvival.looksLikeMacKilledDuringIosRebuild(widget.crash);
    final bool macBuildKill = phase == 'mac_build';
    final bool commaPath = IosProjectPathRisk.hasComma(project);
    final bool canResume = iosRebuildKill && IosRebuildSurvival.pendingResume != null;
    final RootCauseReport? rc = _rootCause;
    final bool safeNow = rc?.safeForOneTapResume ?? false;
    final bool resumeButtonEnabled = canResume && safeNow;

    return DraggableScrollableSheet(
      initialChildSize: 0.82,
      maxChildSize: 0.95,
      minChildSize: 0.45,
      expand: false,
      builder: (BuildContext ctx, ScrollController scroll) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFFF4FAFF),
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: <Widget>[
              const SizedBox(height: 8),
              Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  controller: scroll,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: <Widget>[
                    Icon(Icons.warning_amber_rounded,
                        color: Colors.orange.shade800),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        '이전 실행이 비정상 종료됨',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '닫기',
                      onPressed: _dismiss,
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    scrollStorageBug
                        ? '「실패 기록」목록의 스크롤 상태가 꼬여 Delete Fix가 '
                          '반복해서 멈췄을 수 있어요. 이 빌드에서는 자동으로 고쳤습니다 — '
                          '아래 「확인」 후 iPhone 재설치를 다시 시도하세요.'
                        : macBuildKill
                            ? '**Mac 재빌드** 중 Delete Fix가 메모리 부족으로 '
                              '강제 종료된 것으로 보입니다. '
                              '앱 안 `flutter build macos` 대신 **외부 Terminal**만 '
                              '쓰면 렉·크래시를 피하기 쉬워요. '
                              '아래 「Terminal 전용」을 켠 뒤 Mac 빌드를 다시 시도하세요.'
                            : iosRebuildKill
                                ? 'iPhone **재설치·빌드 중** Mac이 Delete Fix를 '
                                  '강제로 종료한 것으로 보입니다 (메모리·Xcode). '
                                  '작업 로그는 디스크에 저장해 두었어요. '
                                  '「재설치 다시 시작」을 누르면 Blocker 등 이어서 빌드합니다.'
                                : '빌드·재설치 중 Delete Fix가 갑자기 꺼졌을 수 있어요. '
                                  '아래 로그를 복사해 Cursor/에이전트에 붙이거나, '
                                  '「실패 기록」에서 더 볼 수 있어요.',
                    style: TextStyle(
                      fontSize: 13,
                      color: Colors.grey.shade800,
                      height: 1.35,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              if (rc != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _RootCauseCard(report: rc),
                ),
              if (rc != null) const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('이전 빌드: $build',
                            style: const TextStyle(fontFamily: 'Menlo', fontSize: 11)),
                        const SizedBox(height: 6),
                        Text('작업: $job', style: const TextStyle(fontSize: 13)),
                        Text('프로젝트: $project',
                            style: const TextStyle(
                              fontFamily: 'Menlo',
                              fontSize: 11,
                            )),
                        Text('단계: $phase',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade700,
                            )),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Material(
                  color: Colors.indigo.shade50,
                  borderRadius: BorderRadius.circular(10),
                  child: SwitchListTile(
                    title: const Text(
                      'Terminal 전용 (모든 빌드)',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: const Text(
                      'iPhone·Mac·Android·Update all apps — Delete Fix 안 '
                      '무거운 빌드 끄고 외부 Terminal만 사용 (권장).',
                    ),
                    value: _terminalOnlyBuilds,
                    onChanged: (bool v) async {
                      setState(() => _terminalOnlyBuilds = v);
                      await BuildRoutingPrefs.setTerminalOnlyBuilds(v);
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          behavior: SnackBarBehavior.floating,
                          content: Text(
                            v
                                ? '✓ 앞으로 빌드는 **외부 Terminal**만 엽니다.'
                                : '앱 안 빌드도 다시 사용할 수 있어요. RAM에 주의하세요.',
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    FilledButton.icon(
                      onPressed: _copyFull,
                      icon: const Icon(Icons.copy, size: 18),
                      label: const Text('크래시 리포트 복사'),
                    ),
                    FilledButton.icon(
                      onPressed: _addToLocalDebug,
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.deepPurple.shade700,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.archive_rounded, size: 18),
                      label: const Text('Local 디버그에 자동 추가'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _copyAgentBundle,
                      icon: const Icon(Icons.content_paste_go, size: 18),
                      label: const Text('전체 진단 복사'),
                    ),
                    if (macBuildKill)
                      FilledButton.icon(
                        onPressed: _launchMacInTerminal,
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.teal.shade700,
                        ),
                        icon: const Icon(Icons.desktop_mac_rounded, size: 18),
                        label: const Text('Terminal에서 Mac 빌드'),
                      ),
                    if (iosRebuildKill ||
                        commaPath ||
                        phase == 'ios_rebuild' ||
                        phase == 'ios_build')
                      FilledButton.icon(
                        onPressed: _buildInTerminal,
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.indigo.shade700,
                        ),
                        icon: const Icon(
                          Icons.terminal_rounded,
                          size: 18,
                        ),
                        label: const Text('터미널에서 빌드·설치'),
                      ),
                    if (commaPath)
                      FilledButton.icon(
                        onPressed: _autoRelocateCommaPath,
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.green.shade700,
                        ),
                        icon: const Icon(
                          Icons.drive_file_move_rounded,
                          size: 18,
                        ),
                        label: const Text(
                          '폴더에서 쉼표 제거 + 단축키 (권장)',
                        ),
                      ),
                    if (commaPath || iosRebuildKill || macBuildKill)
                      FilledButton.icon(
                        onPressed: _applyStructuralMitigations,
                        icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                        label: const Text('자동 완화 (Terminal 전용 + RAM)'),
                      ),
                    if (iosRebuildKill &&
                        !MemorySafeModeController.instance.active)
                      OutlinedButton.icon(
                        onPressed: () async {
                          await MemorySafeModeController.instance
                              .setUserPreferred(true);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              behavior: SnackBarBehavior.floating,
                              content: Text(
                                '메모리 절약 모드를 켰어요. 더보기(⋮)에서 끌 수 있어요.',
                              ),
                            ),
                          );
                          setState(() {});
                        },
                        icon: const Icon(Icons.shield_moon_outlined, size: 18),
                        label: const Text('메모리 절약 모드 켜기'),
                      ),
                    TextButton(
                      onPressed: () {
                        Navigator.of(context).pop();
                        unawaited(showFailureLogSheet(context));
                      },
                      child: const Text('실패 · 오류 기록'),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: _fullReport == null
                      ? const Center(child: CircularProgressIndicator())
                      : Padding(
                          padding: const EdgeInsets.all(12),
                          child: SelectableText(
                            _fullReport!,
                            style: const TextStyle(
                              fontFamily: 'Menlo',
                              fontSize: 10,
                              height: 1.35,
                            ),
                          ),
                        ),
                ),
              ),
                    ],
                  ),
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (canResume) ...<Widget>[
                        FilledButton.icon(
                          onPressed:
                              resumeButtonEnabled ? _resumeReinstall : null,
                          icon: const Icon(Icons.phone_iphone_rounded),
                          label: Text(
                            resumeButtonEnabled
                                ? '재설치 다시 시작 (자원 여유 충분)'
                                : '재설치 다시 시작 — 자원 여유 부족',
                          ),
                        ),
                        if (!resumeButtonEnabled && rc != null) ...<Widget>[
                          const SizedBox(height: 4),
                          Text(
                            '▌ 안전 게이트: 다른 RAM 사용 앱을 닫은 뒤 시트를 닫았다가 '
                            '다시 열면 자동으로 활성화됩니다.',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.orange.shade800,
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                      ],
                      OutlinedButton(
                        onPressed: _dismiss,
                        child: Text(
                          canResume ? '나중에' : '확인 — 계속 사용',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Wraps the app and prompts once when a prior crash was detected.
class CrashRecoveryHost extends StatefulWidget {
  const CrashRecoveryHost({super.key, required this.child});

  final Widget child;

  @override
  State<CrashRecoveryHost> createState() => _CrashRecoveryHostState();
}

class _CrashRecoveryHostState extends State<CrashRecoveryHost> {
  bool _shown = false;
  int _attempts = 0;

  @override
  void initState() {
    super.initState();
    IosRebuildAutoResume.armCleanRunReset();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShow());
  }

  Future<void> _maybeShow() async {
    if (_shown || !mounted) return;
    if (CrashSessionTracker.instance.pendingCrashReport == null) return;

    final BuildContext? navCtx = DeleteFixNavigator.rootKey.currentContext;
    if (navCtx == null || Navigator.maybeOf(navCtx) == null) {
      if (_attempts++ < 8) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShow());
      }
      return;
    }

    _shown = true;

    final bool handledByAutoResume =
        await IosRebuildAutoResume.tryAutoResume();
    if (handledByAutoResume || !mounted) return;
    await showCrashRecoverySheetIfNeeded(context);
  }

  @override
  Widget build(BuildContext context) => GlobalErrorDebuggerBanner(
    report: CrashSessionTracker.instance.liveUncaughtError,
    messengerKey: DeleteFixNavigator.messengerKey,
    onOpenRecovery: () {
      final BuildContext? navCtx = DeleteFixNavigator.rootKey.currentContext;
      if (navCtx != null) unawaited(showFailureLogSheet(navCtx));
    },
    child: widget.child,
  );
}

/// Prominent diagnosis card at the top of the crash sheet — tells the user
/// **what** killed Delete Fix and **what to do** before re-firing the build.
class _RootCauseCard extends StatelessWidget {
  const _RootCauseCard({required this.report});
  final RootCauseReport report;

  Color _accent() {
    switch (report.kind) {
      case RootCauseKind.macOsJetsam:
      case RootCauseKind.lowFreeRamAtCrash:
      case RootCauseKind.memoryPressureAtCrash:
      case RootCauseKind.lowFreeRamNow:
      case RootCauseKind.memoryPressureNow:
        return Colors.orange.shade700;
      case RootCauseKind.diskFullAtCrash:
      case RootCauseKind.diskFullNow:
        return Colors.deepOrange.shade700;
      case RootCauseKind.commaPathBuildKillRisk:
      case RootCauseKind.commaPathHighSwapBuildKill:
        return Colors.deepPurple.shade700;
      case RootCauseKind.killedDuringBuildUnknown:
      case RootCauseKind.unknown:
        return Colors.blueGrey.shade700;
    }
  }

  @override
  Widget build(BuildContext context) {
    final Color accent = _accent();
    return Card(
      elevation: 0,
      color: accent.withValues(alpha: 0.06),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: accent.withValues(alpha: 0.4)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.health_and_safety_rounded, color: accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '자동 진단',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: accent,
                    ),
                  ),
                ),
                Text(
                  report.kind.id,
                  style: TextStyle(
                    fontFamily: 'Menlo',
                    fontSize: 10,
                    color: Colors.grey.shade700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SelectableText(
              report.summaryKo,
              style: const TextStyle(fontSize: 12.5, height: 1.4),
            ),
            if (report.remediations.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                '권장 조치',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Colors.grey.shade800,
                ),
              ),
              const SizedBox(height: 4),
              for (final RemediationAction r in report.remediations)
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 2),
                  child: Text(
                    '• ${r.koLabel}',
                    style: TextStyle(
                        fontSize: 12, color: Colors.grey.shade900),
                  ),
                ),
            ],
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Icon(
                  report.safeForOneTapResume
                      ? Icons.check_circle_outline
                      : Icons.do_not_disturb_on_outlined,
                  size: 16,
                  color: report.safeForOneTapResume
                      ? Colors.green.shade700
                      : Colors.orange.shade800,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    report.safeForOneTapResume
                        ? '현재 자원 여유 충분 — 안전 재개 가능'
                        : '자원 부족 — 다른 앱을 닫고 다시 열어 주세요',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: report.safeForOneTapResume
                          ? Colors.green.shade800
                          : Colors.orange.shade900,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
