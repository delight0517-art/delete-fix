import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Future<void> showAndroidPlayStoreSheet(BuildContext context) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (BuildContext ctx) => const _AndroidPlayStoreBody(),
  );
}

class _AndroidPlayStoreBody extends StatelessWidget {
  const _AndroidPlayStoreBody();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          8,
          20,
          20 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Play Store · AAB 업로드',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
            ),
            const SizedBox(height: 10),
            Text(
              'Google Play에는 보통 `.apk` 대신 **Android App Bundle (`.aab`)** 을 올려요.\n\n'
              '1. Delete Fix Android 탭 → **Play Store AAB 만들기**\n'
              '2. 저장 경로 확인 (기본: 바탕화면 폴더, 로컬 경로 변경 가능)\n'
              '3. 빌드 완료 후 Finder에서 `.aab` 확인\n'
              '4. [Play Console](https://play.google.com/console) → 앱 → '
              '프로덕션(또는 내부 테스트) → **새 버전 만들기** → AAB 업로드\n\n'
              '카카오톡으로 친구에게 보낼 때는 **APK (1단계)** 를 쓰세요. '
              'AAB는 Play가 기기별 APK를 만들어 주는 **스토어 전용** 포맷이에요.',
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: Colors.grey.shade800,
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(
                  const ClipboardData(
                    text: 'flutter build appbundle --release',
                  ),
                );
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    behavior: SnackBarBehavior.floating,
                    content: Text('flutter build appbundle --release 복사됨'),
                  ),
                );
              },
              icon: const Icon(Icons.content_copy_rounded),
              label: const Text('수동 명령 복사 (참고용)'),
            ),
          ],
        ),
      ),
    );
  }
}
