import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// How to get a build to **someone else's iPhone** (not the same as Android APK).
Future<void> showIosSenderShareSheet(BuildContext context) async {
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
                  'iPhone — 상대에게 보내기',
                  style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Android처럼 **APK 파일 하나**를 카톡으로 보내는 방식은 iOS에 없어요. '
                  'Apple이 서명·기기 등록을 강제하기 때문입니다.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: Colors.grey.shade800,
                  ),
                ),
                const SizedBox(height: 12),
                _Step(
                  n: 1,
                  title: 'TestFlight (가장 흔함)',
                  body: 'App Store Connect → TestFlight → 내부/외부 테스터 이메일 초대. '
                      '상대는 **TestFlight 앱**에서 설치합니다. '
                      '연 \$99 Developer Program 이 필요합니다.',
                ),
                _Step(
                  n: 2,
                  title: 'Ad Hoc / 개발 기기 등록',
                  body: '상대 iPhone UDID를 개발자 포털에 등록하고, '
                      '해당 기기용으로 서명된 **.ipa** 를 전달합니다. '
                      'VPN·Network Extension 앱은 프로비저닝이 더 까다롭습니다.',
                ),
                _Step(
                  n: 3,
                  title: '내 Mac + USB (옆에 있을 때)',
                  body: 'Delete Fix **내 기기** → Terminal/iPhone 탭 **재설치**로 '
                      '직접 빌드·설치하는 편이 빠릅니다. (7일 개발 서명 제한 있음)',
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(
                      const ClipboardData(
                        text: 'iOS 테스트 앱은 TestFlight 초대 링크로 설치해 주세요. '
                            '(APK처럼 파일만 보내는 방식은 iOS에서 불가)',
                      ),
                    );
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(
                          behavior: SnackBarBehavior.floating,
                          content: Text('▌ TestFlight 안내 문구를 복사했어요.'),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.content_copy_rounded),
                  label: const Text('상대에게 보낼 안내 문구 복사'),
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
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          CircleAvatar(
            radius: 12,
            backgroundColor: Colors.grey.shade300,
            child: Text(
              '$n',
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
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
                    fontSize: 12,
                    height: 1.4,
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
