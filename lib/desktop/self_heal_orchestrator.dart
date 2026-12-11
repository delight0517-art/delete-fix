import 'app_build_identity.dart';
import 'build_auto_fix_registry.dart';
import 'self_heal_catalog.dart';
import 'self_heal_remedy_ledger.dart';

/// Coordinates self-healing so remedies do not stack and cause new failures.
abstract final class SelfHealOrchestrator {
  SelfHealOrchestrator._();

  /// Parses `2605291041` from `1.2.0+2605291041` or log `generator=…+2605291041`.
  static int? parseBuildNumber(String? versionPlusBuildOrFragment) {
    final String t = (versionPlusBuildOrFragment ?? '').trim();
    if (t.isEmpty) return null;
    final RegExp tail = RegExp(r'\+(\d{10,12})$');
    final RegExpMatch? m = tail.firstMatch(t);
    if (m != null) return int.tryParse(m.group(1)!);
    if (RegExp(r'^\d{10,12}$').hasMatch(t)) return int.tryParse(t);
    return null;
  }

  /// Reads generator build from Terminal log / script header.
  static int? parseGeneratorBuildFromLog(String logText) {
    final RegExp re = RegExp(
      r'generator=Delete Fix · [^\n+]+\+(\d{10,12})',
    );
    final RegExpMatch? m = re.firstMatch(logText);
    if (m != null) return int.tryParse(m.group(1)!);
    return null;
  }

  static int? get _runningAppBuild =>
      parseBuildNumber(AppBuildIdentity.instance.versionPlusBuild);

  /// True when [generatorBuild] is at least [minBuild] (inclusive).
  static bool buildAtLeast(int? generatorBuild, int minBuild) {
    if (generatorBuild == null) return false;
    return generatorBuild >= minBuild;
  }

  /// Generator already embeds this capability — skip duplicate terminal/job fix.
  static bool shouldSkipLayerForGenerator({
    required SelfHealRemedySpec spec,
    required int? generatorBuild,
  }) {
    final int? gate = spec.supersedesWhenGeneratorAtLeast ?? spec.fixedSinceBuild;
    if (gate == null) return false;
    return buildAtLeast(generatorBuild, gate);
  }

  /// Plan which **in-app job** registry patterns may run (max one per exclusion group).
  ///
  /// Also skips remedies when [SelfHealRemedyLedger] postcondition is already met
  /// (avoids repeating e.g. 1-minute Deep Clean on every build).
  static Future<SelfHealJobPlan> planJobRemediations({
    required String logText,
    required List<BuildAutoFixPattern> registry,
    int? generatorBuild,
    String? projectRoot,
  }) async {
    final int? gen = generatorBuild ?? parseGeneratorBuildFromLog(logText);
    final Set<SelfHealExclusionGroup> usedGroups = <SelfHealExclusionGroup>{};
    var pbxprojSlotUsed = false;
    final List<BuildAutoFixPattern> toRun = <BuildAutoFixPattern>[];
    final List<String> skipped = <String>[];

    final List<({BuildAutoFixPattern pattern, SelfHealRemedySpec? spec})> candidates =
        <({BuildAutoFixPattern pattern, SelfHealRemedySpec? spec})>[];

    for (final BuildAutoFixPattern p in registry) {
      if (!p.detector(logText)) continue;
      candidates.add((
        pattern: p,
        spec: SelfHealCatalog.byRegistryId(p.id),
      ));
    }

    candidates.sort((a, b) {
      final int ap = a.spec?.priority ?? 0;
      final int bp = b.spec?.priority ?? 0;
      return bp.compareTo(ap);
    });

    for (final ({BuildAutoFixPattern pattern, SelfHealRemedySpec? spec}) c
        in candidates) {
      final SelfHealRemedySpec? spec = c.spec;
      if (spec != null &&
          shouldSkipLayerForGenerator(spec: spec, generatorBuild: gen)) {
        skipped.add(
          '${c.pattern.id} (generator build ${gen ?? "?"} ≥ '
          '${spec.supersedesWhenGeneratorAtLeast ?? spec.fixedSinceBuild})',
        );
        continue;
      }
      final String? ledgerId = spec?.ledgerRemedyId ??
          SelfHealCatalog.ledgerRemedyIdForRegistryPattern(c.pattern.id);
      if (ledgerId != null &&
          projectRoot != null &&
          projectRoot.trim().isNotEmpty) {
        if (await SelfHealRemedyLedger.shouldSkipJobRemediation(
          remedyId: ledgerId,
          projectRoot: projectRoot,
          logText: logText,
        )) {
          skipped.add('${c.pattern.id} (ledger · postcondition OK)');
          continue;
        }
      }
      if (spec != null) {
        if (usedGroups.contains(spec.exclusionGroup)) {
          skipped.add('${c.pattern.id} (group ${spec.exclusionGroup.name} busy)');
          continue;
        }
        if (spec.mutatesPbxproj && pbxprojSlotUsed) {
          skipped.add('${c.pattern.id} (pbxproj already scheduled)');
          continue;
        }
        usedGroups.add(spec.exclusionGroup);
        if (spec.mutatesPbxproj) pbxprojSlotUsed = true;
      }
      toRun.add(c.pattern);
    }

    return SelfHealJobPlan(
      patternsToRun: toRun,
      skippedPatternIds: skipped,
      generatorBuild: gen,
      runningAppBuild: _runningAppBuild,
    );
  }

  /// Terminal Python autofix ids to embed, in run order (single winner per pass).
  static List<String> terminalAutofixRunOrder({
    int? generatorBuild,
  }) {
    final int? gen = generatorBuild;
    final List<String> order = <String>[];
    for (final SelfHealRemedySpec spec
        in SelfHealCatalog.terminalPythonRemediesOrdered()) {
      final String? id = spec.terminalAutofixId;
      if (id == null) continue;
      if (shouldSkipLayerForGenerator(spec: spec, generatorBuild: gen)) {
        continue;
      }
      order.add(id);
    }
    return order;
  }

  /// Human-readable line for logs when orchestrator skips duplicate work.
  static String generatorStaleScriptHint(int? generatorBuild) {
    final int? running = _runningAppBuild;
    if (generatorBuild == null || running == null) {
      return '▌ Delete Fix · 오래된 Terminal 스크립트일 수 있어요 — '
          '앱에서 「Terminal에서 빌드」로 스크립트를 다시 생성하세요.';
    }
    if (generatorBuild < running) {
      return '▌ Delete Fix · 스크립트 생성 빌드($generatorBuild) < '
          '설치된 앱($running) — 「Terminal에서 빌드」로 갱신하세요.';
    }
    return '';
  }
}

class SelfHealJobPlan {
  const SelfHealJobPlan({
    required this.patternsToRun,
    required this.skippedPatternIds,
    this.generatorBuild,
    this.runningAppBuild,
  });

  final List<BuildAutoFixPattern> patternsToRun;
  final List<String> skippedPatternIds;
  final int? generatorBuild;
  final int? runningAppBuild;
}
