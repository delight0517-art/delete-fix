import 'package:app_delete_assistant/ai/chat_response_display.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'removes the old model and build footer from saved assistant replies',
    () {
      expect(
        cleanLegacyChatResponse(
          'Answer\n\n— ChatGPT 플랜으로 사용\n\n──\n'
          '[Delete Fix AI 응답 종료 · 앱 빌드: 1.2.0+123]\n'
          '현재 창 상단의 버전 표시와 같으면 이 답을 받은 앱이 최신입니다.',
        ),
        'Answer',
      );
    },
  );
}
