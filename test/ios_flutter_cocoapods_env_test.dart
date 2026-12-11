import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/ios_cocoapods_prepare.dart';
import 'package:app_delete_assistant/desktop/ios_flutter_cocoapods_env.dart';
import 'package:app_delete_assistant/desktop/job_silence_phase.dart';

void main() {
  test('augment prepends pod dir and standard PATH tail', () async {
    final Map<String, String> base = <String, String>{
      'PATH': '/custom/bin',
      'HOME': Platform.environment['HOME'] ?? '/tmp',
    };
    final Map<String, String> out =
        await FlutterIosCocoaPodsEnv.augment(base);
    expect(out['PATH'], contains('/custom/bin'));
    expect(out['PATH'], contains('/usr/bin'));
    expect(out['LANG'], 'en_US.UTF-8');
    final String? pod = await IosCocoaPodsPrepare.resolvePodExecutable(out);
    if (pod != null) {
      expect(out['PATH'], contains(File(pod).parent.path));
      expect(out['DELETE_FIX_POD_EXECUTABLE'], pod);
    }
  });

  test('ensureFlutterWillSeeCocoaPods accepts or schedules bash wrapper', () async {
    final String? pod = await IosCocoaPodsPrepare.resolvePodExecutable(
      Map<String, String>.from(Platform.environment),
    );
    if (pod == null) {
      return;
    }
    final FlutterIosCocoaPodsPrepareResult prep =
        await FlutterIosCocoaPodsEnv.ensureFlutterWillSeeCocoaPods(
      baseEnv: <String, String>{
        'PATH': '/usr/bin:/bin',
        'HOME': Platform.environment['HOME'] ?? '/tmp',
      },
    );
    expect(prep.environment['DELETE_FIX_POD_EXECUTABLE'], pod);
    expect(
      prep.probe.flutterWillAccept || prep.needsBashWrapperForFlutter,
      isTrue,
      reason: 'minimal GUI PATH: direct probe or bash-wrapper fallback',
    );
  });

  test('bash script escapes paths with spaces and commas', () async {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    final Directory tmp = Directory(
      '$home/Library/Caches/DeleteFix/flutter_ios_build_scripts_test',
    );
    if (await tmp.exists()) {
      await tmp.delete(recursive: true);
    }
    final String cwd =
        '$home/Desktop/appDev/AI chat, Educate/43Notion_to_Chat';
    final String safe =
        '$home/Library/Caches/DeleteFix/flutter_space_safe_paths/test/project';
    final Map<String, String> env = await FlutterIosCocoaPodsEnv.augment(
      <String, String>{
        'HOME': home,
        'PATH': '/opt/homebrew/bin:/usr/bin:/bin',
        'FLUTTER_APPLICATION_PATH': safe,
        'DELETE_FIX_FORCE_IOS_PATHS': '1',
        'DELETE_FIX_CANONICAL_ROOT': cwd,
      },
    );
    final int code = await FlutterIosCocoaPodsEnv.runViaBashWrapper(
      run:
          (String executable, List<String> arguments,
              {String? workingDirectory,
              Map<String, String>? environment,
              JobSilencePhase silencePhase = JobSilencePhase.general}) async {
        expect(executable, '/bin/bash');
        expect(arguments, isNotEmpty);
        final String script = arguments.first;
        final String text = await File(script).readAsString();
        expect(text, contains('FLUTTER_APPLICATION_PATH='));
        expect(text, contains('sed -i'));
        expect(text, isNot(contains("'\$PATH'")));
        final ProcessResult check = await Process.run(
          '/bin/bash',
          <String>['-n', script],
        );
        expect(check.exitCode, 0, reason: 'bash -n syntax check');
        return 0;
      },
      executable: '/opt/homebrew/bin/flutter',
      arguments: <String>['build', 'ios', '--release'],
      workingDirectory: cwd,
      environment: env,
    );
    expect(code, 0);
  });
}
