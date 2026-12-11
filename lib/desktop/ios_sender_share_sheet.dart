import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'testflight_archive_preflight.dart';

/// How to get a build to **someone else's iPhone** (not the same as Android APK).
Future<void> showIosSenderShareSheet(
  BuildContext context, {
  required String projectPath,
  required List<String> bundleIds,
}) async {
  final List<String> bundleChoices = testFlightBundleIdsForSelection(bundleIds);
  String? selectedBundleId = bundleChoices.length == 1
      ? bundleChoices.single
      : null;
  if (bundleChoices.length > 1) {
    selectedBundleId = await showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) => SimpleDialog(
        title: const Text('TestFlight 대상 앱 선택'),
        children: <Widget>[
          for (final String id in bundleChoices)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop(id),
              child: Text(id),
            ),
        ],
      ),
    );
    if (!context.mounted || selectedBundleId == null) return;
  }
  final List<String> selectedBundleIds = testFlightBundleIdsForSelection(
    bundleChoices,
    selectedBundleId: selectedBundleId,
  );
  final String? expectedBundleId = selectedBundleIds.length == 1
      ? selectedBundleIds.single
      : null;
  final Future<TestFlightArchivePreflight> archiveCheck =
      inspectTestFlightArchive(
        projectPath: projectPath,
        expectedBundleId: expectedBundleId,
      );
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
                  style: Theme.of(
                    ctx,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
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
                  body:
                      '아래 사전 점검으로 이 프로젝트의 기존 서명 아카이브를 먼저 확인해요. '
                      '조건이 맞는 빌드가 있으면 재사용하고, 없을 때만 이 앱을 빌드합니다. '
                      '그다음 App Store Connect 처리 상태와 테스터 링크를 확인해요.',
                ),
                const SizedBox(height: 8),
                FutureBuilder<TestFlightArchivePreflight>(
                  future: archiveCheck,
                  builder:
                      (
                        BuildContext context,
                        AsyncSnapshot<TestFlightArchivePreflight> snapshot,
                      ) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const LinearProgressIndicator();
                        }
                        final TestFlightArchivePreflight? result =
                            snapshot.data;
                        final String status = switch (result?.state) {
                          TestFlightArchiveState.signedCandidate =>
                            '서명·Bundle ID가 맞는 아카이브 후보가 있습니다. 소스 출처와 App Store Connect 상태를 확인한 뒤 재사용하세요.',
                          TestFlightArchiveState.missing =>
                            '기존 아카이브가 없습니다. TestFlight를 요청할 때 이 앱만 빌드하세요.',
                          TestFlightArchiveState.bundleIdRequired =>
                            'Bundle ID를 하나로 확정할 수 없습니다. 업로드 전에 정확한 앱을 선택하세요.',
                          TestFlightArchiveState.wrongBundle =>
                            '기존 아카이브의 Bundle ID가 선택한 앱과 다릅니다. 업로드하지 마세요.',
                          TestFlightArchiveState.unsupported =>
                            'TestFlight 아카이브 점검은 macOS에서만 실행할 수 있습니다.',
                          _ => '기존 아카이브를 검증하지 못했습니다. 다시 빌드하기 전에 오류 원인부터 확인하세요.',
                        };
                        final String details = result == null
                            ? ''
                            : '\n${result.bundleId ?? "Bundle ID 확인 안 됨"} '
                                  '${result.version ?? ""} '
                                  '${result.build == null ? "" : "+${result.build}"}'
                                  '${result.archivePath == null ? "" : "\n${result.archivePath}"}';
                        final String target = expectedBundleId ?? '확인 필요';
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.indigo.shade50,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$status\n대상 Bundle ID: $target$details',
                            style: const TextStyle(fontSize: 12, height: 1.4),
                          ),
                        );
                      },
                ),
                const SizedBox(height: 8),
                _Step(
                  n: 2,
                  title: 'Ad Hoc / 개발 기기 등록',
                  body:
                      '상대 iPhone UDID를 개발자 포털에 등록하고, '
                      '해당 기기용으로 서명된 **.ipa** 를 전달합니다. '
                      'VPN·Network Extension 앱은 프로비저닝이 더 까다롭습니다.',
                ),
                _Step(
                  n: 3,
                  title: '내 Mac + USB (옆에 있을 때)',
                  body:
                      'Delete Fix **내 기기** → Terminal/iPhone 탭 **재설치**로 '
                      '직접 빌드·설치하는 편이 빠릅니다. (7일 개발 서명 제한 있음)',
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () async {
                    final TestFlightArchivePreflight archive =
                        await archiveCheck;
                    await Clipboard.setData(
                      ClipboardData(
                        text: testFlightAiHandoff(
                          projectPath: projectPath,
                          bundleIds: selectedBundleIds,
                          archive: archive,
                        ),
                      ),
                    );
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(
                          behavior: SnackBarBehavior.floating,
                          content: Text('▌ 이 앱 전용 TestFlight 점검 요청을 복사했어요.'),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.content_copy_rounded),
                  label: const Text('AI에 이 앱만 사전 점검 요청 복사'),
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
