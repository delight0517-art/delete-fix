import 'dart:io';

import 'package:app_delete_assistant/desktop/latest_ios_retry_source.dart';
import 'package:app_delete_assistant/desktop/android_project.dart';
import 'package:app_delete_assistant/desktop/models.dart';
import 'package:app_delete_assistant/desktop/job_retry.dart';
import 'package:flutter_test/flutter_test.dart';

FlutterProject project(
  String path,
  DateTime markerModified, {
  String bundle = 'com.test.app',
  ProjectKind kind = ProjectKind.flutter,
  String? productName,
}) => FlutterProject(
  packageName: path,
  rootPath: path,
  iosBundleIds: <String>[bundle],
  macosBundleIds: const <String>[],
  recentMacAppPath: null,
  lastModified: markerModified,
  kind: kind,
  productName: productName,
);

Future<T> withSourceRoots<T>(Future<T> Function(Directory root) run) async {
  final Directory root = await Directory.systemTemp.createTemp(
    'deletefix-latest-source-',
  );
  try {
    return await run(root);
  } finally {
    if (await root.exists()) await root.delete(recursive: true);
  }
}

Future<void> writeSourceFile(
  String root,
  String relativePath,
  DateTime modified,
) async {
  final File file = File('$root/$relativePath');
  await file.parent.create(recursive: true);
  await file.writeAsString('// source fixture');
  await file.setLastModified(modified);
}

void main() {
  test('selects newest code even when its project marker is older', () async {
    await withSourceRoots((Directory root) async {
      final String oldRoot = '${root.path}/old-checkout';
      final String newRoot = '${root.path}/latest-checkout';
      await writeSourceFile(oldRoot, 'pubspec.yaml', DateTime(2026, 3));
      await writeSourceFile(oldRoot, 'lib/main.dart', DateTime(2026, 4));
      await writeSourceFile(newRoot, 'pubspec.yaml', DateTime(2026, 1));
      await writeSourceFile(newRoot, 'lib/main.dart', DateTime(2026, 5));

      final FlutterProject old = project(oldRoot, DateTime(2026, 3));
      final FlutterProject latest = project(newRoot, DateTime(2026, 1));
      expect(
        await latestIosRetrySource(<FlutterProject>[
          old,
          latest,
        ], 'com.test.app'),
        latest,
      );
    });
  });

  test(
    'returns null for missing, unreadable, or tied source candidates',
    () async {
      expect(
        await latestIosRetrySource(<FlutterProject>[], 'com.test.app'),
        isNull,
      );
      await withSourceRoots((Directory root) async {
        final DateTime modified = DateTime(2026, 5);
        final String firstRoot = '${root.path}/first';
        final String secondRoot = '${root.path}/second';
        await writeSourceFile(firstRoot, 'lib/main.dart', modified);
        await writeSourceFile(secondRoot, 'lib/main.dart', modified);
        expect(
          await latestIosRetrySource(<FlutterProject>[
            project(firstRoot, DateTime(2026, 3)),
            project(secondRoot, DateTime(2026, 4)),
          ], 'com.test.app'),
          isNull,
        );
        expect(
          await latestIosRetrySource(<FlutterProject>[
            project('${root.path}/missing', DateTime(2026, 6)),
          ], 'com.test.app'),
          isNull,
        );
      });
    },
  );

  test(
    'ignores newer generated build files when comparing source versions',
    () async {
      await withSourceRoots((Directory root) async {
        final String oldRoot = '${root.path}/old-checkout';
        final String newRoot = '${root.path}/latest-checkout';
        await writeSourceFile(oldRoot, 'lib/main.dart', DateTime(2026, 3));
        await writeSourceFile(
          oldRoot,
          'build/generated.dart',
          DateTime(2026, 6),
        );
        await writeSourceFile(newRoot, 'lib/main.dart', DateTime(2026, 4));
        final FlutterProject latest = project(newRoot, DateTime(2026, 1));
        expect(
          await latestIosRetrySource(<FlutterProject>[
            project(oldRoot, DateTime(2026, 5)),
            latest,
          ], 'com.test.app'),
          latest,
        );
      });
    },
  );

  test(
    'both iOS retry routes rebind the saved stale path to latest source',
    () async {
      await withSourceRoots((Directory root) async {
        final String olderRoot = '${root.path}/old-checkout';
        final String latestRoot = '${root.path}/latest-checkout';
        await writeSourceFile(olderRoot, 'lib/main.dart', DateTime(2026, 4));
        await writeSourceFile(latestRoot, 'lib/main.dart', DateTime(2026, 5));
        final List<FlutterProject> projects = <FlutterProject>[
          project(olderRoot, DateTime(2026, 1)),
          project(latestRoot, DateTime(2026, 2)),
        ];

        for (final JobRetryKind kind in <JobRetryKind>[
          JobRetryKind.iosReinstall,
          JobRetryKind.terminalInstall,
        ]) {
          final JobRetrySpec? rebound = await rebindIosRetryToLatestSource(
            JobRetrySpec(
              kind: kind,
              projectRoot: '/stale-terminal-path',
              bundleId: 'com.test.app',
            ),
            projects,
          );
          expect(rebound?.projectRoot, latestRoot);
          expect(rebound?.kind, kind);
        }
      });
    },
  );

  test('iOS retry refuses missing bundle and tied latest sources', () async {
    final JobRetrySpec spec = JobRetrySpec(
      kind: JobRetryKind.terminalInstall,
      projectRoot: '/stale',
      bundleId: 'com.test.app',
    );
    expect(
      await rebindIosRetryToLatestSource(spec, <FlutterProject>[]),
      isNull,
    );
    await withSourceRoots((Directory root) async {
      final DateTime modified = DateTime(2026, 5);
      final String firstRoot = '${root.path}/first';
      final String secondRoot = '${root.path}/second';
      await writeSourceFile(firstRoot, 'lib/main.dart', modified);
      await writeSourceFile(secondRoot, 'lib/main.dart', modified);
      expect(
        await rebindIosRetryToLatestSource(spec, <FlutterProject>[
          project(firstRoot, DateTime(2026, 3)),
          project(secondRoot, DateTime(2026, 4)),
        ]),
        isNull,
      );
    });
    expect(
      await rebindIosRetryToLatestSource(
        JobRetrySpec(kind: JobRetryKind.iosReinstall, projectRoot: '/stale'),
        <FlutterProject>[project('/stale', DateTime(2026, 1))],
      ),
      isNull,
    );
  });

  test(
    'iOS retry derives build route and product from latest project',
    () async {
      await withSourceRoots((Directory root) async {
        final String flutterRoot = '${root.path}/latest-flutter';
        await writeSourceFile(flutterRoot, 'lib/main.dart', DateTime(2026, 5));
        final JobRetrySpec? flutterRetry = await rebindIosRetryToLatestSource(
          JobRetrySpec(
            kind: JobRetryKind.iosReinstall,
            projectRoot: '/stale-native-project',
            bundleId: 'com.test.app',
            nativeIos: true,
            productNameGuess: 'Stale Product',
          ),
          <FlutterProject>[project(flutterRoot, DateTime(2026, 4))],
        );
        expect(flutterRetry?.projectRoot, flutterRoot);
        expect(flutterRetry?.nativeIos, isFalse);
        expect(flutterRetry?.productNameGuess, isNull);

        final String nativeRoot = '${root.path}/latest-native';
        await writeSourceFile(
          nativeRoot,
          'App.xcodeproj/project.pbxproj',
          DateTime(2026, 6),
        );
        final JobRetrySpec? nativeRetry = await rebindIosRetryToLatestSource(
          JobRetrySpec(
            kind: JobRetryKind.iosReinstall,
            projectRoot: '/stale-flutter-project',
            bundleId: 'com.test.app',
            nativeIos: false,
            productNameGuess: 'Stale Product',
          ),
          <FlutterProject>[
            project(
              nativeRoot,
              DateTime(2026, 4),
              kind: ProjectKind.xcode,
              productName: 'Latest Product',
            ),
          ],
        );
        expect(nativeRetry?.projectRoot, nativeRoot);
        expect(nativeRetry?.nativeIos, isTrue);
        expect(nativeRetry?.productNameGuess, 'Latest Product');
      });
    },
  );

  test(
    'iOS retry refuses a latest source without a supported app route',
    () async {
      await withSourceRoots((Directory root) async {
        final String sourceRoot = '${root.path}/latest-package';
        await writeSourceFile(
          sourceRoot,
          'Sources/App.swift',
          DateTime(2026, 5),
        );
        expect(
          await rebindIosRetryToLatestSource(
            JobRetrySpec(
              kind: JobRetryKind.iosReinstall,
              projectRoot: '/stale',
              bundleId: 'com.test.app',
              nativeIos: true,
            ),
            <FlutterProject>[
              project(sourceRoot, DateTime(2026, 4), kind: ProjectKind.swiftPm),
            ],
          ),
          isNull,
        );
      });
    },
  );

  test('iOS retry labels describe rebuilding from latest source', () {
    for (final JobRetryKind kind in <JobRetryKind>[
      JobRetryKind.iosReinstall,
      JobRetryKind.terminalInstall,
    ]) {
      final String label = JobRetrySpec(
        kind: kind,
        projectRoot: '/old',
        bundleId: 'com.test.app',
      ).buttonLabel;
      expect(label, contains('최신 코드'));
      expect(label, contains('빌드'));
    }
    for (final JobRetryKind kind in <JobRetryKind>[
      JobRetryKind.iosReinstall,
      JobRetryKind.terminalInstall,
    ]) {
      final String description = JobRetrySpec(
        kind: kind,
        projectRoot: '/stale-terminal-path',
        bundleId: 'com.test.app',
      ).retryDescriptionKo;
      expect(description, contains('최신 등록 소스'));
      expect(description, contains('재사용하지 않습니다'));
    }
  });

  test('persisted retry intent cannot replay a previous Terminal command', () {
    final JobRetrySpec spec = JobRetrySpec(
      kind: JobRetryKind.terminalInstall,
      projectRoot: '/current-project',
      bundleId: 'com.test.app',
      deviceId: 'device-1',
    );
    final Map<String, Object?> serialized = spec.toJson();

    expect(
      serialized.keys,
      unorderedEquals(<String>[
        'kind',
        'projectRoot',
        'bundleId',
        'deviceId',
        'deviceDisplayName',
        'wirelessDeploy',
        'siblingBundleSuffix',
        'busyIosBundleId',
        'installPath',
        'productNameGuess',
        'nativeIos',
      ]),
    );

    final JobRetrySpec restored = JobRetrySpec.fromJson(<String, dynamic>{
      ...serialized,
      'terminalCommand': 'flutter build ios --release && old-install.sh',
      'scriptPath': '/tmp/previous-terminal-job.sh',
    })!;

    expect(restored.toJson(), serialized);
    expect(restored.retryDescriptionKo, contains('실패 당시 Terminal 명령'));
  });

  test(
    'build retries and artifact reinstall state their distinct behavior',
    () {
      for (final JobRetryKind kind in <JobRetryKind>[
        JobRetryKind.androidApkExport,
        JobRetryKind.androidAabExport,
        JobRetryKind.macRebuild,
      ]) {
        final JobRetrySpec spec = JobRetrySpec(
          kind: kind,
          projectRoot: '/current-project',
        );
        expect(spec.buttonLabel, contains('선택 프로젝트 최신 코드'));
        final String description = spec.retryDescriptionKo;
        expect(description, contains('최신 소스 파일'));
        expect(description, contains('재사용하지 않습니다'));
      }

      final String installDescription = JobRetrySpec(
        kind: JobRetryKind.installFromPath,
        projectRoot: '/selected-artifact',
        installPath: '/selected-artifact/app.ipa',
      ).retryDescriptionKo;
      expect(installDescription, contains('다시 설치합니다'));
      expect(installDescription, contains('새 소스 빌드는 수행하지 않습니다'));
    },
  );

  test(
    'Android retries rebind by applicationId to the freshest source',
    () async {
      await withSourceRoots((Directory root) async {
        final String oldRoot = '${root.path}/old-android';
        final String latestRoot = '${root.path}/latest-android';
        for (final String projectRoot in <String>[oldRoot, latestRoot]) {
          final File gradle = File('$projectRoot/android/app/build.gradle');
          await gradle.parent.create(recursive: true);
          await gradle.writeAsString(
            "defaultConfig { applicationId 'com.test.android' }",
          );
          await gradle.setLastModified(DateTime(2026, 2));
        }
        await writeSourceFile(oldRoot, 'lib/main.dart', DateTime(2026, 4));
        await writeSourceFile(latestRoot, 'lib/main.dart', DateTime(2026, 5));
        final JobRetrySpec saved = JobRetrySpec(
          kind: JobRetryKind.androidApkExport,
          projectRoot: oldRoot,
          bundleId: 'com.test.android',
        );
        expect(await readAndroidApplicationId(oldRoot), 'com.test.android');

        final JobRetrySpec? rebound = await rebindBuildRetryToLatestSource(
          saved,
          <FlutterProject>[
            project(oldRoot, DateTime(2026, 1)),
            project(latestRoot, DateTime(2026, 2)),
          ],
        );
        expect(rebound?.projectRoot, latestRoot);
        expect(rebound?.bundleId, 'com.test.android');
      });
    },
  );

  test(
    'macOS retries rebind by bundle ID and refuse tied source clones',
    () async {
      await withSourceRoots((Directory root) async {
        final String oldRoot = '${root.path}/old-mac';
        final String latestRoot = '${root.path}/latest-mac';
        await writeSourceFile(
          oldRoot,
          'macos/Runner/AppDelegate.swift',
          DateTime(2026, 4),
        );
        await writeSourceFile(
          latestRoot,
          'macos/Runner/AppDelegate.swift',
          DateTime(2026, 5),
        );
        FlutterProject macProject(String path) => FlutterProject(
          packageName: path,
          rootPath: path,
          iosBundleIds: const <String>[],
          macosBundleIds: const <String>['com.test.mac'],
          recentMacAppPath: null,
          lastModified: DateTime(2026, 1),
        );
        final JobRetrySpec saved = JobRetrySpec(
          kind: JobRetryKind.macRebuild,
          projectRoot: oldRoot,
          bundleId: 'com.test.mac',
        );

        final List<FlutterProject> candidates = <FlutterProject>[
          macProject(oldRoot),
          macProject(latestRoot),
        ];
        expect(
          (await rebindBuildRetryToLatestSource(
            saved,
            candidates,
          ))?.projectRoot,
          latestRoot,
        );

        await writeSourceFile(oldRoot, 'lib/main.dart', DateTime(2026, 5));
        await writeSourceFile(latestRoot, 'lib/main.dart', DateTime(2026, 5));
        expect(await rebindBuildRetryToLatestSource(saved, candidates), isNull);
      });
    },
  );
}
