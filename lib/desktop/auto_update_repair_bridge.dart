import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'job_repair_and_retry.dart';
import 'job_retry.dart';
import 'jobs.dart';
import 'only_chat_failure_diagnostic.dart';
import 'only_chat_job_repair_launcher.dart';

typedef AutoUpdateRepairRunner = Future<bool> Function(
  Job job, {
  required Future<void> Function(JobRetrySpec retry, String projectRoot)
      openOnlyChatRepair,
});

typedef AutoUpdateRepairWindowOpener = Future<void> Function(
  Job job, {
  required String projectRoot,
  required String initialPrompt,
  required JobRetrySpec retrySpec,
});

/// Hands failed `df-deploy` auto-update builds (written by auto_update.py to
/// ~/.deletefix/repair-requests) to the normal Only Chat self-repair flow.
///
/// Never repairs a project that is still being edited (AI/human): such
/// requests stay pending until the project has been quiet for [quiet].
class AutoUpdateRepairBridge {
  AutoUpdateRepairBridge._({
    Directory Function()? requestsDirProvider,
    bool Function()? isPlatformSupported,
    Future<bool> Function(String root)? isProjectQuiet,
    JobController? jobController,
    AutoUpdateRepairRunner? runRepair,
    AutoUpdateRepairWindowOpener? openOnlyChatWindow,
    Future<void> Function(File file)? markHandled,
  }) : _requestsDirProvider = requestsDirProvider ?? _defaultRequestsDir,
       _isPlatformSupported = isPlatformSupported ?? _defaultPlatformSupported,
       _isProjectQuiet = isProjectQuiet,
       _jobController = jobController ?? JobController.instance,
       _runRepair = runRepair ?? JobRepairAndRetry.run,
       _openOnlyChatWindow =
           openOnlyChatWindow ?? OnlyChatJobRepairWindowLauncher.openForJob,
       _markHandledOverride = markHandled;

  @visibleForTesting
  factory AutoUpdateRepairBridge.forTesting({
    required Directory requestsDir,
    bool Function()? isPlatformSupported,
    Future<bool> Function(String root)? isProjectQuiet,
    JobController? jobController,
    AutoUpdateRepairRunner? runRepair,
    AutoUpdateRepairWindowOpener? openOnlyChatWindow,
    Future<void> Function(File file)? markHandled,
  }) => AutoUpdateRepairBridge._(
    requestsDirProvider: () => requestsDir,
    isPlatformSupported: isPlatformSupported ?? () => true,
    isProjectQuiet: isProjectQuiet ?? (_) async => true,
    jobController: jobController,
    runRepair: runRepair,
    openOnlyChatWindow: openOnlyChatWindow,
    markHandled: markHandled,
  );

  static final AutoUpdateRepairBridge instance = AutoUpdateRepairBridge._();

  static const Duration quiet = Duration(minutes: 15);
  final Directory Function() _requestsDirProvider;
  final bool Function() _isPlatformSupported;
  final Future<bool> Function(String root)? _isProjectQuiet;
  final JobController _jobController;
  final AutoUpdateRepairRunner _runRepair;
  final AutoUpdateRepairWindowOpener _openOnlyChatWindow;
  final Future<void> Function(File file)? _markHandledOverride;
  final Map<String, Job> _jobsByRequestKey = <String, Job>{};
  final Set<String> _launchedRequestKeys = <String>{};

  Timer? _timer;
  bool _busy = false;

  static Directory _defaultRequestsDir() =>
      Directory('${Platform.environment['HOME']}/.deletefix/repair-requests');

  static bool _defaultPlatformSupported() => Platform.isMacOS;

  Directory get _dir => _requestsDirProvider();

  void start() {
    _timer ??= Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(poll()),
    );
    unawaited(poll());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> poll() async {
    if (_busy || !_isPlatformSupported()) return;
    final Directory dir = _dir;
    if (!await dir.exists()) return;
    _busy = true;
    try {
      final List<File> files = <File>[];
      await for (final FileSystemEntity e in dir.list()) {
        if (e is! File || !e.path.endsWith('.json')) continue;
        if (e.path.endsWith('.handled.json')) continue;
        files.add(e);
      }
      files.sort((File a, File b) => a.path.compareTo(b.path));
      for (final File file in files) {
        try {
          await _handle(file);
        } catch (_) {
          // Preserve the pending request file and retry on the next tick.
        }
      }
    } catch (_) {
      // Best effort; retried on the next tick.
    } finally {
      _busy = false;
    }
  }

  Future<bool> projectIsQuiet(String root) async {
    if (await File('$root/.git/index.lock').exists()) return false;
    final ProcessResult r = await Process.run('git', <String>[
      '-C',
      root,
      'status',
      '--porcelain',
      '-uall',
    ]);
    final DateTime now = DateTime.now();
    for (final String line in const LineSplitter().convert('${r.stdout}')) {
      if (line.length < 4) continue;
      final File f = File('$root/${line.substring(3).split(' -> ').last}');
      try {
        if (now.difference(f.statSync().modified) < quiet) return false;
      } catch (_) {}
    }
    return true;
  }

  static String _subtitleForHead(String head) {
    if (head.isEmpty) return 'df-deploy auto-update';
    final String shortHead = head.length > 8 ? head.substring(0, 8) : head;
    return 'df-deploy auto-update · $shortHead';
  }

  Job _ensureRegisteredFailedJob({
    required String requestKey,
    required String title,
    required String subtitle,
    required String projectRoot,
    required String prompt,
    required JobRetrySpec retrySpec,
  }) {
    final Job? tracked = _jobsByRequestKey[requestKey];
    if (tracked != null &&
        _jobController.jobs.any((Job existing) => existing.id == tracked.id)) {
      return tracked;
    }

    for (final Job existing in _jobController.jobs) {
      if (existing.status == JobStatus.failed &&
          existing.title == title &&
          existing.subtitle == subtitle &&
          existing.retrySpec?.projectRoot == projectRoot &&
          existing.retrySpec?.bundleId == retrySpec.bundleId) {
        _jobsByRequestKey[requestKey] = existing;
        return existing;
      }
    }

    final Job job = _jobController.add(title: title, subtitle: subtitle);
    job.autoRetryAllowed = false;
    job.bindProjectRoot(projectRoot);
    for (final String line in const LineSplitter().convert(prompt)) {
      job.appendLine(line);
    }
    job.setRetrySpec(retrySpec);
    job.markFailed();
    _jobsByRequestKey[requestKey] = job;
    return job;
  }

  Future<void> _markHandled(File file) async {
    final Future<void> Function(File file)? override = _markHandledOverride;
    if (override != null) {
      await override(file);
      return;
    }
    if (!await file.exists()) return;
    await file.rename(
      file.path.replaceFirst(RegExp(r'\.json$'), '.handled.json'),
    );
  }

  static bool _isCapacityBlocked(Job job) {
    final String log = job.log.join('\n');
    return log.contains('용량 부족') ||
        log.contains('디스크 여유 공간 부족으로 빌드가 차단') ||
        log.contains('shortfallGiB') ||
        log.contains('No space left on device');
  }

  Future<void> _handle(File file) async {
    final String requestKey = file.path;
    if (_launchedRequestKeys.contains(requestKey)) {
      await _markHandled(file);
      _launchedRequestKeys.remove(requestKey);
      _jobsByRequestKey.remove(requestKey);
      return;
    }

    final Object? raw = jsonDecode(await file.readAsString());
    if (raw is! Map<String, dynamic>) return;
    final String root = raw['projectRoot'] as String? ?? '';
    final String prompt = raw['initialPrompt'] as String? ?? '';
    if (root.isEmpty || prompt.isEmpty || !await Directory(root).exists()) {
      return;
    }
    final Future<bool> Function(String root) quietCheck =
        _isProjectQuiet ?? projectIsQuiet;
    if (!await quietCheck(root)) return; // someone is working: don't touch.

    final String project = raw['project'] as String? ?? 'project';
    final String head = (raw['head'] as String? ?? '').trim();
    final JobRetrySpec retrySpec = JobRetrySpec(
      kind: JobRetryKind.iosReinstall,
      projectRoot: root,
      bundleId: raw['bundleId'] as String?,
      deviceId: raw['deviceId'] as String?,
      nativeIos: raw['nativeIos'] == true,
    );
    final Job job = _ensureRegisteredFailedJob(
      requestKey: requestKey,
      title: '$project 자동 업데이트 빌드 실패',
      subtitle: _subtitleForHead(head),
      projectRoot: root,
      prompt: prompt,
      retrySpec: retrySpec,
    );

    bool windowOpened = false;
    final bool launched = await _runRepair(
      job,
      openOnlyChatRepair: (JobRetrySpec retry, String projectRoot) async {
        if (!identical(retry, job.retrySpec)) {
          job.setRetrySpec(retry);
        }
        await _openOnlyChatWindow(
          job,
          projectRoot: projectRoot,
          initialPrompt: OnlyChatFailureDiagnostic.buildRepairPrompt(job),
          retrySpec: retry,
        );
        windowOpened = true;
        _launchedRequestKeys.add(requestKey);
      },
    );

    if (!launched && !windowOpened) {
      // Capacity is an environmental blocker, not evidence that source repair
      // should be retried every 30 seconds. Keep the failed Job available for
      // an explicit retry after capacity changes, and retire this auto request.
      if (_isCapacityBlocked(job)) {
        await _markHandled(file);
        _jobsByRequestKey.remove(requestKey);
      }
      return;
    }

    _launchedRequestKeys.add(requestKey);
    await _markHandled(file);
    _launchedRequestKeys.remove(requestKey);
    _jobsByRequestKey.remove(requestKey);
  }
}
