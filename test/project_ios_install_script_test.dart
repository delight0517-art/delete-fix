import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/ios_profile_dev_fast_path.dart';
import 'package:app_delete_assistant/desktop/project_ios_install_script.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('findRelativePathSync checks candidate paths', () {
    expect(ProjectIosInstallScript.candidateRelativePaths, isNotEmpty);
    expect(
      ProjectIosInstallScript.findRelativePathSync('/nonexistent/project'),
      isNull,
    );
  });

  test('terminal release failure matcher includes early exit case', () {
    const String log = '''
▌ pod install (Terminal)
▌ Delete Fix · 빌드 실패 자동 진단 (exit 1)
▌ Delete Fix · 자동 수리할 수 있는 패턴을 찾지 못했어요.
''';
    expect(
      failureLogLooksLikeTerminalBuildExitedBeforeFlutterBuild(log),
      isTrue,
    );
    expect(IosProfileDevFastPath.matchesFailureLog(log), isTrue);
  });

  test('derived data log matches release failure', () {
    expect(
      failureLogLooksLikeTerminalIosReleaseBuildFailed('''
Error (Xcode): error: accessing build database ".../build.db": disk I/O error
Failed to build iOS app
'''),
      isTrue,
    );
  });

  test('terminal bundle passes device id as argv to install script', () {
    final bundle = ProjectIosInstallScript.terminalBuildBundle(
      projectRoot: '/tmp/isle',
      relativePath: 'tool/install_iphone.sh',
      coreDeviceUuid: 'FF688590-6923-5264-8C92-DEA3F99775A5',
    );
    expect(
      bundle.bashBody,
      contains(
        "/bin/bash 'tool/install_iphone.sh' 'FF688590-6923-5264-8C92-DEA3F99775A5'",
      ),
    );
    expect(bundle.bashBody, contains('export DEVICE='));
  });

  test('project install script early fail matcher', () {
    const String log = '''
▶ Delete Fix · 프로젝트 설치 스크립트 (tool/install_iphone.sh)
▌ ─── Delete Fix · 빌드 실패 자동 진단 (exit 255) ───
▌ ─── Delete Fix · 프로젝트 설치 스크립트 (profile 우회) ───
''';
    expect(failureLogLooksLikeProjectInstallScriptEarlyFail(log), isTrue);
    expect(
      failureLogLooksLikeProjectInstallScriptEarlyFail('''
▶ Delete Fix · 프로젝트 설치 스크립트 (tool/install_iphone.sh)
flutter pub get
flutter build ios --profile
'''),
      isFalse,
    );
  });

  test(
    'dirty release source guard is reported separately from install failure',
    () {
      const String log = '''
▶ Delete Fix · 프로젝트 설치 스크립트 (tool/install_iphone.sh)
Release source must be committed; untracked/modified source found:
M lib/example.dart
''';
      expect(
        failureLogLooksLikeProjectInstallBlockedByDirtySource(log),
        isTrue,
      );
      expect(failureLogLooksLikeProjectInstallScriptEarlyFail(log), isFalse);
      expect(
        failureLogLooksLikeProjectInstallBlockedByDirtySource('''
▶ Delete Fix · 프로젝트 설치 스크립트 (tool/install_iphone.sh)
flutter build ios --profile
'''),
        isFalse,
      );
    },
  );
}
