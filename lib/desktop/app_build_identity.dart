import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Single place for **app name + version + build number** so the UI, error
/// logs, failure records, job drawer lines, and AI chat share one stamp.
class AppBuildIdentity {
  AppBuildIdentity._();
  static final AppBuildIdentity instance = AppBuildIdentity._();

  /// Relative path from repo root (also used in Cursor agent closing lines).
  static const String rebuildScriptRelative = 'scripts/build_release.sh';

  PackageInfo? _p;

  bool get isLoaded => _p != null;

  Future<void> ensureLoaded() async {
    _p ??= await PackageInfo.fromPlatform();
  }

  String get appName => _p?.appName ?? 'Delete Fix';

  String get bundleIdentifier => _p?.packageName ?? 'dev.rogan.deletefix';

  String get version => _p?.version ?? '?';

  String get buildNumber => _p?.buildNumber ?? '?';

  String get versionPlusBuild => '$version+$buildNumber';

  String get uiStamp => '$appName · $versionPlusBuild';

  String get logStamp => 'app=$appName version=$versionPlusBuild';

  String get failureBanner => '[$appName] build=$versionPlusBuild';

  String get chatTurnFooter =>
      '\n\n──\n'
      '[Delete Fix AI 응답 종료 · 앱 빌드: $versionPlusBuild]\n'
      '현재 창 상단의 버전 표시와 같으면 이 답을 받은 앱이 최신입니다.';

  String get chatErrorStamp => '[앱 빌드: $versionPlusBuild]';

  String _formatLogTime(DateTime t) {
    String two(int n) => n < 10 ? '0$n' : '$n';
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  /// Prefix for in-app **job drawer** lines (not raw child stdout).
  String stampJobLogLine(String line) {
    if (!isLoaded || line.trim().isEmpty) return line;
    if (line.contains(versionPlusBuild) &&
        RegExp(r'^\[\d{4}-\d{2}-\d{2}').hasMatch(line.trimLeft())) {
      return line;
    }
    final String ts = _formatLogTime(DateTime.now());
    return '[$ts · $uiStamp] $line';
  }

  /// Cursor / human agent should end substantive replies with this line.
  String cursorAgentClosingLine() =>
      '— Cursor agent · compare with Delete Fix corner badge / footer: '
      '$versionPlusBuild · rebuild: `./$rebuildScriptRelative` '
      '(또는 앱 더보기 → Delete Fix 자체 최신 빌드)';

  Future<void> copyVersionToClipboard(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: versionPlusBuild));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('복사됨: $versionPlusBuild'),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> copyFullStampToClipboard(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: uiStamp));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('복사됨: $uiStamp'),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

/// Thin strip under an [AppBar] — tap opens about / copy (see [onTap]).
class AppBuildIdentityFooter extends StatelessWidget {
  const AppBuildIdentityFooter({
    super.key,
    this.onTap,
    this.onLongPress,
    this.dense = false,
  });

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final AppBuildIdentity i = AppBuildIdentity.instance;
    if (!i.isLoaded) {
      return const SizedBox.shrink();
    }
    final Color fc =
        Theme.of(context).appBarTheme.foregroundColor ??
        Theme.of(context).colorScheme.onPrimary;

    final Widget text = Text(
      dense
          ? '${i.uiStamp}  ·  탭: 복사'
          : '${i.uiStamp}  ·  스크린샷·AI 비교용 · 탭하여 버전 복사',
      maxLines: dense ? 1 : 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: dense ? 10.5 : 10,
        height: 1.25,
        fontWeight: FontWeight.w600,
        fontFamily: 'Menlo',
        color: fc.withValues(alpha: 0.95),
      ),
    );

    final Widget bar = Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      color: fc.withValues(alpha: 0.12),
      child: text,
    );

    void onFooterTap() {
      if (onTap != null) {
        onTap!();
        return;
      }
      i.copyVersionToClipboard(context);
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(onTap: onFooterTap, onLongPress: onLongPress, child: bar),
    );
  }
}

/// Always-visible **bottom-right** badge (screenshots + quick version copy).
class AppBuildIdentityCornerBadge extends StatelessWidget {
  const AppBuildIdentityCornerBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final AppBuildIdentity i = AppBuildIdentity.instance;
    if (!i.isLoaded) return const SizedBox.shrink();

    return Material(
      elevation: 4,
      borderRadius: BorderRadius.circular(8),
      color: Colors.black.withValues(alpha: 0.72),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => i.copyVersionToClipboard(context),
        onLongPress: () => i.copyFullStampToClipboard(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.fingerprint_rounded,
                size: 14,
                color: Colors.white.withValues(alpha: 0.9),
              ),
              const SizedBox(width: 6),
              Text(
                i.uiStamp,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  fontFamily: 'Menlo',
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Wraps the whole app so the corner badge stays above every route.
class AppBuildIdentityOverlay extends StatelessWidget {
  const AppBuildIdentityOverlay({
    super.key,
    required this.child,
    this.showCornerBadge = true,
  });

  final Widget child;
  final bool showCornerBadge;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        child,
        if (showCornerBadge)
          const Positioned(
            right: 10,
            bottom: 10,
            child: SafeArea(
              minimum: EdgeInsets.only(right: 4, bottom: 4),
              child: AppBuildIdentityCornerBadge(),
            ),
          ),
      ],
    );
  }
}
