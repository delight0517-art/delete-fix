import 'dart:convert';
import 'dart:io';

import 'package:app_delete_assistant/desktop/auto_update_repair_bridge.dart';
import 'package:app_delete_assistant/desktop/job_retry.dart';
import 'package:app_delete_assistant/desktop/jobs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<File> _writeRequest({
  required Directory requestsDir,
  required String fileName,
  required String projectRoot,
  String project = 'demo_app',
  String head = '1234567890abcdef',
  String bundleId = 'com.test.demo',
  String deviceId = 'DEVICE-123',
  bool nativeIos = false,
  String initialPrompt = 'error: build failed\nmissing symbol',
}) async {
  final File file = File('${requestsDir.path}/$fileName');
  await file.writeAsString(
    jsonEncode(<String, Object?>{
      'project': project,
      'projectRoot': projectRoot,
      'head': head,
      'bundleId': bundleId,
      'deviceId': deviceId,
      'nativeIos': nativeIos,
      'initialPrompt': initialPrompt,
    }),
    flush: true,
  );
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory requestsDir;
  late Directory projectDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    JobRetryHub.handler = null;
    JobController.instance.clearFinished();
    tempDir = await Directory.systemTemp.createTemp(
      'deletefix-autoupdate-bridge-',
    );
    requestsDir = Directory('${tempDir.path}/repair-requests');
    projectDir = Directory('${tempDir.path}/demo_app');
    await requestsDir.create(recursive: true);
    await projectDir.create(recursive: true);
  });

  tearDown(() async {
    JobRetryHub.handler = null;
    JobController.instance.clearFinished();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'registers failed retryable job in JobController before launch and marks request handled on success',
    () async {
      final File requestFile = await _writeRequest(
        requestsDir: requestsDir,
        fileName: 'demo-12345678.json',
        projectRoot: projectDir.path,
        nativeIos: true,
      );

      final List<String> launchedJobIds = <String>[];
      final AutoUpdateRepairBridge bridge = AutoUpdateRepairBridge.forTesting(
        requestsDir: requestsDir,
        runRepair: (
          Job job, {
          required Future<void> Function(JobRetrySpec retry, String projectRoot)
              openOnlyChatRepair,
        }) async {
          await openOnlyChatRepair(job.retrySpec!, job.retrySpec!.projectRoot);
          return true;
        },
        openOnlyChatWindow: (
          Job job, {
          required String projectRoot,
          required String initialPrompt,
          required JobRetrySpec retrySpec,
        }) async {
          // Verify _retryFailedJobForOnlyChat lookup contract BEFORE launch returns.
          final List<Job> matches = JobController.instance.jobs
              .where((Job registered) => registered.id == job.id)
              .toList();
          expect(matches, hasLength(1));
          expect(matches.single.status, JobStatus.failed);
          expect(matches.single.retrySpec, isNotNull);
          expect(matches.single.retrySpec!.kind, JobRetryKind.iosReinstall);
          expect(matches.single.retrySpec!.projectRoot, projectDir.path);
          expect(matches.single.retrySpec!.bundleId, 'com.test.demo');
          expect(matches.single.retrySpec!.deviceId, 'DEVICE-123');
          expect(matches.single.retrySpec!.nativeIos, isTrue);
          expect(matches.single.autoRetryAllowed, isFalse);
          expect(projectRoot, projectDir.path);
          expect(initialPrompt, isNotEmpty);
          expect(retrySpec.bundleId, 'com.test.demo');

          // Request must still be pending until the launcher succeeds.
          expect(await requestFile.exists(), isTrue);
          launchedJobIds.add(job.id);
        },
      );

      await bridge.poll();

      expect(launchedJobIds, hasLength(1));
      expect(await requestFile.exists(), isFalse);
      final File handledFile = File('${requestsDir.path}/demo-12345678.handled.json');
      expect(await handledFile.exists(), isTrue);
      expect(
        JobController.instance.jobs
            .where((Job j) => j.id == launchedJobIds.single),
        hasLength(1),
      );

      // Subsequent poll must not duplicate jobs or windows.
      await bridge.poll();
      expect(launchedJobIds, hasLength(1));
      expect(JobController.instance.jobs, hasLength(1));
    },
  );

  test(
    'preserves pending request on JobRepairAndRetry early return and avoids duplicate jobs across polls',
    () async {
      final File requestFile = await _writeRequest(
        requestsDir: requestsDir,
        fileName: 'early-return-12345678.json',
        projectRoot: projectDir.path,
      );
      final File handledFile = File(
        '${requestsDir.path}/early-return-12345678.handled.json',
      );

      int openCalls = 0;
      // Uses real JobRepairAndRetry.run; with JobRetryHub.handler == null it
      // returns early (false) without calling openOnlyChatWindow.
      final AutoUpdateRepairBridge bridge = AutoUpdateRepairBridge.forTesting(
        requestsDir: requestsDir,
        openOnlyChatWindow: (
          Job job, {
          required String projectRoot,
          required String initialPrompt,
          required JobRetrySpec retrySpec,
        }) async {
          openCalls++;
        },
      );

      await bridge.poll();
      expect(openCalls, 0);
      expect(await requestFile.exists(), isTrue);
      expect(await handledFile.exists(), isFalse);
      expect(JobController.instance.jobs, hasLength(1));
      final String firstJobId = JobController.instance.jobs.single.id;

      // Second poll while still returning early must reuse the registered job.
      await bridge.poll();
      expect(openCalls, 0);
      expect(await requestFile.exists(), isTrue);
      expect(await handledFile.exists(), isFalse);
      expect(JobController.instance.jobs, hasLength(1));
      expect(JobController.instance.jobs.single.id, firstJobId);
    },
  );

  test(
    'handles a capacity-blocked auto repair once and leaves the failed job for explicit retry',
    () async {
      final File requestFile = await _writeRequest(
        requestsDir: requestsDir,
        fileName: 'capacity-blocked.json',
        projectRoot: projectDir.path,
      );
      final File handledFile = File(
        '${requestsDir.path}/capacity-blocked.handled.json',
      );

      int repairCalls = 0;
      final AutoUpdateRepairBridge bridge = AutoUpdateRepairBridge.forTesting(
        requestsDir: requestsDir,
        runRepair: (
          Job job, {
          required Future<void> Function(JobRetrySpec retry, String projectRoot)
              openOnlyChatRepair,
        }) async {
          repairCalls++;
          job.appendLine(
            '▌ 디스크 여유 공간 부족으로 빌드가 차단되어 코드 복구(Only Chat)를 열지 않습니다.',
          );
          return false;
        },
        openOnlyChatWindow: (
          Job job, {
          required String projectRoot,
          required String initialPrompt,
          required JobRetrySpec retrySpec,
        }) async {
          fail('Capacity failures must not open the repair window.');
        },
      );

      await bridge.poll();
      await bridge.poll();

      expect(repairCalls, 1);
      expect(await requestFile.exists(), isFalse);
      expect(await handledFile.exists(), isTrue);
      expect(JobController.instance.jobs, hasLength(1));
      expect(JobController.instance.jobs.single.status, JobStatus.failed);
    },
  );

  test(
    'preserves pending request on launcher exception and retries with same job on next poll',
    () async {
      final File requestFile = await _writeRequest(
        requestsDir: requestsDir,
        fileName: 'throw-then-succeed.json',
        projectRoot: projectDir.path,
      );
      final File handledFile = File(
        '${requestsDir.path}/throw-then-succeed.handled.json',
      );

      int attempts = 0;
      final List<String> seenJobIds = <String>[];
      final AutoUpdateRepairBridge bridge = AutoUpdateRepairBridge.forTesting(
        requestsDir: requestsDir,
        runRepair: (
          Job job, {
          required Future<void> Function(JobRetrySpec retry, String projectRoot)
              openOnlyChatRepair,
        }) async {
          await openOnlyChatRepair(job.retrySpec!, job.retrySpec!.projectRoot);
          return true;
        },
        openOnlyChatWindow: (
          Job job, {
          required String projectRoot,
          required String initialPrompt,
          required JobRetrySpec retrySpec,
        }) async {
          attempts++;
          seenJobIds.add(job.id);
          if (attempts == 1) {
            throw StateError('Only Chat window launcher unavailable');
          }
        },
      );

      // First poll throws inside launcher: request stays pending, job stays registered.
      await bridge.poll();
      expect(attempts, 1);
      expect(await requestFile.exists(), isTrue);
      expect(await handledFile.exists(), isFalse);
      expect(JobController.instance.jobs, hasLength(1));

      // Second poll succeeds using the exact same registered Job and marks handled.
      await bridge.poll();
      expect(attempts, 2);
      expect(seenJobIds[1], seenJobIds[0]);
      expect(JobController.instance.jobs, hasLength(1));
      expect(await requestFile.exists(), isFalse);
      expect(await handledFile.exists(), isTrue);

      // Third poll is a no-op.
      await bridge.poll();
      expect(attempts, 2);
      expect(JobController.instance.jobs, hasLength(1));
    },
  );

  test(
    'does not open a duplicate window if marking handled fails after successful launch',
    () async {
      final File requestFile = await _writeRequest(
        requestsDir: requestsDir,
        fileName: 'rename-retry.json',
        projectRoot: projectDir.path,
      );
      final File handledFile = File(
        '${requestsDir.path}/rename-retry.handled.json',
      );

      int launchCount = 0;
      int renameAttempts = 0;
      final AutoUpdateRepairBridge bridge = AutoUpdateRepairBridge.forTesting(
        requestsDir: requestsDir,
        runRepair: (
          Job job, {
          required Future<void> Function(JobRetrySpec retry, String projectRoot)
              openOnlyChatRepair,
        }) async {
          await openOnlyChatRepair(job.retrySpec!, job.retrySpec!.projectRoot);
          return true;
        },
        openOnlyChatWindow: (
          Job job, {
          required String projectRoot,
          required String initialPrompt,
          required JobRetrySpec retrySpec,
        }) async {
          launchCount++;
        },
        markHandled: (File file) async {
          renameAttempts++;
          if (renameAttempts == 1) {
            throw const FileSystemException('transient rename failure');
          }
          await file.rename(
            file.path.replaceFirst(RegExp(r'\.json$'), '.handled.json'),
          );
        },
      );

      await bridge.poll();
      expect(launchCount, 1);
      expect(renameAttempts, 1);
      expect(await requestFile.exists(), isTrue);
      expect(await handledFile.exists(), isFalse);

      // Next poll completes marking handled without launching a second window.
      await bridge.poll();
      expect(launchCount, 1);
      expect(renameAttempts, 2);
      expect(await requestFile.exists(), isFalse);
      expect(await handledFile.exists(), isTrue);
      expect(JobController.instance.jobs, hasLength(1));
    },
  );

  test(
    'Only Chat repair window exposes only read_file and edit_file and guards retry on turn completion and confirmed edits',
    () async {
      final File windowSource = File('lib/desktop/only_chat_job_repair_window.dart');
      final String code = await windowSource.readAsString();

      // Ensure allowedTools contract matches automatic approval whitelist:
      // only read_file and edit_file are exposed.
      expect(
        code.contains(
          "'allowedTools': <String>[\\n            'read_file',\\n            'edit_file',\\n          ],",
        ) ||
            code.contains(
              "'allowedTools': <String>[\n            'read_file',\n            'edit_file',\n          ],",
            ),
        isTrue,
      );

      // Verify that tool approval explicitly approves only read_file and edit_file and rejects all other tools
      expect(
        code.contains("if (name == 'read_file' || name == 'edit_file')"),
        isTrue,
      );
      expect(code, contains("'modelSelection': 'account-router:gpt-6-luna'"));
      expect(code, contains("'reasoningEffort': 'low'"));
      expect(code, contains('response.stream.bytesToString()'));
      expect(
        code.contains("await _decideTool(requestId, sessionId, 'approve');"),
        isTrue,
      );
      expect(
        code.contains("await _decideTool(requestId, sessionId, 'reject');"),
        isTrue,
      );

      // Verify the invariant: retryFailedJob is only invoked when turnComplete, [DONE],
      // internal session confirmation, and at least one confirmed edit are satisfied,
      // and only invoked once.
      expect(
        code.contains("if (!turnComplete || !streamDone)"),
        isTrue,
      );
      expect(
        code.contains("if (!_hasInternalSessionId)"),
        isTrue,
      );
      expect(
        code.contains(
          "if (_successfulEdits.isNotEmpty && !_retryRequested) {",
        ),
        isTrue,
      );
      expect(
        code.contains(
          "final bool accepted = await LauncherIpcClient.instance.retryFailedJob(",
        ),
        isTrue,
      );
    },
  );
}
