import 'package:app_delete_assistant/desktop/jobs.dart';
import 'package:app_delete_assistant/desktop/only_chat_failure_diagnostic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AI repair can fix evidence-backed project signing configuration', () {
    final Job job = Job(
      id: 'repair-signing-test',
      title: 'Detox automatic update failed',
      subtitle: 'Xcode signing failed',
    )..appendLine(
        'Signing for "IslePomodoroWidget" requires a development team.',
      );

    final String prompt = OnlyChatFailureDiagnostic.buildRepairPrompt(job);

    expect(prompt, contains('Only Chat이 이 복구의 중심입니다'));
    expect(prompt, contains('project.pbxproj'));
    expect(prompt, contains('유일한 유효 DEVELOPMENT_TEAM'));
    expect(prompt, contains('인증서, 프로비저닝 자격 증명'));
    expect(prompt, isNot(contains('서명 설정 변경은 실행하지 마세요')));
  });
}
