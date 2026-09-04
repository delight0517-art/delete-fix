import 'package:flutter/material.dart';

import 'android_export_prefs.dart';
import 'build_artifact_paths.dart';
import 'build_output_info_sheet.dart';

/// Optional locale tag for export filename + `--dart-define`.
class AndroidAabLocaleTag {
  const AndroidAabLocaleTag({required this.code, required this.labelKo});

  final String? code;
  final String labelKo;

  static const AndroidAabLocaleTag defaultLocale = AndroidAabLocaleTag(
    code: null,
    labelKo: '기본 (로케일 태그 없음)',
  );

  static const List<AndroidAabLocaleTag> presets = <AndroidAabLocaleTag>[
    defaultLocale,
    AndroidAabLocaleTag(code: 'ko', labelKo: '한국어 (ko)'),
    AndroidAabLocaleTag(code: 'en', labelKo: 'English (en)'),
    AndroidAabLocaleTag(code: 'ja', labelKo: '日本語 (ja)'),
    AndroidAabLocaleTag(code: 'zh', labelKo: '中文 (zh)'),
  ];

  List<String> get dartDefineArgs {
    if (code == null || code!.isEmpty) return const <String>[];
    return <String>['--dart-define=APP_LOCALE=$code'];
  }

  String filenameSuffix(String projectStem) {
    if (code == null || code!.isEmpty) {
      return '${projectStem}_playstore.aab';
    }
    return '${projectStem}_playstore_$code.aab';
  }
}

class AndroidAabPathGateResult {
  AndroidAabPathGateResult({
    required this.confirmed,
    this.exportAabPath,
    AndroidAabLocaleTag? localeTag,
    this.extraFlutterArgs = const <String>[],
  }) : localeTag = localeTag ?? AndroidAabLocaleTag.defaultLocale;

  final bool confirmed;
  final String? exportAabPath;
  final AndroidAabLocaleTag localeTag;
  final List<String> extraFlutterArgs;
}

abstract final class AndroidAabPathGate {
  AndroidAabPathGate._();

  static Future<String> defaultExportAabPath(
    String projectRoot, {
    AndroidAabLocaleTag locale = AndroidAabLocaleTag.defaultLocale,
  }) async {
    await AndroidExportPrefs.instance.load();
    final String? last = AndroidExportPrefs.instance.lastAabExportPathFor(
      projectRoot,
    );
    final String defaultPath =
        await BuildArtifactPaths.androidPlayStoreExportAabPath(
          projectRoot,
          localeCode: locale.code,
        );
    if (last != null &&
        last.trim().isNotEmpty &&
        last.trim().endsWith('.aab') &&
        !_looksLikeLegacyDuplicateName(last.trim(), projectRoot)) {
      return last.trim();
    }
    return defaultPath;
  }

  static Future<AndroidAabPathGateResult> confirmExportPath({
    required BuildContext context,
    required String projectRoot,
    String? initialPath,
    AndroidAabLocaleTag initialLocale = AndroidAabLocaleTag.defaultLocale,
  }) async {
    final String defaultPath =
        initialPath ??
        await defaultExportAabPath(projectRoot, locale: initialLocale);
    final String exportDir =
        await BuildArtifactPaths.androidPlayStoreExportDirectory();

    if (!context.mounted) {
      return AndroidAabPathGateResult(confirmed: false);
    }

    final _AndroidAabPathGateSheetResult? picked =
        await showModalBottomSheet<_AndroidAabPathGateSheetResult>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (BuildContext ctx) {
            return _AndroidAabPathGateSheet(
              projectFolder: projectRoot.split('/').last,
              projectStem: BuildArtifactPaths.androidExportFileStem(
                projectRoot,
              ),
              exportDir: exportDir,
              initialFullPath: defaultPath,
              initialLocale: initialLocale,
            );
          },
        );

    if (picked == null || picked.path.trim().isEmpty) {
      return AndroidAabPathGateResult(confirmed: false);
    }
    return AndroidAabPathGateResult(
      confirmed: true,
      exportAabPath: picked.path.trim(),
      localeTag: picked.locale,
      extraFlutterArgs: picked.locale.dartDefineArgs,
    );
  }
}

bool _looksLikeLegacyDuplicateName(String path, String projectRoot) {
  final String leaf = projectRoot.replaceAll('\\', '/').split('/').last;
  final String file = path.replaceAll('\\', '/').split('/').last;
  return file == '${leaf}_playstore.aab' ||
      RegExp(
        '^${RegExp.escape(leaf)}_playstore_[a-z]{2}\\.aab\$',
      ).hasMatch(file);
}

class _AndroidAabPathGateSheetResult {
  const _AndroidAabPathGateSheetResult({
    required this.path,
    required this.locale,
  });

  final String path;
  final AndroidAabLocaleTag locale;
}

class _AndroidAabPathGateSheet extends StatefulWidget {
  const _AndroidAabPathGateSheet({
    required this.projectFolder,
    required this.projectStem,
    required this.exportDir,
    required this.initialFullPath,
    required this.initialLocale,
  });

  final String projectFolder;
  final String projectStem;
  final String exportDir;
  final String initialFullPath;
  final AndroidAabLocaleTag initialLocale;

  @override
  State<_AndroidAabPathGateSheet> createState() =>
      _AndroidAabPathGateSheetState();
}

class _AndroidAabPathGateSheetState extends State<_AndroidAabPathGateSheet> {
  late final TextEditingController _path = TextEditingController(
    text: widget.initialFullPath,
  );
  late AndroidAabLocaleTag _locale = widget.initialLocale;

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  void _applyLocaleToFilename() {
    final String dir = widget.exportDir;
    _path.text = '$dir/${_locale.filenameSuffix(widget.projectStem)}';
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
              '2단계 · Play Store AAB 저장',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              '「${widget.projectFolder}」 — Google Play Console에 올릴 '
              '`.aab` 파일 위치를 정합니다. APK 보내기 파일이 아니라 '
              'Play 업로드 전용 AAB입니다.',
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
            DropdownButtonFormField<AndroidAabLocaleTag>(
              value: _locale,
              decoration: const InputDecoration(
                labelText: '로케일 태그 (파일명 + dart-define)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: AndroidAabLocaleTag.presets
                  .map(
                    (AndroidAabLocaleTag t) =>
                        DropdownMenuItem<AndroidAabLocaleTag>(
                          value: t,
                          child: Text(
                            t.labelKo,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                  )
                  .toList(),
              onChanged: (AndroidAabLocaleTag? v) {
                if (v == null) return;
                setState(() {
                  _locale = v;
                  _applyLocaleToFilename();
                });
              },
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _path,
              decoration: const InputDecoration(
                labelText: '전체 AAB 경로 (.aab)',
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
                label: const Text('로컬 저장 폴더 변경…'),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () {
                final String v = _path.text.trim();
                if (!v.endsWith('.aab')) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      behavior: SnackBarBehavior.floating,
                      content: Text('경로는 `.aab` 로 끝나야 해요.'),
                    ),
                  );
                  return;
                }
                Navigator.pop(
                  context,
                  _AndroidAabPathGateSheetResult(path: v, locale: _locale),
                );
              },
              icon: const Icon(Icons.store_rounded),
              label: const Text(
                '확인 → Play Store AAB 빌드',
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
