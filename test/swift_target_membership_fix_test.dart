import 'dart:io';

import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/swift_target_membership_fix.dart';
import 'package:flutter_test/flutter_test.dart';

/// The exact failing log from the Isle iPhone build that motivated this fix.
const String _isleLog = '''
Building com.isle.app.isle.dev.dfbeta22 for device (ios-release)...
Running Xcode build...
Xcode build done.                                            8.9s
Failed to build iOS app
Swift Compiler Error (Xcode): Cannot find 'IsleScreenTimeLabelsViewFactory' in scope
/anywhere/isle/ios/Runner/ScreenTimeBridge.swift:578:6

Encountered error while building for device.
''';

/// A minimal classic (non-FS-synchronized) pbxproj with a Runner Sources phase
/// that compiles `ScreenTimeBridge.swift` but is **missing**
/// `IsleScreenTimeLabelsView.swift` entirely.
const String _pbxprojMissingFile = '''
// !\$*UTF8*\$!
{
	archiveVersion = 1;
	objectVersion = 54;
	objects = {
/* Begin PBXBuildFile section */
		AAAA000000000000000000A1 /* ScreenTimeBridge.swift in Sources */ = {isa = PBXBuildFile; fileRef = AAAA000000000000000000B1 /* ScreenTimeBridge.swift */; };
/* End PBXBuildFile section */
/* Begin PBXFileReference section */
		AAAA000000000000000000B1 /* ScreenTimeBridge.swift */ = {isa = PBXFileReference; fileEncoding = 4; lastKnownFileType = sourcecode.swift; path = ScreenTimeBridge.swift; sourceTree = "<group>"; };
/* End PBXFileReference section */
/* Begin PBXGroup section */
		AAAA000000000000000000C1 /* Runner */ = {
			isa = PBXGroup;
			children = (
				AAAA000000000000000000B1 /* ScreenTimeBridge.swift */,
			);
			path = Runner;
			sourceTree = "<group>";
		};
/* End PBXGroup section */
/* Begin PBXSourcesBuildPhase section */
		AAAA000000000000000000D1 /* Sources */ = {
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
				AAAA000000000000000000A1 /* ScreenTimeBridge.swift in Sources */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		};
/* End PBXSourcesBuildPhase section */
	};
	rootObject = AAAA000000000000000000E1;
}
''';

void main() {
  test('detector recognises the Isle "Cannot find … in scope" failure', () {
    expect(failureLogLooksLikeSwiftCannotFindInScope(_isleLog), isTrue);
    expect(SwiftTargetMembershipFix.matches(_isleLog), isTrue);
    expect(
      extractSwiftMissingSymbolName(_isleLog),
      'IsleScreenTimeLabelsViewFactory',
    );
  });

  test('adds the missing .swift to the Runner target and is idempotent',
      () async {
    final Directory tmp =
        await Directory.systemTemp.createTemp('swift_target_fix_');
    addTearDown(() => tmp.delete(recursive: true));

    final Directory runner = Directory('${tmp.path}/ios/Runner')
      ..createSync(recursive: true);
    // The defining file exists on disk next to its user…
    File('${runner.path}/IsleScreenTimeLabelsView.swift').writeAsStringSync(
      'import Flutter\n'
      'class IsleScreenTimeLabelsViewFactory: NSObject {}\n',
    );
    File('${runner.path}/ScreenTimeBridge.swift').writeAsStringSync(
      'let f = IsleScreenTimeLabelsViewFactory()\n',
    );
    final Directory proj = Directory('${tmp.path}/ios/Runner.xcodeproj')
      ..createSync(recursive: true);
    final File pbx = File('${proj.path}/project.pbxproj')
      ..writeAsStringSync(_pbxprojMissingFile);

    final int added = await SwiftTargetMembershipFix.remediate(
      projectRoot: tmp.path,
      logText: _isleLog,
    );
    expect(added, 1);

    final String patched = pbx.readAsStringSync();
    // All four pbxproj entries must now exist.
    expect(
      patched,
      contains('IsleScreenTimeLabelsView.swift in Sources */ = {isa = PBXBuildFile;'),
    );
    expect(
      patched,
      contains('/* IsleScreenTimeLabelsView.swift */ = {isa = PBXFileReference;'),
    );
    // …and the build-file ref must point at the new file-reference UUID.
    final RegExp buildRef = RegExp(
      r'([0-9A-F]{24}) /\* IsleScreenTimeLabelsView\.swift in Sources \*/ = '
      r'\{isa = PBXBuildFile; fileRef = ([0-9A-F]{24})',
    );
    final RegExpMatch? bm = buildRef.firstMatch(patched);
    expect(bm, isNotNull);
    expect(
      patched,
      contains('${bm!.group(2)} /* IsleScreenTimeLabelsView.swift */ = {isa = PBXFileReference'),
    );

    // The new file joined the SAME Sources phase as ScreenTimeBridge.swift.
    final int phaseStart = patched.indexOf('isa = PBXSourcesBuildPhase');
    final int phaseEnd = patched.indexOf('runOnlyForDeployment', phaseStart);
    final String phase = patched.substring(phaseStart, phaseEnd);
    expect(phase, contains('ScreenTimeBridge.swift in Sources'));
    expect(phase, contains('IsleScreenTimeLabelsView.swift in Sources'));

    // A backup of the original pbxproj was written.
    final bool hasBackup = proj
        .listSync()
        .whereType<File>()
        .any((File f) => f.path.contains('project.pbxproj.bak.'));
    expect(hasBackup, isTrue);

    // Idempotent: a second pass over the now-fixed project adds nothing.
    final int again = await SwiftTargetMembershipFix.remediate(
      projectRoot: tmp.path,
      logText: _isleLog,
    );
    expect(again, 0);
    expect(
      'IsleScreenTimeLabelsView.swift in Sources */,'.allMatches(
        pbx.readAsStringSync(),
      ).length,
      1,
      reason: 'must not duplicate the Sources-phase entry',
    );
  });

  test('does NOT touch the project when the symbol has no definition on disk',
      () async {
    final Directory tmp =
        await Directory.systemTemp.createTemp('swift_target_fix_nodef_');
    addTearDown(() => tmp.delete(recursive: true));

    Directory('${tmp.path}/ios/Runner').createSync(recursive: true);
    File('${tmp.path}/ios/Runner/ScreenTimeBridge.swift')
        .writeAsStringSync('let f = IsleScreenTimeLabelsViewFactory()\n');
    final File pbx = File('${tmp.path}/ios/Runner.xcodeproj/project.pbxproj')
      ..createSync(recursive: true)
      ..writeAsStringSync(_pbxprojMissingFile);

    final int added = await SwiftTargetMembershipFix.remediate(
      projectRoot: tmp.path,
      logText: _isleLog,
    );
    expect(added, 0, reason: 'genuine missing symbol — not a membership bug');
    expect(pbx.readAsStringSync(), _pbxprojMissingFile);
  });
}
