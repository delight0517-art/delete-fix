import 'package:app_delete_assistant/desktop/duplicate_project_groups.dart';
import 'package:app_delete_assistant/desktop/models.dart';
import 'package:flutter_test/flutter_test.dart';

FlutterProject _mk(
  String root,
  DateTime mtime, {
  List<String> iosBundleIds = const <String>[],
  String packageName = 'isle',
  String productName = 'x',
  ProjectKind kind = ProjectKind.flutter,
}) =>
    FlutterProject(
      packageName: packageName,
      productName: productName,
      rootPath: root,
      iosBundleIds: iosBundleIds,
      macosBundleIds: iosBundleIds,
      recentMacAppPath: null,
      lastModified: mtime,
      kind: kind,
    );

void main() {
  test('groups a "Foo" / "Foo 2" sibling-folder copy of the same app', () {
    final List<FlutterProject> projects = <FlutterProject>[
      _mk(
        '/Users/x/appDev/library-content-sns/11Isle_SNS_contorl/isle',
        DateTime(2026, 7, 20),
      ),
      _mk(
        '/Users/x/appDev/library-content-sns/11Isle_SNS_contorl 2/isle',
        DateTime(2026, 7, 6),
      ),
    ];
    final List<DuplicateProjectGroup> groups = groupDuplicateProjects(projects);
    expect(groups, hasLength(1));
    expect(
      groups.single.primary.rootPath,
      '/Users/x/appDev/library-content-sns/11Isle_SNS_contorl/isle',
    );
    expect(groups.single.duplicates, hasLength(1));
  });

  test('does not merge unrelated apps that share a pubspec name', () {
    final List<FlutterProject> projects = <FlutterProject>[
      _mk(
        '/Users/x/appDev/library-content-sns/11Isle_SNS_contorl/isle',
        DateTime(2026, 7, 20),
      ),
      _mk(
        '/Users/x/appDev/Blocker/11-1Isle_the_Blocker/isle',
        DateTime(2026, 7, 1),
      ),
    ];
    expect(groupDuplicateProjects(projects), isEmpty);
  });

  test('picks the most recently modified copy as primary regardless of order', () {
    final List<FlutterProject> projects = <FlutterProject>[
      _mk('/Users/x/appDev/Foo copy 2', DateTime(2026, 1, 1)),
      _mk('/Users/x/appDev/Foo', DateTime(2026, 7, 1)),
      _mk('/Users/x/appDev/Foo_backup', DateTime(2026, 3, 1)),
    ];
    final List<DuplicateProjectGroup> groups = groupDuplicateProjects(projects);
    expect(groups, hasLength(1));
    expect(groups.single.primary.rootPath, '/Users/x/appDev/Foo');
    expect(groups.single.duplicates, hasLength(2));
  });

  test('three or more members with no copy-style suffix stay ungrouped', () {
    final List<FlutterProject> projects = <FlutterProject>[
      _mk('/Users/x/appDev/AppOne/isle', DateTime(2026, 1, 1)),
      _mk('/Users/x/appDev/AppTwo/isle', DateTime(2026, 1, 2)),
    ];
    expect(groupDuplicateProjects(projects), isEmpty);
  });

  test(
    'groups a whole-folder rename-fork by shared bundle id even when no '
    'path segment matches (e.g. 45Auto_Alarm -> AutoScheduler) — the '
    'Flutter module and its native Xcode wrapper both carry the shared '
    ".tests bundle id, chaining them into one group transitively",
    () {
      final List<FlutterProject> projects = <FlutterProject>[
        _mk(
          '/Users/x/appDev/schedule/45Auto_Alarm/risesync_flutter',
          DateTime(2026, 8, 3),
          iosBundleIds: const <String>[
            'com.rogan.risesync.flutter',
            'com.rogan.risesync.tests',
          ],
        ),
        _mk(
          '/Users/x/appDev/schedule/AutoScheduler/risesync_flutter',
          DateTime(2026, 7, 28),
          iosBundleIds: const <String>[
            'com.rogan.risesync.flutter',
            'com.rogan.risesync.tests',
          ],
        ),
        _mk(
          '/Users/x/appDev/schedule/45Auto_Alarm',
          DateTime(2026, 8, 3),
          iosBundleIds: const <String>[
            'com.rogan.risesync',
            'com.rogan.risesync.tests',
          ],
        ),
      ];
      final List<DuplicateProjectGroup> groups = groupDuplicateProjects(projects);
      expect(groups, hasLength(1));
      expect(groups.single.duplicates, hasLength(2));
    },
  );

  test('a distinct bundle id living in the fork folder stays ungrouped', () {
    final List<FlutterProject> projects = <FlutterProject>[
      _mk(
        '/Users/x/appDev/schedule/45Auto_Alarm/risesync_flutter',
        DateTime(2026, 8, 3),
        iosBundleIds: const <String>['com.rogan.risesync.flutter'],
      ),
      _mk(
        '/Users/x/appDev/schedule/AutoScheduler/risesync_flutter',
        DateTime(2026, 7, 28),
        iosBundleIds: const <String>['com.rogan.risesync.flutter'],
      ),
      _mk(
        '/Users/x/appDev/schedule/AutoScheduler',
        DateTime(2026, 7, 28),
        iosBundleIds: const <String>['com.rogan.autoscheduler'],
      ),
    ];
    final List<DuplicateProjectGroup> groups = groupDuplicateProjects(projects);
    expect(groups, hasLength(1));
    // The 8/3 copy is more recently modified, so it's the auto-picked
    // primary; the 7/28 copy is the one flagged as the stale duplicate.
    expect(groups.single.primary.rootPath,
        '/Users/x/appDev/schedule/45Auto_Alarm/risesync_flutter');
    expect(groups.single.duplicates, hasLength(1));
    expect(
      groups.single.duplicates.single.rootPath,
      '/Users/x/appDev/schedule/AutoScheduler/risesync_flutter',
    );
  });

  group('groupNameCollisions (2026-09-13 "사계기록" mix-up)', () {
    test(
      'flags an abandoned Xcode shell and its real Flutter replacement as a '
      'name collision even though groupDuplicateProjects correctly leaves '
      'them ungrouped (unrelated paths, no shared bundle id)',
      () {
        final FlutterProject oldXcodeShell = _mk(
          '/Users/x/appDev/devtool/23AppdeveloperReleaser/HarugirokApp',
          DateTime(2026, 8, 1),
          packageName: 'HarugirokApp',
          productName: 'HarugirokApp',
          iosBundleIds: const <String>['com.rogan.harugirokapp.old'],
          kind: ProjectKind.xcode,
        );
        final FlutterProject realFlutterApp = _mk(
          '/Users/x/appDev/harugirok',
          DateTime(2026, 9, 13),
          packageName: 'harugirok',
          productName: 'harugirok',
          iosBundleIds: const <String>['com.rogan.harugirok'],
        );

        // Precondition: the existing duplicate detector must NOT merge
        // these — they really are two different projects on disk.
        expect(
          groupDuplicateProjects(<FlutterProject>[oldXcodeShell, realFlutterApp]),
          isEmpty,
        );

        final List<NameCollisionGroup> collisions = groupNameCollisions(
          <FlutterProject>[oldXcodeShell, realFlutterApp],
        );
        expect(collisions, hasLength(1));
        expect(collisions.single.members, hasLength(2));
        // Most-recently-modified (the real Flutter app) is not flagged stale.
        expect(collisions.single.likelyStale, hasLength(1));
        expect(
          collisions.single.likelyStale.single.rootPath,
          oldXcodeShell.rootPath,
        );
      },
    );

    test('does not flag two totally different app names', () {
      final List<FlutterProject> projects = <FlutterProject>[
        _mk(
          '/Users/x/appDev/AppOne',
          DateTime(2026, 1, 1),
          packageName: 'app_one',
          productName: 'AppOne',
        ),
        _mk(
          '/Users/x/appDev/AppTwo',
          DateTime(2026, 1, 2),
          packageName: 'app_two',
          productName: 'AppTwo',
        ),
      ];
      expect(groupNameCollisions(projects), isEmpty);
    });

    test(
      'does not double-flag projects already explained as stale-copy '
      'duplicates (same warning would show twice under two labels)',
      () {
        final List<FlutterProject> projects = <FlutterProject>[
          _mk('/Users/x/appDev/Foo', DateTime(2026, 7, 1),
              packageName: 'foo', productName: 'Foo'),
          _mk('/Users/x/appDev/Foo 2', DateTime(2026, 1, 1),
              packageName: 'foo', productName: 'Foo'),
        ];
        expect(groupDuplicateProjects(projects), hasLength(1));
        expect(groupNameCollisions(projects), isEmpty);
      },
    );
  });
}
