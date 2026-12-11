import 'dart:io';

import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/flutter_ios_space_safe_build_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('failureLogLooksLikeTerminalScriptSedBroken', () {
    test('matches macOS sed sibling script failure', () {
      const String log = r'''
sed: 1: "/PRODUCT_BUNDLE_IDENTIF ...": bad flag in substitute command: '}'
[Process completed]
''';
      expect(failureLogLooksLikeTerminalScriptSedBroken(log), isTrue);
    });
  });

  group('failureLogLooksLikeImproperlyFormattedDefineFlag', () {
    test('matches Xcode define flag message', () {
      const String log = '''
Failed to build iOS app
Improperly formatted define flag:  Educate/43Notion_to_Chat/ios
Failed to package /Users/test-user/Desktop/appDev/AI chat, Educate/43Notion_to_Chat.
''';
      expect(failureLogLooksLikeImproperlyFormattedDefineFlag(log), isTrue);
    });

    test('extracts fragment after colon', () {
      const String log =
          'Improperly formatted define flag:  Educate/43Notion_to_Chat/ios';
      expect(
        extractImproperDefineFlagFragment(log),
        'Educate/43Notion_to_Chat/ios',
      );
    });
  });

  group('failureLogLooksLikeMacKilledDuringIosRebuildSession', () {
    test('matches ios_rebuild without stack', () {
      expect(
        failureLogLooksLikeMacKilledDuringIosRebuildSession(<String, dynamic>{
          'phase': 'ios_rebuild',
          'lastUncaughtError': null,
        }),
        isTrue,
      );
    });

    test('rejects when uncaught error is set', () {
      expect(
        failureLogLooksLikeMacKilledDuringIosRebuildSession(<String, dynamic>{
          'phase': 'ios_rebuild',
          'lastUncaughtError': 'Something failed',
        }),
        isFalse,
      );
    });
  });

  group('failureLogLooksLikeScrollRestoreBoolDoubleCast', () {
    test('matches ScrollPosition.restoreScrollOffset cast', () {
      const String log = '''
[uncaught] type 'bool' is not a subtype of type 'double?' in type cast
#0      ScrollPosition.restoreScrollOffset (package:flutter/src/widgets/scroll_position.dart:538)
''';
      expect(failureLogLooksLikeScrollRestoreBoolDoubleCast(log), isTrue);
    });

    test('ignores unrelated type errors', () {
      expect(
        failureLogLooksLikeScrollRestoreBoolDoubleCast(
          "type 'String' is not a subtype of type 'int'",
        ),
        isFalse,
      );
    });
  });

  group('failureLogLooksLikeDiskFull', () {
    test('matches No space left on device', () {
      expect(
        failureLogLooksLikeDiskFull(
          "error: unable to open output file '…pcm': 'No space left on device'",
        ),
        isTrue,
      );
    });

    test('matches volume out of space', () {
      expect(
        failureLogLooksLikeDiskFull(
          'You can’t save the file because the volume “Macintosh HD” is out of space.',
        ),
        isTrue,
      );
    });

    test('ignores unrelated errors', () {
      expect(
        failureLogLooksLikeDiskFull('Swift Compiler Error: Cannot find Foo'),
        isFalse,
      );
    });

    test('matches pbxproj backup and pod install', () {
      expect(
        failureLogLooksLikeDiskFull(
          "Cannot copy file to '.../project.pbxproj' "
          '(OS Error: No space left on device, errno = 28)',
        ),
        isTrue,
      );
      expect(
        failureLogLooksLikeDiskFull(
          "Invalid `Podfile` file: No space left on device @ rb_sysopen",
        ),
        isTrue,
      );
    });
  });

  group('failureLogLooksLikeSwiftModuleDependencyCascade', () {
    test('matches UIKit/Foundation cascade with ModuleCache', () {
      const String log = '''
error: unable to resolve module dependency: 'UIKit'
note: prebuilt-modules/26.5/UIKit.swiftmodule
error: unable to resolve module dependency: 'Foundation'
error: unable to open output file 'ModuleCache.noindex/foo.pcm'
''';
      expect(failureLogLooksLikeSwiftModuleDependencyCascade(log), isTrue);
      expect(failureLogLikelyShowsDiskPressureFailure(log), isTrue);
    });

    test('ignores single resolve without cache context', () {
      expect(
        failureLogLooksLikeSwiftModuleDependencyCascade(
          "error: unable to resolve module dependency: 'Foo'",
        ),
        isFalse,
      );
    });
  });

  group('failureLogLooksLikePhoneLockedAtLaunch', () {
    test('matches CoreDevice locked launch chain', () {
      expect(
        failureLogLooksLikePhoneLockedAtLaunch(
          'Unable to launch com.example.app because the device was not, '
          'or could not be, unlocked. BSErrorCodeDescription = Locked',
        ),
        isTrue,
      );
    });

    test('install succeeded + locked launch', () {
      const String log = '''
✓ Built build/ios/iphoneos/Runner.app (35.0MB)
App installed:
• bundleID: com.isle.app.isle.dev.dfbeta22
ERROR: The application failed to launch.
Unable to launch com.isle.app.isle.dev.dfbeta22 because the device was not, or could not be, unlocked.
''';
      expect(failureLogLooksLikeIosInstallSucceededLaunchLocked(log), isTrue);
    });
  });

  group('successLogLooksLikeIosInstallAndLaunchSucceeded', () {
    test('matches native iPhone install+launch success chain', () {
      const String log = '''
▶ Delete Fix · 1.2.0+2605301942 · iPhone build & install (Terminal)
▶ Delete Fix · 1.2.0+2605301942 · 네이티브 Xcode Terminal (xcodebuild + devicectl)
** BUILD SUCCEEDED **
App installed:
• bundleID: com.rogan.devlogai
>> installed bundle id (per devicectl): com.rogan.devlogai
Launched application with com.rogan.devlogai bundle identifier.
OK: app launched on device
''';
      expect(successLogLooksLikeIosInstallAndLaunchSucceeded(log), isTrue);
    });
  });

  group('failureLogLooksLikeIosLaunchImmediateExitAfterSuccess', () {
    test('matches launch success but process immediate exit', () {
      const String log = '''
App installed:
• bundleID: com.rogan.devlogai
>> installed bundle id (per devicectl): com.rogan.devlogai
Launched application with com.rogan.devlogai bundle identifier.
OK: app launched on device
WARN: launch command succeeded but process is not running now
WARN: app still exits immediately after launch retry
''';
      expect(
        failureLogLooksLikeIosLaunchImmediateExitAfterSuccess(log),
        isTrue,
      );
    });
  });

  group('failureLogLooksLikeSwiftAmbiguousDeviceActivityInit', () {
    test('matches ambiguous init in iOS swift compile log', () {
      const String log = '''
Swift Compiler Error (Xcode): Ambiguous use of 'init'
/Users/me/proj/ios/Runner/IsleAppLimitBridge.swift:139:56
Encountered error while building for device.
''';
      expect(
        failureLogLooksLikeSwiftAmbiguousDeviceActivityInit(log),
        isTrue,
      );
    });
  });

  group('failureLogLooksLikeXcodeBuildDatabaseLocked', () {
    test('matches build.db locked', () {
      expect(
        failureLogLooksLikeXcodeBuildDatabaseLocked(
          'error: accessing build database "/path/build.db": database is locked',
        ),
        isTrue,
      );
    });

    test('matches build.db disk I/O error', () {
      expect(
        failureLogLooksLikeXcodeDerivedDataCorruption('''
Error (Xcode): error: accessing build database "/Users/x/Library/Developer/Xcode/DerivedData/Runner-abc/Build/Intermediates.noindex/XCBuildData/build.db": disk I/O error
Swift Compiler Error (Xcode): Mkdtemp(/Users/x/Library/Developer/Xcode/DerivedData/Runner-abc/Build/Intermediates.noindex/Pods.build/Release-iphoneos/foo.build/Objects-normal/arm64/swbuild.tmp.X): No such file or directory (2)
'''),
        isTrue,
      );
    });
  });

  group('failureLogLooksLikeXcodeRunnerDependencyCycle', () {
    test('matches cycle inside Runner with Thin Binary and Pods', () {
      const String log = '''
Failed to build iOS app
Error (Xcode): Cycle inside Runner; building could produce unreliable results.
That command depends on command in Target 'Runner': script phase "Thin Binary"
That command depends on command in Target 'Runner': script phase "[CP] Copy Pods Resources"
Raw dependency cycle trace:
''';
      expect(failureLogLooksLikeXcodeRunnerDependencyCycle(log), isTrue);
    });
  });

  group('FlutterIosSpaceSafeBuildLink', () {
    test('needs workaround for spaces and commas', () {
      expect(
        FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild(
          '/Users/x/AI chat, Educate/app',
        ),
        isTrue,
      );
      expect(
        FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild(
          '/Users/x/MyApp',
        ),
        isFalse,
      );
    });

    test('patches FLUTTER_APPLICATION_PATH in Generated.xcconfig', () async {
      final Directory tmp = await Directory.systemTemp.createTemp(
        'df_space_safe_',
      );
      try {
        const String unsafe =
            '/Users/x/AI chat, Educate/43Notion_to_Chat';
        final String safe = tmp.path;
        final Directory flutterDir = Directory('$safe/ios/Flutter');
        await flutterDir.create(recursive: true);
        final File gen = File('${flutterDir.path}/Generated.xcconfig');
        await gen.writeAsString(
          'FLUTTER_APPLICATION_PATH=$unsafe\n'
          'FLUTTER_BUILD_DIR=build\n',
        );
        final FlutterIosSpaceSafeBuildSession session =
            FlutterIosSpaceSafeBuildSession(
          canonicalRoot: unsafe,
          safeBuildRoot: safe,
        );
        final int n = await FlutterIosSpaceSafeBuildLink
            .patchFlutterIosGeneratedPaths(session);
        expect(n, greaterThanOrEqualTo(1));
        final String out = await gen.readAsString();
        expect(out, contains('FLUTTER_APPLICATION_PATH=$safe'));
        expect(out, isNot(contains('AI chat')));
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('forceFlutterIosGeneratedPaths overwrites pub get canonical path', () async {
      final Directory tmp = await Directory.systemTemp.createTemp(
        'df_space_force_',
      );
      try {
        const String unsafe =
            '/Users/x/AI chat, Educate/43Notion_to_Chat';
        final String safe = tmp.path;
        final Directory flutterDir = Directory('$safe/ios/Flutter');
        await flutterDir.create(recursive: true);
        final File gen = File('${flutterDir.path}/Generated.xcconfig');
        await gen.writeAsString(
          'FLUTTER_ROOT=/flutter\n'
          'FLUTTER_APPLICATION_PATH=$unsafe\n'
          'PACKAGE_CONFIG=$unsafe/.dart_tool/package_config.json\n',
        );
        final FlutterIosSpaceSafeBuildSession session =
            FlutterIosSpaceSafeBuildSession(
          canonicalRoot: unsafe,
          safeBuildRoot: safe,
        );
        await FlutterIosSpaceSafeBuildLink.forceFlutterIosGeneratedPaths(
          session,
        );
        final String out = await gen.readAsString();
        expect(out, contains('FLUTTER_APPLICATION_PATH=$safe'));
        expect(out, contains('PACKAGE_CONFIG=$safe/.dart_tool/package_config.json'));
        expect(out, isNot(contains(',')));
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  group('false device link disconnect', () {
    test('matches self-heal silent log tag', () {
      expect(
        failureLogLooksLikeFalseDeviceLinkDisconnect(
          'device_link_self_heal_fail',
        ),
        isTrue,
      );
    });

    test('matches stack diagnosis with device_link_lost', () {
      expect(
        failureLogLooksLikeFalseDeviceLinkDisconnect(
          'device_link_lost · USB 레이어(ioreg)',
        ),
        isTrue,
      );
    });
  });

  group('ios CoreDevice tunnel / Flutter device pairing', () {
    test('matches app list failure copy', () {
      expect(
        failureLogLooksLikeIosCoredeviceTunnelOrInventoryFailure(
          '앱 목록을 불러오지 못했어요: Exception\n'
          '▌ Finder에 보여도 CoreDevice(devicectl) 터널',
        ),
        isTrue,
      );
    });

    test('devicectl timeout outside install matches', () {
      expect(
        failureLogLooksLikeIosCoredeviceTunnelOrInventoryFailure(
          '▌ devicectl 시간 초과 (50s) — USB',
        ),
        isTrue,
      );
    });

    test('devicectl timeout on device install does not use inventory matcher',
        () {
      expect(
        failureLogLooksLikeIosCoredeviceTunnelOrInventoryFailure(
          'xcrun devicectl device install app --device UUID\n'
          '▌ devicectl 시간 초과 (50s)',
        ),
        isFalse,
      );
    });

    test('flutter install no matching device', () {
      expect(
        failureLogLooksLikeFlutterInstallNoMatchingIosDevice(
          '▶︎ flutter install --release\n'
          'No supported devices found. Checking for wireless devices...\n',
        ),
        isTrue,
      );
    });

    test('no device without flutter context rejected', () {
      expect(
        failureLogLooksLikeFlutterInstallNoMatchingIosDevice(
          'No supported devices found.',
        ),
        isFalse,
      );
    });
  });

  group('Android APK Gradle patterns', () {
    test('apk not produced', () {
      expect(
        failureLogLooksLikeAndroidApkGradleNotProduced(
          "Gradle build failed to produce an .apk file. It's likely that "
          'this file was generated under .../build, but the tool could not find it.',
        ),
        isTrue,
      );
    });

    test('release apk not found after failed compile', () {
      expect(
        failureLogLooksLikeAndroidApkGradleNotProduced(
          'FAIL: release APK not found at build/app/outputs/flutter-apk/app-release.apk',
        ),
        isTrue,
      );
    });

    test('gradle dependency validation hint', () {
      expect(
        failureLogLooksLikeAndroidGradleDependencyValidation(
          'flutter build apk --android-skip-build-dependency-validation',
        ),
        isTrue,
      );
    });

    test('assembleRelease failed', () {
      expect(
        failureLogLooksLikeAndroidGradlePluginConflict(
          "Gradle task assembleRelease failed with exit code 1",
        ),
        isTrue,
      );
    });

    test('coredevice install device not found', () {
      expect(
        failureLogLooksLikeCoreDeviceInstallDeviceNotFound(
          'ERROR: The specified device was not found. (Name: (iPhone15,2)) '
          '(com.apple.dt.CoreDeviceError error 1000 (0x3E8))',
        ),
        isTrue,
      );
    });

    test('coredevice requested device identifier 1011', () {
      expect(
        failureLogLooksLikeCoreDeviceInstallDeviceNotFound(
          'ERROR: CoreDeviceService was unable to locate a device matching '
          'the requested device identifier. (DeviceIdentifier: ecid_3392719) '
          '(com.apple.dt.CoreDeviceError error 1011 (0x3F3))',
        ),
        isTrue,
      );
    });

    test('devicectl DDI install stall after native build success', () {
      const String log = '''
BUILD SUCCEEDED
▌ 빌드 결과: /tmp/RiseSync.app
▌ devicectl 설치
Enabling developer disk image services
▌ Delete Fix self-heal: 설치 시간 초과 (180s)
''';
      expect(failureLogLooksLikeDevicectlDdiInstallStall(log), isTrue);
    });

    test('devicectl DDI stall not matched when ios-deploy succeeded', () {
      const String log = '''
BUILD SUCCEEDED
▌ devicectl 설치
Enabling developer disk image services
[100%] InstallComplete
▌ ✓ ios-deploy InstallComplete — 설치 성공
''';
      expect(failureLogLooksLikeDevicectlDdiInstallStall(log), isFalse);
    });

    test('coredevice warmup prep stall before install phase', () {
      const String log = '''
** BUILD SUCCEEDED **
▌ 빌드 결과: /tmp/RiseSync.app
▌ Delete Fix · 네이티브 빌드 후 iPhone 설치 (CoreDevice 터널 워밍업)
▌   연결: wired · tunnelState: connected · ddiServices: True
▌ Delete Fix · host Developer Disk Images 동기화 (Xcode DDI)…
▌ Delete Fix · CoreDevice 터널 워밍업 (list + device info details)…
''';
      expect(failureLogLooksLikeCoredeviceWarmupInstallPrepStall(log), isTrue);
      expect(failureLogLooksLikeCoredeviceWarmupInstallPrepStall('''
BUILD SUCCEEDED
▌ devicectl 설치
App installed:
'''), isFalse);
    });

    test('jvm target mismatch', () {
      expect(
        failureLogLooksLikeAndroidJvmTargetMismatch(
          "Inconsistent JVM-target compatibility detected for tasks "
          "'compileReleaseJavaWithJavac' (1.8) and 'compileReleaseKotlin' (21).",
        ),
        isTrue,
      );
    });

    test('stale provisioning profile file path', () {
      expect(
        failureLogLooksLikeStaleProvisioningProfileFile(
          "Error (Xcode): Build input file cannot be found: "
          "'/Users/x/Library/Developer/Xcode/UserData/Provisioning Profiles/"
          "848d0719-d75a-4f87-b2ac-effd2b143d77.mobileprovision'.",
        ),
        isTrue,
      );
    });

    test('widget bundle id misaligned as main', () {
      expect(
        failureLogLooksLikeWidgetBundleIdMisalignedAsMain(
          '>> aligning pbxproj: sweeping all main configs -> '
          'com.rogan.everytimeReminder.widget\n'
          '>>   patching: com.rogan.everytimeReminder -> '
          'com.rogan.everytimeReminder.widget',
        ),
        isTrue,
      );
    });

    test('Isle extension bundle id misaligned as main', () {
      expect(
        failureLogLooksLikeWidgetBundleIdMisalignedAsMain(
          '>> aligning pbxproj: sweeping all main configs -> '
          'com.isle.app.isle.dev.dfbeta22.IsleDeviceActivityMonitor\n'
          '>> target  bundle id : com.isle.app.isle.dev.dfbeta22.IsleDeviceActivityMonitor\n'
          '>>   patching: com.isle.app.isle.dev.dfbeta22 -> '
          'com.isle.app.isle.dev.dfbeta22.IsleDeviceActivityMonitor',
        ),
        isTrue,
      );
    });

    test('terminal quiet swift compile without watchdog', () {
      const String log = '''
SwiftCompile normal arm64 Compiling\\ Foo.swift
CompileSwift normal arm64 (in target 'App' from project 'App')
    cd /tmp/proj


''';
      expect(failureLogLooksLikeTerminalQuietSwiftCompile(log), isTrue);
      expect(failureLogLooksLikeTerminalScriptMissingWatchdog(log), isTrue);
    });

    test('terminal quiet swift compile with watchdog heartbeat', () {
      const String log = '''
CompileSwift normal arm64
▌ Delete Fix watchdog · xcodebuild Release · Swift 컴파일 진행 중
''';
      expect(failureLogLooksLikeTerminalQuietSwiftCompile(log), isTrue);
      expect(failureLogLooksLikeTerminalScriptMissingWatchdog(log), isFalse);
    });

    test('native per-run cold DerivedData (stale Terminal script)', () {
      const String log = '''
▶ Delete Fix · 네이티브 Xcode Terminal
▌ DerivedData run : /proj/build/DeleteFixNativeDerivedData/run_20260529_112330_18992
SwiftExplicitDependencyGeneratePcm arm64
SwiftCompile normal arm64 Compiling Foo.swift
''';
      expect(failureLogLooksLikeNativePerRunColdDerivedData(log), isTrue);
    });

    test('ios native assets objective_c missing', () {
      expect(
        failureLogLooksLikeIosNativeAssetsObjectiveCMissing(
          'NativeAssetsManifest.json references objective_c, which was not found '
          'in /Users/x/project/build/native_assets/ios/.',
        ),
        isTrue,
      );
    });

    test('ios device install invalid framework signature', () {
      expect(
        failureLogLooksLikeIosDeviceInstallCodeSignature(
          'ERROR: Failed to install the app on the device.\n'
          'Failed to verify code signature of Runner.app/Frameworks/objective_c.framework '
          ': 0xe8008014 (The executable contains an invalid signature.)',
        ),
        isTrue,
      );
    });

    test('extension bundle install conflict', () {
      expect(
        failureLogLooksLikeIosExtensionBundleIdInstallConflict(
          'App Extension with identifier com.isle.app.isle.dev.dfbeta22.IsleDeviceActivityMonitor '
          "is already installed, so we can't install user app with that same identifier. "
          'BundleIDConflictWithOtherIdentifier',
        ),
        isTrue,
      );
    });
  });

  group('failureLogLooksLikeKotlinUnresolvedReference', () {
    // Real isle log: BlockingPlugin.kt referenced REQUEST_VPN before it was
    // declared in the companion object, failing :app:compileFullReleaseKotlin.
    const String isleLog = r'''
e: file:///Users/test-user/Desktop/appDev/library-content-sns/11-1Isle/isle/android/app/src/main/kotlin/com/isle/app/BlockingPlugin.kt:114:57 Unresolved reference 'REQUEST_VPN'.

FAILURE: Build failed with an exception.

* What went wrong:
Execution failed for task ':app:compileFullReleaseKotlin'.
   > Compilation error. See log for more details
BUILD FAILED in 1m 20s
FAIL: flutter build apk exit 1
''';

    test('matches the isle BlockingPlugin Kotlin failure', () {
      expect(failureLogLooksLikeKotlinUnresolvedReference(isleLog), isTrue);
    });

    test('matches on the Gradle Kotlin task even without the e: line', () {
      expect(
        failureLogLooksLikeKotlinUnresolvedReference(
          "Execution failed for task ':app:compileDebugKotlin'.\n"
          'Unresolved reference: Foo',
        ),
        isTrue,
      );
    });

    test('does not match generic Gradle / unrelated failures', () {
      expect(
        failureLogLooksLikeKotlinUnresolvedReference(
          "Execution failed for task ':app:processReleaseResources'.",
        ),
        isFalse,
      );
      expect(
        failureLogLooksLikeKotlinUnresolvedReference('BUILD FAILED'),
        isFalse,
      );
    });

    test('extracts symbol, file, line, column', () {
      final List<KotlinUnresolvedRef> refs =
          extractKotlinUnresolvedReferences(isleLog);
      expect(refs, hasLength(1));
      expect(refs.first.symbol, 'REQUEST_VPN');
      expect(refs.first.fileName, 'BlockingPlugin.kt');
      expect(refs.first.line, 114);
      expect(refs.first.column, 57);
      expect(refs.first.location, 'BlockingPlugin.kt:114');
    });

    test('dedups repeated diagnostics and reads multiple symbols', () {
      const String multi = r'''
e: file:///x/A.kt:10:5 Unresolved reference 'Alpha'.
e: file:///x/A.kt:10:5 Unresolved reference 'Alpha'.
e: file:///x/B.kt:20:7 Unresolved reference 'Beta'.
''';
      final List<KotlinUnresolvedRef> refs =
          extractKotlinUnresolvedReferences(multi);
      expect(
        refs.map((KotlinUnresolvedRef r) => r.symbol),
        <String>['Alpha', 'Beta'],
      );
    });

    test('flags missing activity-result request code as the likely cause', () {
      final List<KotlinUnresolvedRef> refs =
          extractKotlinUnresolvedReferences(isleLog);
      expect(
        kotlinUnresolvedRefLooksLikeMissingRequestCode(
          '$isleLog\nact.startActivityForResult(prepare, REQUEST_VPN)',
          refs,
        ),
        isTrue,
      );
    });

    test('does not flag request-code cause for unrelated symbols', () {
      const String log = r'''
e: file:///x/A.kt:10:5 Unresolved reference 'someHelper'.
Execution failed for task ':app:compileReleaseKotlin'.
''';
      expect(
        kotlinUnresolvedRefLooksLikeMissingRequestCode(
          log,
          extractKotlinUnresolvedReferences(log),
        ),
        isFalse,
      );
    });
  });

  group('failureLogLooksLikeBuiltBundleQuoteArtifactMismatch', () {
    test('matches user Isle external Terminal log', () {
      const String log = '''
>> built bundle id : com.isle.app.isle.dev.dfbeta22
>> target bundle id: 'com.isle.app.isle.dev.dfbeta22'
FAIL: built bundle (com.isle.app.isle.dev.dfbeta22) != target ('com.isle.app.isle.dev.dfbeta22')
Aborting install/launch so the old sibling can't be launched by mistake.
''';
      expect(failureLogLooksLikeBuiltBundleQuoteArtifactMismatch(log), isTrue);
      expect(failureLogLooksLikeBuiltBundleMismatch(log), isFalse);
    });
  });

  group('failureLogLooksLikeSwiftXcodebuildProjectSourceError', () {
    const String riseSyncLog = '''
/AlarmSetupNarrativeEngine.swift:80:21: error: static member 'greetingLine' cannot be used on instance
/AlarmSetupNarrativeEngine.swift:113:20: error: cannot find 'handleDirectToggle' in scope
/AlarmSetupNarrativeEngine.swift:149:20: error: extraneous argument label 'category:' in call
** BUILD FAILED **
The following build commands failed:
	SwiftCompile normal arm64 Compiling AlarmSetupChatView.swift
''';

    test('matches native xcodebuild Swift source errors', () {
      expect(
        failureLogLooksLikeSwiftXcodebuildProjectSourceError(riseSyncLog),
        isTrue,
      );
      expect(
        failureLogLooksLikeSwiftProjectSourceSyntaxError(riseSyncLog),
        isTrue,
      );
    });

    test('SwiftCannotFindInScope matches xcodebuild format', () {
      expect(failureLogLooksLikeSwiftCannotFindInScope(riseSyncLog), isTrue);
      expect(
        extractSwiftMissingSymbolName(riseSyncLog),
        'handleDirectToggle',
      );
    });

    test('ignores Pods/DerivedData swift errors only', () {
      const String podsOnly = '''
/Pods/Foo.swift:1:1: error: something
** BUILD FAILED **
''';
      expect(
        failureLogLooksLikeSwiftXcodebuildProjectSourceError(podsOnly),
        isFalse,
      );
    });
  });
}
