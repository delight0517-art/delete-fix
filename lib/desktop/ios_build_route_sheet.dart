import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'build_routing_prefs.dart';
import 'terminal_only_build_policy.dart';
import 'ios_project_path_risk.dart';
import 'build_routing_settings_sheet.dart';
import 'ios_build_risk_assessment.dart';
import 'ios_terminal_recipe_service.dart';

enum IosBuildRouteSheetResult {
  proceedInApp,
  launchTerminal,
  copyCommandsOnly,
  cancelled,
}

/// Mac + iPhone: pick in-app vs Terminal before `flutter build ios`.
Future<IosBuildRouteSheetResult?> showIosBuildRouteSheet({
  required BuildContext context,
  required IosBuildRiskAssessment risk,
  required String projectRoot,
  required String bundleId,
  required String coreDeviceUuid,
  String? deviceNameHint,
}) async {
  return showModalBottomSheet<IosBuildRouteSheetResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (BuildContext ctx) {
      return _IosBuildRouteSheetBody(
        risk: risk,
        projectRoot: projectRoot,
        bundleId: bundleId,
        coreDeviceUuid: coreDeviceUuid,
        deviceNameHint: deviceNameHint,
      );
    },
  );
}

class _IosBuildRouteSheetBody extends StatefulWidget {
  const _IosBuildRouteSheetBody({
    required this.risk,
    required this.projectRoot,
    required this.bundleId,
    required this.coreDeviceUuid,
    this.deviceNameHint,
  });

  final IosBuildRiskAssessment risk;
  final String projectRoot;
  final String bundleId;
  final String coreDeviceUuid;
  final String? deviceNameHint;

  @override
  State<_IosBuildRouteSheetBody> createState() => _IosBuildRouteSheetBodyState();
}

class _IosBuildRouteSheetBodyState extends State<_IosBuildRouteSheetBody> {
  IosBuildRoutePreference _remember = IosBuildRoutePreference.ask;
  bool _terminalOnly = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPolicy());
  }

  Future<void> _loadPolicy() async {
    final bool v = await TerminalOnlyBuildPolicy.isActive();
    if (!mounted) return;
    setState(() => _terminalOnly = v);
  }

  Future<void> _copyRecipe() async {
    final IosTerminalRecipeResult built = await IosTerminalRecipeService.build(
      projectRoot: widget.projectRoot,
      coreDeviceUuid: widget.coreDeviceUuid,
      bundleIdentifier: widget.bundleId,
      deviceNameHint: widget.deviceNameHint,
    );
    await Clipboard.setData(ClipboardData(text: built.recipe));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          built.clipboardStatusKo(copiedToClipboard: true),
        ),
      ),
    );
    Navigator.of(context).pop(IosBuildRouteSheetResult.copyCommandsOnly);
  }

  Future<void> _saveRememberAndPop(IosBuildRouteSheetResult result) async {
    if (_remember != IosBuildRoutePreference.ask) {
      await BuildRoutingPrefs.setDefaultIosBuildRoute(_remember);
    }
    if (!mounted) return;
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final IosBuildRiskAssessment risk = widget.risk;
    final Color accent = risk.likelyGuiCrash
        ? Colors.deepOrange.shade800
        : Colors.indigo.shade800;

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
            Row(
              children: <Widget>[
                Icon(Icons.route_rounded, color: accent, size: 28),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    risk.headlineKo,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: accent,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SelectableText(
              risk.pressure.humanSummaryKo(),
              style: const TextStyle(fontSize: 12, height: 1.35),
            ),
            if (risk.commaPath) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                IosProjectPathRisk.describeKo(widget.projectRoot),
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: Colors.purple.shade900,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 14),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.indigo.shade700,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: () =>
                  _saveRememberAndPop(IosBuildRouteSheetResult.launchTerminal),
              icon: const Icon(Icons.terminal_rounded),
              label: const Text(
                'Terminal에서 빌드·설치 (권장)',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            if (!_terminalOnly) ...<Widget>[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () =>
                    _saveRememberAndPop(IosBuildRouteSheetResult.proceedInApp),
                icon: const Icon(Icons.phone_iphone_rounded),
                label: const Text('앱 안에서 재설치 (위험할 수 있음)'),
              ),
            ],
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _copyRecipe,
              icon: const Icon(Icons.content_copy_rounded, size: 18),
              label: const Text('터미널 명령만 복사'),
            ),
            const Divider(height: 24),
            Text(
              '다음부터 기억',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Colors.grey.shade700,
              ),
            ),
            RadioListTile<IosBuildRoutePreference>(
              dense: true,
              title: const Text('매번 묻기'),
              value: IosBuildRoutePreference.ask,
              groupValue: _remember,
              onChanged: (IosBuildRoutePreference? v) {
                if (v == null) return;
                setState(() => _remember = v);
              },
            ),
            RadioListTile<IosBuildRoutePreference>(
              dense: true,
              title: const Text('항상 Terminal'),
              value: IosBuildRoutePreference.terminal,
              groupValue: _remember,
              onChanged: (IosBuildRoutePreference? v) {
                if (v == null) return;
                setState(() => _remember = v);
              },
            ),
            if (!_terminalOnly)
              RadioListTile<IosBuildRoutePreference>(
                dense: true,
                title: const Text('항상 앱 안'),
                value: IosBuildRoutePreference.inApp,
                groupValue: _remember,
                onChanged: (IosBuildRoutePreference? v) {
                  if (v == null) return;
                  setState(() => _remember = v);
                },
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () async {
                  await showBuildRoutingSettingsSheet(context);
                  if (mounted) setState(() {});
                },
                child: const Text('빌드 라우팅 설정…'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
