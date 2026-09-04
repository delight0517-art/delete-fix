import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'drop_kind_tiles.dart';

/// First-run interactive overlay. Explains the 3 actions in one screen.
class OnboardingOverlay extends StatelessWidget {
  const OnboardingOverlay({super.key, required this.onClose});
  final VoidCallback onClose;

  static const String _prefsKey = 'has_seen_onboarding_v1';

  static Future<bool> shouldShow() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefsKey) != true;
  }

  static Future<void> markSeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsKey, true);
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.55),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Container(
            margin: const EdgeInsets.all(24),
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
            ),
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.lightBlue.shade50,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(Icons.bolt_rounded,
                          color: Colors.lightBlue.shade700, size: 28),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Delete Fix가 하는 일',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: onClose,
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '폰에 연결된 iPhone에 대고 3가지 액션만 합니다.',
                  style: TextStyle(
                    fontSize: 15,
                    color: Colors.grey.shade700,
                  ),
                ),
                const SizedBox(height: 24),
                _Step(
                  number: '1',
                  color: Colors.lightBlue.shade600,
                  icon: Icons.cloud_upload_rounded,
                  title: '드롭 → 설치 · 실행',
                  leadingVisual: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: DropKindTiles(
                      compact: true,
                      showCaption: false,
                    ),
                  ),
                  body:
                      '위 세 칸은 창 맨 위로 끌어요. 주황색 안내처럼 작은 실행 파일은 아래 「앱 이름」 줄 위로만 놓아요. 그 줄에 「실행」이 생겨요.',
                ),
                const SizedBox(height: 14),
                _Step(
                  number: '2',
                  color: Colors.lightBlue.shade600,
                  icon: Icons.refresh_rounded,
                  title: '재설치 → 다시 빌드 후 깔기',
                  body:
                      '파란 「재설치」를 누르면 맥에서 다시 만들어서 폰에 깔아요. 어떤 폴더인지 버튼 바로 아래에 글씨로 보여줘요.',
                ),
                const SizedBox(height: 14),
                _Step(
                  number: '3',
                  color: Colors.red.shade600,
                  icon: Icons.delete_outline_rounded,
                  title: '삭제 → 폰에서 지우기',
                  body:
                      '빨간 「삭제」는 폰에서 그 앱을 지워요. 홈 화면에서 안 지워질 때도 여기서 지울 수 있어요.',
                ),
                const SizedBox(height: 22),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.lightBlue.shade50,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.tips_and_updates_rounded,
                          color: Colors.lightBlue.shade700),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '어려운 메뉴(충돌 기록, 폰 안 파일)는 각 줄의 … 에만 넣어 두었어요.',
                          style: TextStyle(
                            fontSize: 13,
                            color: Colors.lightBlue.shade900,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                FilledButton.icon(
                  onPressed: onClose,
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('이해했어요'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    backgroundColor: Colors.lightBlue.shade600,
                    foregroundColor: Colors.white,
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.color,
    required this.icon,
    required this.title,
    required this.body,
    this.leadingVisual,
  });
  final String number;
  final Color color;
  final IconData icon;
  final String title;
  final String body;
  final Widget? leadingVisual;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: Text(
            number,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(icon, color: color, size: 20),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              if (leadingVisual != null) ...<Widget>[
                leadingVisual!,
                const SizedBox(height: 8),
              ],
              Text(
                body,
                style: const TextStyle(fontSize: 14, height: 1.4),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
