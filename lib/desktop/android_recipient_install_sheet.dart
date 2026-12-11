import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Explains how the **recipient** installs an APK received via KakaoTalk.
Future<void> showAndroidRecipientInstallSheet(BuildContext context) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (BuildContext ctx) {
      return SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            8,
            20,
            20 + MediaQuery.paddingOf(ctx).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                'Android — 카톡으로 받은 APK 설치',
                style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
              ),
              const SizedBox(height: 12),
              _Step(
                n: 1,
                title: '카카오톡에서 파일 받기',
                body: '채팅에 온 APK(또는 「파일」)를 탭해 **다운로드**합니다.',
              ),
              _Step(
                n: 2,
                title: '「출처를 알 수 없는 앱」허용',
                body: '설정 → 보안(또는 앱) → **출처를 알 수 없는 앱 설치** → '
                    '**카카오톡**을 켭니다. (기기마다 메뉴 이름이 조금 다릅니다.)',
              ),
              _Step(
                n: 3,
                title: '설치 실행',
                body: '다운로드 알림을 탭하거나, 카톡에서 다시 APK를 눌러 '
                    '**설치** → **열기**로 앱을 켭니다.',
              ),
              const SizedBox(height: 8),
              Text(
                'Play 스토어 심사 없이 테스트·친구 배포용입니다. '
                '상용 배포는 Play Console(앱 번들)을 쓰는 편이 안전합니다.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: Colors.grey.shade700,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () async {
                  await Clipboard.setData(
                    const ClipboardData(
                      text:
                          '[Android APK 설치]\n'
                          '1) 카톡에서 APK 다운로드\n'
                          '2) 설정 → 보안 → 출처를 알 수 없는 앱 → 카카오톡 허용\n'
                          '3) 다운로드 완료 후 설치',
                    ),
                  );
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(
                        content: Text('설치 안내를 클립보드에 복사했어요'),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.copy_rounded),
                label: const Text('안내 문구 복사 (카톡에 붙여넣기)'),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _Step extends StatelessWidget {
  const _Step({
    required this.n,
    required this.title,
    required this.body,
  });

  final int n;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          CircleAvatar(
            radius: 14,
            backgroundColor: Colors.green.shade100,
            child: Text(
              '$n',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: Colors.green.shade900,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    color: Colors.grey.shade800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
