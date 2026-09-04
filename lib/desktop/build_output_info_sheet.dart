import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'build_artifact_paths.dart';
import 'build_output_prefs.dart';

Future<void> showBuildOutputInfoSheet(BuildContext context) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (BuildContext ctx) => const _BuildOutputInfoBody(),
  );
}

class _BuildOutputInfoBody extends StatefulWidget {
  const _BuildOutputInfoBody();

  @override
  State<_BuildOutputInfoBody> createState() => _BuildOutputInfoBodyState();
}

class _BuildOutputInfoBodyState extends State<_BuildOutputInfoBody> {
  final TextEditingController _androidDir = TextEditingController();
  final TextEditingController _androidAabDir = TextEditingController();
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final String? custom =
        await BuildOutputPrefs.getCustomAndroidExportDirectory();
    final String def = await BuildArtifactPaths.androidKakaoExportDirectory();
    _androidDir.text = custom ?? def;
    final String? aabCustom =
        await BuildOutputPrefs.getCustomAndroidAabExportDirectory();
    final String aabDef =
        await BuildArtifactPaths.androidPlayStoreExportDirectory();
    _androidAabDir.text = aabCustom ?? aabDef;
    if (mounted) setState(() => _loading = false);
  }

  @override
  void dispose() {
    _androidDir.dispose();
    _androidAabDir.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SafeArea(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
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
              '빌드 출력 · 정보 센터',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
            ),
            const SizedBox(height: 8),
            Text(
              'APK·Flutter build 폴더 위치를 한곳에서 확인·변경합니다. '
              '작업 서랍 로그에도 같은 경로가 표시됩니다.',
              style: TextStyle(fontSize: 13, color: Colors.grey.shade700, height: 1.35),
            ),
            const SizedBox(height: 16),
            Text(
              'Android 카톡용 APK (최종 복사본)',
              style: TextStyle(fontWeight: FontWeight.w700, color: Colors.grey.shade800),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _androidDir,
              decoration: const InputDecoration(
                isDense: true,
                hintText: '~/Desktop/Delete Fix Android (카톡용)',
                border: OutlineInputBorder(),
              ),
              style: const TextStyle(fontFamily: 'Menlo', fontSize: 12),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                FilledButton(
                  onPressed: () async {
                    final String path = _androidDir.text.trim();
                    await BuildOutputPrefs.setCustomAndroidExportDirectory(
                      path.isEmpty ? null : path,
                    );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        behavior: SnackBarBehavior.floating,
                        content: Text('Android APK 출력 폴더를 저장했어요.'),
                      ),
                    );
                  },
                  child: const Text('저장'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    await BuildOutputPrefs.setCustomAndroidExportDirectory(null);
                    final String def =
                        await BuildArtifactPaths.androidKakaoExportDirectory();
                    _androidDir.text = def;
                    if (mounted) setState(() {});
                  },
                  child: const Text('기본값'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    final String path = _androidDir.text.trim();
                    if (path.isEmpty) return;
                    final Directory d = Directory(path);
                    if (!await d.exists()) await d.create(recursive: true);
                    await Process.run('open', <String>[path]);
                  },
                  child: const Text('Finder에서 열기'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: _androidDir.text.trim()),
                    );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        behavior: SnackBarBehavior.floating,
                        content: Text('경로를 복사했어요.'),
                      ),
                    );
                  },
                  child: const Text('경로 복사'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'Play Store AAB (최종 복사본)',
              style: TextStyle(fontWeight: FontWeight.w700, color: Colors.grey.shade800),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _androidAabDir,
              decoration: const InputDecoration(
                isDense: true,
                hintText: '~/Desktop/Delete Fix Android (Play 스토어 AAB)',
                border: OutlineInputBorder(),
              ),
              style: const TextStyle(fontFamily: 'Menlo', fontSize: 12),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                FilledButton(
                  onPressed: () async {
                    final String path = _androidAabDir.text.trim();
                    await BuildOutputPrefs.setCustomAndroidAabExportDirectory(
                      path.isEmpty ? null : path,
                    );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        behavior: SnackBarBehavior.floating,
                        content: Text('Play Store AAB 저장 폴더를 저장했어요.'),
                      ),
                    );
                  },
                  child: const Text('저장'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    await BuildOutputPrefs.setCustomAndroidAabExportDirectory(null);
                    final String def =
                        await BuildArtifactPaths.androidPlayStoreExportDirectory();
                    _androidAabDir.text = def;
                    if (mounted) setState(() {});
                  },
                  child: const Text('기본값'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    final String path = _androidAabDir.text.trim();
                    if (path.isEmpty) return;
                    final Directory d = Directory(path);
                    if (!await d.exists()) await d.create(recursive: true);
                    await Process.run('open', <String>[path]);
                  },
                  child: const Text('Finder에서 열기'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              '프로젝트 안 (Flutter 기본)',
              style: TextStyle(fontWeight: FontWeight.w700, color: Colors.grey.shade800),
            ),
            const SizedBox(height: 6),
            _PathRow(
              label: 'Flutter build/',
              path: '<프로젝트>/build',
            ),
            _PathRow(
              label: 'Android Gradle',
              path: '<프로젝트>/build/app/outputs/',
            ),
            _PathRow(
              label: 'Play Store AAB',
              path: '<프로젝트>/build/app/outputs/bundle/release/app-release.aab',
            ),
            _PathRow(
              label: 'iOS .app',
              path: '<프로젝트>/build/ios/iphoneos/Runner.app',
            ),
            _PathRow(
              label: 'Delete Fix Terminal 캐시',
              path: BuildArtifactPaths.deleteFixCache,
            ),
          ],
        ),
      ),
    );
  }
}

class _PathRow extends StatelessWidget {
  const _PathRow({required this.label, required this.path});

  final String label;
  final String path;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
            ),
          ),
          Expanded(
            child: Text(
              path,
              style: const TextStyle(fontFamily: 'Menlo', fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}
