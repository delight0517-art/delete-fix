import 'package:app_delete_assistant/desktop/jobs.dart';
import 'package:app_delete_assistant/desktop/only_chat_failure_diagnostic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'AI repair chooses a minimal fix from project evidence across failures',
    () {
      final Job job =
          Job(
            id: 'repair-signing-test',
            title: 'Detox automatic update failed',
            subtitle: 'Xcode signing failed',
          )..appendLine(
            'Signing for "IslePomodoroWidget" requires a development team.',
          );

      final String prompt = OnlyChatFailureDiagnostic.buildRepairPrompt(job);

      expect(prompt, contains('Only Chat AI가 복구의 중심입니다'));
      expect(prompt, contains('프로젝트 파일을 근거로 원인을 직접 판단'));
      expect(prompt, contains('미리 정해진 오류별 처방을 그대로 적용하지 마세요'));
      expect(prompt, contains('규칙 기반 진단은 조사 시작점일 뿐'));
      expect(prompt, contains('원인이 입증된 파일만 최소 범위로 수정'));
      expect(prompt, contains('인증 자료, 계정 권한, 사용자 데이터는 만들거나 바꾸지 마세요'));
      expect(prompt, contains('edit_file이 modified=true'));
      expect(prompt, isNot(contains('Automatic signing으로 맞추세요')));
      expect(prompt, isNot(contains('유일한 유효 DEVELOPMENT_TEAM')));
    },
  );
}
