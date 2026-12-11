import 'package:app_delete_assistant/desktop/build_auto_fix_registry.dart';
import 'package:app_delete_assistant/desktop/self_heal_catalog.dart';
import 'package:app_delete_assistant/desktop/self_heal_orchestrator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SelfHealOrchestrator.parseBuildNumber', () {
    test('parses version+build', () {
      expect(
        SelfHealOrchestrator.parseBuildNumber('1.2.0+2605291041'),
        2605291041,
      );
    });
  });

  group('SelfHealOrchestrator.planJobRemediations', () {
    test('skips stale provisioning job when generator build is new enough', () async {
      const String log = '''
generator=Delete Fix · 1.2.0+${SelfHealCatalog.genStaleProvisioningStrip}
Build input file cannot be found: foo.mobileprovision
No profiles for com.example.app
-allowProvisioningUpdates
''';
      final plan = await SelfHealOrchestrator.planJobRemediations(
        logText: log,
        registry: BuildAutoFixRegistry.knownPatterns,
        generatorBuild: SelfHealCatalog.genStaleProvisioningStrip,
      );
      final ids = plan.patternsToRun.map((p) => p.id).toList();
      expect(ids, isNot(contains('stale_provisioning_profile_file')));
      expect(
        plan.skippedPatternIds.any((s) => s.contains('stale_provisioning')),
        isTrue,
      );
    });

    test('only one pbxproj mutator per pass', () async {
      const String log = '''
Cycle inside Runner
Embedded binary's bundle identifier is not prefixed
''';
      final plan = await SelfHealOrchestrator.planJobRemediations(
        logText: log,
        registry: BuildAutoFixRegistry.knownPatterns,
      );
      final mutators = plan.patternsToRun
          .where((p) {
            final spec = SelfHealCatalog.byRegistryId(p.id);
            return spec?.mutatesPbxproj ?? false;
          })
          .length;
      expect(mutators, lessThanOrEqualTo(1));
    });

    test('prefers missing Apple framework import over target membership', () async {
      const String log = '''
Swift Compiler Error (Xcode): Cannot find 'DeviceActivityCenter' in scope
/Users/example/app/ios/Runner/AppLimitPlugin.swift:107:28
''';
      final plan = await SelfHealOrchestrator.planJobRemediations(
        logText: log,
        registry: BuildAutoFixRegistry.knownPatterns,
      );
      final ids = plan.patternsToRun.map((p) => p.id).toList();
      expect(ids, contains('swift_missing_apple_framework_import'));
      expect(ids, isNot(contains('swift_target_membership_missing')));
    });
  });

  group('terminalAutofixRunOrder', () {
    test('omits nativeassets when script build includes deep clean', () {
      final List<String> order = SelfHealOrchestrator.terminalAutofixRunOrder(
        generatorBuild: SelfHealCatalog.genNativeAssetsDeepClean,
      );
      expect(order, isNot(contains('nativeassets')));
    });
  });
}
