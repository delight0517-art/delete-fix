String cleanLegacyChatResponse(String text) => text
    .replaceAll('\n\n— ChatGPT 플랜으로 사용', '')
    .replaceFirst(
      RegExp(
        r'\n\n──\n\[Delete Fix AI 응답 종료 · 앱 빌드: [^\]]+\]\n현재 창 상단의 버전 표시와 같으면 이 답을 받은 앱이 최신입니다\.$',
      ),
      '',
    )
    .trimRight();
