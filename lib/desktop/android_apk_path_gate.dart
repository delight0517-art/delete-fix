import 'package:flutter/material.dart';

import 'android_export_prefs.dart';
import 'build_artifact_paths.dart';
import 'build_output_info_sheet.dart';

/// User must confirm **where the KakaoTalk APK will land** before Terminal opens.
class AndroidApkPathGateResult {
  const AndroidApkPathGateResult({required this.confirmed, this.exportApkPath});

  final bool confirmed;
  final String? exportApkPath;
}

abstract final class AndroidApkPathGate {
  AndroidApkPathGate._();

  static Future<String> defaultExportApkPath(String projectRoot) async {
    await AndroidExportPrefs.instance.load();
    final String? last = AndroidExportPrefs.instance.lastExportPathFor(
      projectRoot,
    );
    final String defaultPath =
        await BuildArtifactPaths.androidKakaoExportApkPath(projectRoot);
    if (last != null &&
        last.trim().isNotEmpty &&
        last.trim().endsWith('.apk') &&
        !_looksLikeLegacyDuplicateName(last.trim(), projectRoot)) {
      return last.trim();
    }
    return defaultPath;
  }

  static Future<AndroidApkPathGateResult> confirmExportPath({
    required BuildContext context,
    required String projectRoot,
    String? initialPath,
  }) async {
    final String defaultPath =
        initialPath ?? await defaultExportApkPath(projectRoot);
    final String exportDir =
        await BuildArtifactPaths.androidKakaoExportDirectory();

    if (!context.mounted) {
      return const AndroidApkPathGateResult(confirmed: false);
    }

    final String? picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (BuildContext ctx) {
        return _AndroidApkPathGateSheet(
          projectFolder: projectRoot.split('/').last,
          exportDir: exportDir,
          initialFullPath: defaultPath,
        );
      },
    );

    if (picked == null || picked.trim().isEmpty) {
      return const AndroidApkPathGateResult(confirmed: false);
    }
    return AndroidApkPathGateResult(
      confirmed: true,
      exportApkPath: picked.trim(),
    );
  }
}

bool _looksLikeLegacyDuplicateName(String path, String projectRoot) {
  final String leaf = projectRoot.replaceAll('\\', '/').split('/').last;
  final String file = path.replaceAll('\\', '/').split('/').last;
  return file == '${leaf}_카톡용.apk' || file == '${leaf}_playstore.aab';
}

class _AndroidApkPathGateSheet extends StatefulWidget {
  const _AndroidApkPathGateSheet({
    required this.projectFolder,
    required this.exportDir,
    required this.initialFullPath,
  });

  final String projectFolder;
  final String exportDir;
  final String initialFullPath;

  @override
  State<_AndroidApkPathGateSheet> createState() =>
      _AndroidApkPathGateSheetState();
}

class _AndroidApkPathGateSheetState extends State<_AndroidApkPathGateSheet> {
  late final TextEditingController _path = TextEditingController(
    text: widget.initialFullPath,
  );

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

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
              'APK 저장 경로',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              '「${widget.projectFolder}」 — 카카오톡으로 보낼 APK 파일 위치를 '
              '먼저 정한 뒤 **Terminal**에서 빌드합니다.',
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: Colors.grey.shade700,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '기본 폴더: ${widget.exportDir}',
              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _path,
              decoration: const InputDecoration(
                labelText: '전체 APK 경로 (.apk)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              style: const TextStyle(fontFamily: 'Menlo', fontSize: 11),
              maxLines: 2,
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  Navigator.pop(context);
                  await showBuildOutputInfoSheet(context);
                },
                icon: const Icon(Icons.folder_special_rounded, size: 18),
                label: const Text('출력 폴더 변경…'),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () {
                final String v = _path.text.trim();
                if (!v.endsWith('.apk')) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      behavior: SnackBarBehavior.floating,
                      content: Text('경로는 `.apk` 로 끝나야 해요.'),
                    ),
                  );
                  return;
                }
                Navigator.pop(context, v);
              },
              icon: const Icon(Icons.terminal_rounded),
              label: const Text(
                '확인 → Terminal에서 APK 빌드',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('취소'),
            ),
          ],
        ),
      ),
    );
  }
}
