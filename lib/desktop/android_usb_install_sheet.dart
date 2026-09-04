import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Explains Samsung/Android installation paths over USB-C.
Future<void> showAndroidUsbInstallSheet(BuildContext context) async {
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
                  'Android — USB-C로 삼성폰에 설치',
                  style: Theme.of(
                    ctx,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                Text(
                  '가능합니다. Delete Fix에서 APK를 만든 뒤, USB-C로 폰에 복사해 '
                  '설치하거나 개발자 옵션을 켜고 `adb install`로 바로 넣을 수 있어요.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: Colors.grey.shade800,
                  ),
                ),
                const SizedBox(height: 12),
                _SectionTitle(
                  icon: Icons.folder_copy_rounded,
                  title: '방법 A · 파일 복사 후 설치',
                ),
                _Step(
                  n: 1,
                  title: 'APK 만들기',
                  body:
                      'Android 탭 → 프로젝트 카드 → **보내기**. '
                      '완료되면 Finder에서 `앱_상위폴더_고유번호_카톡용.apk`가 열립니다.',
                ),
                _Step(
                  n: 2,
                  title: '삼성폰을 USB-C로 연결',
                  body:
                      '폰 알림에서 USB 옵션을 열고 **파일 전송 / Android Auto** '
                      '또는 **파일 전송**을 선택합니다. Mac에서 폰 파일이 안 보이면 '
                      'Samsung Smart Switch, Android File Transfer, OpenMTP 같은 '
                      'MTP 파일 전송 앱을 사용하세요.',
                ),
                _Step(
                  n: 3,
                  title: 'Download 폴더로 복사',
                  body:
                      'APK 파일을 폰의 **Download** 폴더로 복사합니다. '
                      '그다음 삼성폰 **내 파일 → 다운로드**에서 APK를 누릅니다.',
                ),
                _Step(
                  n: 4,
                  title: '알 수 없는 앱 설치 허용',
                  body:
                      '안내가 뜨면 **내 파일** 앱에 대해 설치 허용을 켜고 설치합니다. '
                      '설치가 끝나면 보안을 위해 이 허용은 다시 꺼두는 편이 좋아요.',
                ),
                const SizedBox(height: 8),
                _SectionTitle(
                  icon: Icons.adb_rounded,
                  title: '방법 B · 개발자용 adb 설치',
                ),
                _Step(
                  n: 1,
                  title: '폰 준비',
                  body:
                      '삼성폰에서 개발자 옵션 → **USB 디버깅**을 켠 뒤, '
                      'USB 연결 시 이 Mac을 신뢰/허용합니다.',
                ),
                _Step(
                  n: 2,
                  title: 'Delete Fix에서 바로 설치',
                  body:
                      'Android 탭에서 연결 상태가 잡히면 프로젝트 카드의 '
                      '**내 기기** 버튼을 누르세요. Delete Fix가 Terminal에서 '
                      '빌드 후 `adb install`까지 실행합니다.',
                ),
                _Step(
                  n: 3,
                  title: '수동 명령',
                  body:
                      '터미널로 확인할 때는 `adb devices`에서 `device`로 보여야 합니다. '
                      '그다음 `adb install -r 앱.apk`로 설치할 수 있어요.',
                ),
                const SizedBox(height: 8),
                Text(
                  'APK는 믿을 수 있는 프로젝트에서 만든 파일만 설치하세요. '
                  'Play Store 배포용은 APK가 아니라 AAB를 만드는 흐름을 사용합니다.',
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
                            '[USB-C로 삼성폰에 APK 설치]\n'
                            '1) Delete Fix Android 탭에서 APK 만들기\n'
                            '2) 삼성폰 USB 옵션을 파일 전송으로 변경\n'
                            '3) APK를 Download 폴더로 복사\n'
                            '4) 내 파일 → 다운로드 → APK 탭 → 알 수 없는 앱 설치 허용 후 설치\n\n'
                            '[개발자용]\n'
                            'USB 디버깅 ON → adb devices 확인 → adb install -r 앱.apk',
                      ),
                    );
                    if (ctx.mounted) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(content: Text('USB 설치 안내를 클립보드에 복사했어요')),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('USB 설치 안내 복사'),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, top: 2),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 18, color: Colors.green.shade800),
          const SizedBox(width: 8),
          Text(
            title,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: Colors.green.shade900,
            ),
          ),
        ],
      ),
    );
  }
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
