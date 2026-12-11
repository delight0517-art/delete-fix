import 'dart:async';

import 'package:flutter/material.dart';

import 'android_export_prefs.dart';
import 'auto_debug_model_prefs.dart';
import 'build_output_info_sheet.dart';
import 'build_routing_prefs.dart';
import 'jobs.dart';
import 'recovery_prefs.dart';
import 'ui_nag_prefs.dart';
import 'website_deploy_prefs.dart';

Future<void> showBuildRoutingSettingsSheet(BuildContext context) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (BuildContext ctx) => const _BuildRoutingSettingsBody(),
  );
  await UiNagPrefs.refreshCache();
  await JobController.refreshUiNagPrefs();
}

class _BuildRoutingSettingsBody extends StatefulWidget {
  const _BuildRoutingSettingsBody();

  @override
  State<_BuildRoutingSettingsBody> createState() =>
      _BuildRoutingSettingsBodyState();
}

class _BuildRoutingSettingsBodyState extends State<_BuildRoutingSettingsBody> {
  IosBuildRoutePreference _route = IosBuildRoutePreference.ask;
  bool _autoTerminal = true;
  bool _askEvery = false;
  bool _serialTerminal = true;
  bool _showAndroidTab = false;
  bool _autoRetry = true;
  bool _autoAiFix = true;
  bool _androidApkAutopilot = true;
  bool _websiteDeploy = true;
  bool _nativeFastDebug = false;
  bool _preserveAppData = false;
  bool _minimizeRamNags = false;
  bool _jobDrawerAutoExpand = true;
  bool _lightweightScan = false;
  bool _terminalOnlyBuilds = true;
  bool _loading = true;
  AutoDebugModelPrefs _debugModels = const AutoDebugModelPrefs();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final IosBuildRoutePreference r =
        await BuildRoutingPrefs.getDefaultIosBuildRoute();
    final bool auto = await BuildRoutingPrefs.getAutoTerminalOnPressure();
    final bool ask = await BuildRoutingPrefs.getAskBeforeEveryIosBuild();
    final bool serial = await BuildRoutingPrefs.getSerialTerminalInstalls();
    await AndroidExportPrefs.instance.load();
    final bool android = AndroidExportPrefs.instance.showAndroidTab;
    final bool autoRetry = await BuildRoutingPrefs.getAutoRetryOnFailure();
    final bool autoAiFix = await BuildRoutingPrefs.getAutoAiFixOnFailure();
    final bool androidAutopilot =
        await BuildRoutingPrefs.getAndroidApkAutopilot();
    final bool website = await WebsiteDeployPrefs.getFeatureEnabled();
    final bool nativeFastDebug =
        await RecoveryPrefs.getNativeIosFastDebugInstall();
    final bool preserveAppData =
        await RecoveryPrefs.getPreserveAppDataAcrossReinstall();
    final bool minimizeRam = await UiNagPrefs.getMinimizeRamNags();
    final bool drawerExpand = await UiNagPrefs.getJobDrawerAutoExpand();
    final bool lightScan = await UiNagPrefs.getLightweightProjectScan();
    final bool terminalOnly = await BuildRoutingPrefs.getTerminalOnlyBuilds();
    final AutoDebugModelPrefs debugModels = await AutoDebugModelPrefs.load();
    if (!mounted) return;
    setState(() {
      _route = r;
      _terminalOnlyBuilds = terminalOnly;
      _debugModels = debugModels;
      _autoTerminal = auto;
      _askEvery = ask;
      _serialTerminal = serial;
      _showAndroidTab = android;
      _autoRetry = autoRetry;
      _autoAiFix = autoAiFix;
      _androidApkAutopilot = androidAutopilot;
      _websiteDeploy = website;
      _nativeFastDebug = nativeFastDebug;
      _preserveAppData = preserveAppData;
      _minimizeRamNags = minimizeRam;
      _jobDrawerAutoExpand = drawerExpand;
      _lightweightScan = lightScan;
      _loading = false;
    });
  }

  Future<void> _persistUiNagPrefs() async {
    await UiNagPrefs.setMinimizeRamNags(_minimizeRamNags);
    await UiNagPrefs.setJobDrawerAutoExpand(_jobDrawerAutoExpand);
    await UiNagPrefs.setLightweightProjectScan(_lightweightScan);
    await JobController.refreshUiNagPrefs();
    if (mounted) setState(() {});
  }

  Future<void> _saveDebugModels({
    String? primaryModel,
    String? primaryEffort,
    String? fallbackModel,
  }) async {
    final next = AutoDebugModelPrefs(
      primaryModel: primaryModel ?? _debugModels.primaryModel,
      primaryEffort: primaryEffort ?? _debugModels.primaryEffort,
      fallbackModel: fallbackModel ?? _debugModels.fallbackModel,
    );
    await AutoDebugModelPrefs.save(next);
    if (mounted) setState(() => _debugModels = next);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SafeArea(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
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
              '빌드 · Terminal · Android',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
            ),
            const SizedBox(height: 6),
            Text(
              'iPhone·Mac 빌드 방식과 Android 탭 표시. '
              'Delete Fix가 크래시할 것 같으면 Terminal에서 빌드하는 편이 안전해요.',
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: Colors.grey.shade700,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '자동 디버깅 모델',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: Colors.grey.shade800,
              ),
            ),
            const Text('변경은 Delete Fix와 MCP 에이전트에 함께 적용됩니다.'),
            DropdownButtonFormField<String>(
              value: _debugModels.primaryModel,
              decoration: const InputDecoration(labelText: '기본 모델'),
              items: AutoDebugModelPrefs.primaryModels
                  .map((id) => DropdownMenuItem(value: id, child: Text(id)))
                  .toList(),
              onChanged: (value) => _saveDebugModels(primaryModel: value),
            ),
            DropdownButtonFormField<String>(
              value: _debugModels.primaryEffort,
              decoration: const InputDecoration(labelText: '추론 강도'),
              items: const <String>['low', 'medium', 'high']
                  .map((id) => DropdownMenuItem(value: id, child: Text(id)))
                  .toList(),
              onChanged: (value) => _saveDebugModels(primaryEffort: value),
            ),
            DropdownButtonFormField<String>(
              value: _debugModels.fallbackModel,
              decoration: const InputDecoration(labelText: '폴백 모델'),
              items: AutoDebugModelPrefs.fallbackModels
                  .map((id) => DropdownMenuItem(value: id, child: Text(id)))
                  .toList(),
              onChanged: (value) => _saveDebugModels(fallbackModel: value),
            ),
            Material(
              color: Colors.teal.shade50,
              borderRadius: BorderRadius.circular(10),
              child: SwitchListTile(
                title: const Text(
                  'Website (npm dev) — Update all apps',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: const Text(
                  '기본 **켜짐**. `package.json`에 dev/start가 있는 폴더를 '
                  '배포 대기열에 넣고 Terminal에서 `npm run dev`를 실행합니다.',
                ),
                value: _websiteDeploy,
                onChanged: (bool v) async {
                  setState(() => _websiteDeploy = v);
                  await WebsiteDeployPrefs.setFeatureEnabled(v);
                },
              ),
            ),
            const SizedBox(height: 8),
            Material(
              color: Colors.green.shade50,
              borderRadius: BorderRadius.circular(10),
              child: SwitchListTile(
                title: const Text(
                  'Android 탭 보이기',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: const Text(
                  '기본 **켜짐**. 상단 맨 왼쪽 Android 탭에서 '
                  'android/ 있는 프로젝트만 APK 빌드.\n'
                  'RAM이 낮으면 자동으로 Terminal에서 빌드합니다.',
                ),
                value: _showAndroidTab,
                onChanged: (bool v) async {
                  setState(() => _showAndroidTab = v);
                  await AndroidExportPrefs.instance.setShowAndroidTab(v);
                },
              ),
            ),
            ListTile(
              leading: const Icon(Icons.folder_special_rounded),
              title: const Text('빌드 출력 · 정보 센터'),
              subtitle: const Text('APK·build 폴더 경로 / 카톡용 출력 위치 변경'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.pop(context);
                unawaited(showBuildOutputInfoSheet(context));
              },
            ),
            SwitchListTile(
              title: const Text('Android APK 자동 복구'),
              subtitle: const Text(
                'Gradle/SDK/cache 오류 시 pub get · clean · Gradle clean '
                '후 빌드 1회 재시도 (프로젝트당 1회, 기본 켜짐).',
              ),
              value: _androidApkAutopilot,
              onChanged: (bool v) async {
                setState(() => _androidApkAutopilot = v);
                await BuildRoutingPrefs.setAndroidApkAutopilot(v);
              },
            ),
            const SizedBox(height: 16),
            Text(
              '화면 · RAM 안내',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: Colors.grey.shade800,
              ),
            ),
            SwitchListTile(
              title: const Text('RAM 안내 최소화'),
              subtitle: const Text(
                '메모리 부족 대화상자·자동 메모리 절약 모드·주황 배너를 끕니다. '
                '빌드는 그대로 진행 (RAM이 정말 부족하면 맥이 앱을 끌 수 있음).',
              ),
              value: _minimizeRamNags,
              onChanged: (bool v) async {
                setState(() => _minimizeRamNags = v);
                await _persistUiNagPrefs();
              },
            ),
            SwitchListTile(
              title: const Text('작업 서랍 자동 펼침'),
              subtitle: const Text(
                '끄면 새 작업이 와도 아래 로그 서랍이 화면을 덮지 않습니다.',
              ),
              value: _jobDrawerAutoExpand,
              onChanged: (bool v) async {
                setState(() => _jobDrawerAutoExpand = v);
                await _persistUiNagPrefs();
              },
            ),
            SwitchListTile(
              title: const Text('가벼운 프로젝트 스캔'),
              subtitle: const Text(
                '폴더 깊이 축소·중첩 Flutter 재탐색 생략·재스캔 간격 5분 '
                '(RAM·디스크 부담 감소).',
              ),
              value: _lightweightScan,
              onChanged: (bool v) async {
                setState(() => _lightweightScan = v);
                await _persistUiNagPrefs();
              },
            ),
            const SizedBox(height: 16),
            Text(
              '실패 시 자동 재시도',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: Colors.grey.shade800,
              ),
            ),
            SwitchListTile(
              title: const Text('자동 재시도 (Terminal·재설치)'),
              subtitle: const Text(
                '실패하면 20~40초 후 같은 작업을 자동으로 다시 시도합니다 '
                '(최대 3회, 기본 켜짐). 자리를 비워도 됩니다.',
              ),
              value: _autoRetry,
              onChanged: (bool v) async {
                setState(() => _autoRetry = v);
                await BuildRoutingPrefs.setAutoRetryOnFailure(v);
              },
            ),
            SwitchListTile(
              title: const Text('실패 시 최대 3회 AI 자동 수정 후 재설치'),
              subtitle: const Text(
                '빌드·설치 오류 발생 시 Only Chat AI가 자동으로 실패 원인을 진단하고 '
                '코드를 수정한 뒤 다시 설치를 시도합니다 (반복/새 에러 자동 처리, 최대 3회, 기본 켜짐).',
              ),
              value: _autoAiFix,
              onChanged: (bool v) async {
                setState(() => _autoAiFix = v);
                await BuildRoutingPrefs.setAutoAiFixOnFailure(v);
              },
            ),
            Material(
              color: Colors.indigo.shade50,
              borderRadius: BorderRadius.circular(10),
              child: SwitchListTile(
                title: const Text(
                  'Terminal 전용 (모든 빌드)',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: const Text(
                  '기본 **켜짐**. iPhone·**Mac 재빌드**·Android·Update all apps 배포를 '
                  'Delete Fix 안에서 돌리지 않고 **외부 Terminal**만 엽니다 '
                  '(RAM 부족·비정상 종료 방지). 끄면 앱 안 빌드도 가능.',
                ),
                value: _terminalOnlyBuilds,
                onChanged: (bool v) async {
                  setState(() => _terminalOnlyBuilds = v);
                  await BuildRoutingPrefs.setTerminalOnlyBuilds(v);
                  if (v) {
                    setState(() => _route = IosBuildRoutePreference.terminal);
                    await BuildRoutingPrefs.setDefaultIosBuildRoute(
                      IosBuildRoutePreference.terminal,
                    );
                  }
                },
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '기본 빌드 방식',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: Colors.grey.shade800,
              ),
            ),
            RadioListTile<IosBuildRoutePreference>(
              title: const Text('매번 선택 (권장)'),
              subtitle: const Text('위험하면 Terminal을 먼저 제안'),
              value: IosBuildRoutePreference.ask,
              groupValue: _route,
              onChanged: (IosBuildRoutePreference? v) async {
                if (v == null) return;
                setState(() => _route = v);
                await BuildRoutingPrefs.setDefaultIosBuildRoute(v);
              },
            ),
            RadioListTile<IosBuildRoutePreference>(
              title: const Text('항상 Terminal에서 빌드'),
              subtitle: const Text('앱 안 `flutter build` 를 건너뜀'),
              value: IosBuildRoutePreference.terminal,
              groupValue: _route,
              onChanged: (IosBuildRoutePreference? v) async {
                if (v == null) return;
                setState(() => _route = v);
                await BuildRoutingPrefs.setDefaultIosBuildRoute(v);
              },
            ),
            RadioListTile<IosBuildRoutePreference>(
              title: const Text('항상 앱 안에서 빌드'),
              subtitle: const Text('Terminal 전용이 켜져 있으면 무시됨'),
              value: IosBuildRoutePreference.inApp,
              groupValue: _route,
              onChanged: _terminalOnlyBuilds
                  ? null
                  : (IosBuildRoutePreference? v) async {
                      if (v == null) return;
                      setState(() => _route = v);
                      await BuildRoutingPrefs.setDefaultIosBuildRoute(v);
                    },
            ),
            SwitchListTile(
              title: const Text('빌드 버튼마다 방식 선택'),
              subtitle: const Text('RAM이 넉넉해도 시트 표시'),
              value: _askEvery,
              onChanged: (bool v) async {
                setState(() => _askEvery = v);
                await BuildRoutingPrefs.setAskBeforeEveryIosBuild(v);
              },
            ),
            SwitchListTile(
              title: const Text('메모리 부족 시 자동 Terminal'),
              subtitle: const Text(
                '앱 안 빌드를 막을 때 대화상자 대신 Terminal 창 열기',
              ),
              value: _autoTerminal,
              onChanged: (bool v) async {
                setState(() => _autoTerminal = v);
                await BuildRoutingPrefs.setAutoTerminalOnPressure(v);
              },
            ),
            SwitchListTile(
              title: const Text('네이티브 Xcode · 빠른 Debug 설치'),
              subtitle: const Text(
                'Flutter 없는 순수 Xcode 앱: Terminal 빌드가 Release 대신 '
                'Debug로 설치 (보통 1~3분대 · active DerivedData 재사용)',
              ),
              value: _nativeFastDebug,
              onChanged: (bool v) async {
                setState(() => _nativeFastDebug = v);
                await RecoveryPrefs.setNativeIosFastDebugInstall(v);
              },
            ),
            SwitchListTile(
              title: const Text('재설치 시 앱 데이터 백업 (고급)'),
              subtitle: const Text(
                '기본 꺼짐. 일반 재설치는 devicectl 업그레이드로 데이터가 유지됩니다. '
                '앱을 지우거나 번들 ID 충돌로 **강제 삭제**할 때만 백업·복원을 시도합니다 '
                '(느린 devicectl copy · 최대 2분).',
              ),
              value: _preserveAppData,
              onChanged: (bool v) async {
                setState(() => _preserveAppData = v);
                await RecoveryPrefs.setPreserveAppDataAcrossReinstall(v);
              },
            ),
            SwitchListTile(
              title: const Text('배포 대기열에서 Terminal 한 번에 하나'),
              subtitle: const Text(
                '「선택 항목 빌드·배포」만 순서대로. '
                '카드/「Terminal 재설치」는 항상 즉시(여러 창 동시).',
              ),
              value: _serialTerminal,
              onChanged: (bool v) async {
                setState(() => _serialTerminal = v);
                await BuildRoutingPrefs.setSerialTerminalInstalls(v);
              },
            ),
          ],
        ),
      ),
    );
  }
}
