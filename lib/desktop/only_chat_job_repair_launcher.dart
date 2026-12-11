import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';

import 'job_retry.dart';
import 'jobs.dart';

class OnlyChatJobRepairWindowSpec {
  const OnlyChatJobRepairWindowSpec({
    required this.jobId,
    required this.jobTitle,
    required this.projectRoot,
    required this.initialPrompt,
    required this.retrySpec,
  });

  final String jobId;
  final String jobTitle;
  final String projectRoot;
  final String initialPrompt;
  final JobRetrySpec retrySpec;

  Map<String, Object?> toJson() => <String, Object?>{
    'jobId': jobId,
    'jobTitle': jobTitle,
    'projectRoot': projectRoot,
    'initialPrompt': initialPrompt,
    'retrySpec': retrySpec.toJson(),
  };

  static OnlyChatJobRepairWindowSpec? fromJson(Map<String, dynamic> json) {
    final JobRetrySpec? retry = JobRetrySpec.fromJson(json['retrySpec']);
    final String jobId = json['jobId'] as String? ?? '';
    final String projectRoot = json['projectRoot'] as String? ?? '';
    final String prompt = json['initialPrompt'] as String? ?? '';
    if (retry == null ||
        jobId.isEmpty ||
        projectRoot.isEmpty ||
        prompt.isEmpty) {
      return null;
    }
    return OnlyChatJobRepairWindowSpec(
      jobId: jobId,
      jobTitle: json['jobTitle'] as String? ?? '실패 작업',
      projectRoot: projectRoot,
      initialPrompt: prompt,
      retrySpec: retry,
    );
  }
}

abstract final class OnlyChatJobRepairWindowLauncher {
  OnlyChatJobRepairWindowLauncher._();

  static const String windowArgPrefix = 'deletefix_launcher:only_chat_repair|';

  static bool isWindowArgs(String? arguments) =>
      arguments?.startsWith(windowArgPrefix) ?? false;

  static Future<void> openForJob(
    Job job, {
    required String projectRoot,
    required String initialPrompt,
    required JobRetrySpec retrySpec,
  }) async {
    if (!Platform.isMacOS) {
      throw StateError('Only Chat 작업창은 macOS 전용입니다.');
    }
    final Directory root = Directory(projectRoot);
    if (!await root.exists()) throw StateError('Only Chat 작업공간을 찾지 못했습니다.');
    final String resolvedRoot = await root.resolveSymbolicLinks();
    final OnlyChatJobRepairWindowSpec spec = OnlyChatJobRepairWindowSpec(
      jobId: job.id,
      jobTitle: job.title,
      projectRoot: resolvedRoot,
      initialPrompt: initialPrompt,
      retrySpec: retrySpec,
    );
    final String name =
        'delete_fix_only_chat_repair_${DateTime.now().microsecondsSinceEpoch}.json';
    final File file = File('${Directory.systemTemp.path}/$name');
    await file.writeAsString(jsonEncode(spec.toJson()), flush: true);
    final WindowController controller = await WindowController.create(
      WindowConfiguration(
        arguments: '$windowArgPrefix${file.path}',
        hiddenAtLaunch: false,
      ),
    );
    await controller.show();
  }
}

extension OnlyChatJobRepairWindowClose on WindowController {
  Future<void> closeOnlyChatJobRepairWindow() async {
    try {
      await invokeMethod<void>('window_close');
    } catch (_) {
      // Ignore older engines and headless test runners.
    }
  }
}
