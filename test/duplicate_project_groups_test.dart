import 'package:app_delete_assistant/desktop/duplicate_project_groups.dart';
import 'package:app_delete_assistant/desktop/models.dart';
import 'package:flutter_test/flutter_test.dart';

FlutterProject _mk(
  String root,
  DateTime mtime, {
  List<String> iosBundleIds = const <String>[],
}) =>
    FlutterProject(
      packageName: 'isle',
      productName: 'x',
      rootPath: root,
      iosBundleIds: iosBundleIds,
      macosBundleIds: iosBundleIds,
      recentMacAppPath: null,
      lastModified: mtime,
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
}
