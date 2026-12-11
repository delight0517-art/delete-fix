import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'android_apk_export.dart';
import 'android_folder_actions.dart';
import 'android_recipient_install_sheet.dart';

/// How **you** (on Mac) build an APK and send it through KakaoTalk.
Future<void> showAndroidSenderShareSheet(BuildContext context) async {
  final String exportDir = await androidKakaoExportDirectory();
  if (!context.mounted) return;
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
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  'Android — 카톡으로 APK 보내기 (보내는 사람)',
                  style: Theme.of(
                    ctx,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                Text(
                  '받는 사람에게는 **APK 파일 하나**만내면 됩니다. '
                  'Play 스토어용 **AAB**는 친구 테스트에 쓰지 않아요.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: Colors.grey.shade800,
                  ),
                ),
                const SizedBox(height: 12),
                _Step(
                  n: 1,
                  title: 'Delete Fix에서 APK 만들기',
                  body:
                      'Android 탭 → 프로젝트 카드의 **카톡용 APK 만들기**. '
                      '끝나면 Finder가 **보낼 파일**을 자동으로 보여 줍니다.',
                ),
                _Step(
                  n: 2,
                  title: '보낼 파일 확인',
                  body:
                      '최종 파일은 보통 아래 폴더에 있어요.\n'
                      '$exportDir\n'
                      '이름 예: `isle_11Isle_SNS_contorl_a1b2c3d4_카톡용.apk` '
                      '(프로젝트 `build/` 안의 Gradle APK와는 별도 복사본입니다.)',
                ),
                _Step(
                  n: 3,
                  title: '카카오톡으로 전송',
                  body:
                      'Mac **카카오톡** 채팅창에 APK 파일을 **끌어다 놓기**하거나, '
                      '클립(📎) → **파일** → APK 선택. '
                      '용량이 크면 Wi‑Fi에서 보내는 편이 안전해요.',
                ),
                _Step(
                  n: 4,
                  title: '받는 사람 안내',
                  body:
                      '상대는 Android 폰에서 APK를 받아 **출처를 알 수 없는 앱**을 '
                      '허용한 뒤 설치합니다. 아래 버튼으로 안내 문구를 복사해 '
                      '같이 보내 주세요.',
                ),
                const SizedBox(height: 8),
                Text(
                  '정리: **APK만내면** 상대가 다운로드·설치할 수 있어요. '
                  '링크나 스토어 없이 테스트·친구 배포용입니다.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: Colors.grey.shade700,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () =>
                      unawaited(AndroidFolderActions.openKakaoExportFolder()),
                  icon: const Icon(Icons.folder_open_rounded),
                  label: const Text('보내기 폴더 열기 (Finder)'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(
                      const ClipboardData(
                        text:
                            '[Android 앱 테스트]\n'
                            '카톡으로 APK 파일을 보냈어요.\n'
                            '1) 파일 다운로드\n'
                            '2) 설정 → 보안 → 출처를 알 수 없는 앱 → 카카오톡 허용\n'
                            '3) 다운로드 후 설치',
                      ),
                    );
                    if (ctx.mounted) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(content: Text('보낼 때 붙일 안내 문구를 복사했어요')),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('카톡에 붙일 안내 복사'),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    unawaited(showAndroidRecipientInstallSheet(context));
                  },
                  icon: const Icon(Icons.phone_android_rounded),
                  label: const Text('받는 사람 설치 방법 (자세히)'),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _Step extends StatelessWidget {
  const _Step({required this.n, required this.title, required this.body});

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
