import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ai/ai_chat_screen.dart';
import 'ai/ai_chat_window_launcher.dart';
import 'ai/ai_history_screen.dart';
import 'ai/ai_settings_sheet.dart';
import 'ai/ios_install_preferences.dart';
import 'desktop/auto_update_repair_bridge.dart';
import 'desktop/agent_diagnostic_bundle.dart';
import 'desktop/app_build_identity.dart';
import 'desktop/delete_fix_repo_locator.dart';
import 'desktop/delete_fix_ui_theme.dart';
import 'desktop/devicectl_cli.dart';
import 'desktop/device_connection_monitor.dart';
import 'desktop/deletefix_update_request.dart';
import 'desktop/hot_reload_mode.dart';
import 'desktop/storage_guard_capacity.dart';
import 'desktop/storage_report_handoff.dart';
import 'desktop/device_connection_status_bar.dart';
import 'desktop/diagnostics_sheet.dart';
import 'desktop/drop_kind_tiles.dart';
import 'desktop/error_actions.dart';
import 'desktop/failure_log_sheet.dart';
import 'desktop/failure_log_store.dart';
import 'desktop/full_disk_access_guide_sheet.dart';
import 'desktop/inspector_sheet.dart';
import 'desktop/internal_log_view.dart';
import 'desktop/ios_app_launcher_screen.dart';
import 'desktop/ios_auto_recovery.dart';
import 'desktop/automatic_ios_inventory_policy.dart';
import 'desktop/device_link_self_heal.dart';
import 'desktop/ios_connection_heal.dart';
import 'desktop/ios_problem_classifier.dart';
import 'desktop/ios_runner_bundle_patch.dart';
import 'desktop/ios_tool_error_presentation.dart';
import 'desktop/delete_fix_self_build_terminal.dart';
import 'desktop/ios_build_route_coordinator.dart';
import 'desktop/ios_deploy_device_resolver.dart';
import 'desktop/ios_simulator_mode_controller.dart';
import 'desktop/ios_simulator_mode_toggle.dart';
import 'desktop/ios_wireless_deploy.dart';
import 'desktop/ios_wireless_setup_progress.dart';
import 'desktop/ios_wireless_setup_sheet.dart';
import 'desktop/project_ios_install_script.dart';
import 'desktop/project_rebuild_script.dart';
import 'desktop/iphone_build_terminal.dart';
import 'desktop/iphone_command_center.dart';
import 'desktop/iphone_device_log_stream.dart';
import 'desktop/ios_terminal_recipe_service.dart';
import 'desktop/android_aab_export.dart';
import 'desktop/android_apk_export.dart';
import 'desktop/android_export_prefs.dart';
import 'desktop/android_export_tab.dart';
import 'desktop/external_terminal_install_queue.dart';
import 'desktop/job_retry.dart';
import 'desktop/build_output_info_sheet.dart';
import 'desktop/deploy_backlog_sheet.dart';
import 'desktop/deploy_backlog_service.dart';
import 'desktop/deploy_queue_runner.dart';
import 'desktop/ui_nag_prefs.dart';
import 'desktop/unified_scan_coordinator.dart';
import 'desktop/update_all_apps_strip.dart';
import 'desktop/build_shortcut.dart';
import 'desktop/build_shortcuts_runner.dart';
import 'desktop/build_shortcuts_store.dart';
import 'desktop/build_shortcuts_screen.dart';
import 'desktop/build_shortcuts_strip.dart';
import 'desktop/build_shortcuts_window_launcher.dart';
import 'desktop/android_device_probe.dart';
import 'desktop/deploy_tab_guard.dart';
import 'desktop/deploy_track_store.dart';
import 'desktop/terminal_only_build_policy.dart';
import 'desktop/build_routing_settings_sheet.dart';
import 'desktop/crash_session_tracker.dart';
import 'desktop/job_drawer.dart';
import 'desktop/jobs.dart';
import 'desktop/launcher_ipc.dart';
import 'desktop/linked_scripts.dart';
import 'desktop/mac_apps.dart';
import 'desktop/mac_apps_tab.dart';
import 'desktop/project_build_health_sheet.dart';
import 'desktop/project_discovery_snapshot.dart';
import 'desktop/mac_app_launcher_screen.dart';
import 'desktop/mac_app_store.dart';
import 'desktop/mac_diagnostics.dart';
import 'desktop/mac_diagnostics_sheet.dart';
import 'desktop/mac_iphone_link_context_sheet.dart';
import 'desktop/mac_storage_hogs_sheet.dart';
import 'desktop/manual_folder_links.dart';
import 'desktop/memory_safe_mode.dart';
import 'desktop/ui/safe_bottom_sheet.dart';
import 'desktop/models.dart';
import 'desktop/native_apple_build.dart';
import 'desktop/onboarding.dart';
import 'desktop/project_store.dart';
import 'desktop/latest_ios_retry_source.dart';
import 'desktop/recovery_prefs.dart';
import 'desktop/running_mac_apps.dart';
import 'desktop/scan_refresh_coordinator.dart';
import 'desktop/self_build_prefs.dart';
import 'desktop/self_build_version_check.dart';
import 'desktop/device_diagnose_panel.dart';
import 'desktop/last_known_iphone_per_project.dart';
import 'desktop/reinstall_choice_prefs.dart';
import 'desktop/sibling_install_prefs.dart';
import 'desktop/sibling_install_safety_sheet.dart';
import 'desktop/silent_log.dart';
import 'desktop/source_roots.dart';
import 'desktop/system_pressure_probe.dart';
import 'l10n/app_language_mode.dart';
import 'l10n/delete_fix_strings.dart';
import 'l10n/locale_controller.dart';
import 'desktop/phone_diagnostics.dart';
import 'desktop/pinned.dart';
import 'desktop/services.dart';

class DesktopHomeScreen extends StatefulWidget {
  const DesktopHomeScreen({super.key});

  @override
  State<DesktopHomeScreen> createState() => _DesktopHomeScreenState();
}

class _DesktopHomeScreenState extends State<DesktopHomeScreen>
    with WidgetsBindingObserver {
  static const MethodChannel _integrationLinkChannel = MethodChannel(
    'dev.rogan.deletefix/integration_link',
  );
  final TextEditingController _searchController = TextEditingController();
  final DeviceCtl _ctl = const DeviceCtl();

  List<_IosDevice> _devices = <_IosDevice>[];
  String? _selectedDeviceId;
  bool _selectedDeviceWasUserChosen = false;
  List<InstalledIosApp> _apps = <InstalledIosApp>[];
  bool _loadingDevices = false;
  bool _loadingApps = false;
  // Re-entrancy guard for the 「앱 update하기」 → 「목록보기」 sheet.
  // The sheet's pre-open scan can take a few seconds; without this, every
  // tap during the wait spawns a duplicate window.
  bool _deployBacklogSheetOpening = false;
  bool _showOnlyDevApps = true;
  String _query = '';

  /// Listing phones via `devicectl list devices`.
  String? _toolError;

  /// `device info apps` only — keeps device picker usable when this flakes.
  String? _appsLoadError;

  /// Last successful app inventory for the selected CoreDevice id.
  bool _appsInventoryOk = false;
  String? _appsInventoryDeviceId;
  final Set<String> _busyBundleIds = <String>{};
  final Set<String> _busyIphoneProjectRoots = <String>{};
  String? _focusedIphoneRootPath;

  List<DeviceFile> _phoneCrashes = <DeviceFile>[];
  bool _loadingCrashes = false;
  bool _isDragging = false;
  bool _drawerExpanded = false;
  bool _showOnboarding = false;
  bool _pulseDropZone = false;
  bool _refreshingAll = false;
  bool _autoIphoneUpdateRunning = false;
  DeleteFixUpdateRequest? _pendingOnlyChatUpdateRequest;
  String? _autoIphoneUpdateDeviceId;
  DateTime? _autoIphoneUpdateProjectScanAt;
  DateTime? _lastAutoIphoneUpdateCheck;
  final StorageGuardCapacity _storageCapacity = StorageGuardCapacity();
  bool _storageCapacityRefreshing = false;
  bool _storageCapacityReadyPending = false;
  bool _aiInstallReconcileRunning = false;
  bool _aiInstallConfirmationVisible = false;
  String? _lastAiInstallPromptFingerprint;

  /// Mirrors [RecoveryPrefs.getShowWirelessIosDevices]; menu + device filter.
  bool _showWirelessIosDevices = false;

  /// Shown when CoreDevice returns paired phones but none pass USB-first rules.
  String? _deviceEligibilityHint;
  DateTime? _devicesAt;
  DateTime? _appsAt;
  Timer? _relativeTimeTicker;
  Timer? _deviceDiscoveryTicker;
  DateTime? _lastAutomaticTunnelWarmup;
  bool _hasBeenResumed = false;
  _TopTab _tab = _TopTab.iphone;

  /// Shown in the app bar — comes from PackageInfo (build_release.sh sets build-number).
  String? _packageLabel;
  final GlobalKey _dropZoneKey = GlobalKey();
  final PhoneDiagnosticsService _diag = PhoneDiagnosticsService();
  final DeviceConnectionMonitor _deviceLink = DeviceConnectionMonitor.instance;

  /// Hit-test region for "drop here to install" (device banner + blue strip).
  final GlobalKey _topInstallDropAreaKey = GlobalKey();
  final Map<String, GlobalKey> _cardKeys = <String, GlobalKey>{};

  /// CoreDevice (`devicectl`) stalls when several heavy calls overlap. Logs
  /// showed duplicate `devicectl_apps_list_stall` at the same timestamp —
  /// coalesce concurrent device/app refreshes onto one in-flight future.
  Future<void>? _devicesRefreshGate;
  Future<void>? _appsRefreshGate;

  GlobalKey _keyForCard(String bundleId) =>
      _cardKeys.putIfAbsent(bundleId, GlobalKey.new);

  void _onLinkedScriptsChanged() {
    if (mounted) setState(() {});
  }

  void _onManualFoldersChanged() {
    if (mounted) setState(() {});
  }

  void _onMemorySafeModeChanged() {
    if (!mounted) return;
    setState(() {});
    final String? id = _selectedDeviceId;
    if (id != null && _diag.isPolling) {
      _diag.stop();
      _diag.start(id);
    }
  }

  void _onDeviceLinkChanged() {
    if (!mounted) return;
    if (!_deviceLink.isConnected) _lastAiInstallPromptFingerprint = null;
    setState(() {});
    unawaited(_reconcileAiIosInstallPreferences());
    unawaited(_autoUpdateConnectedIphone(trigger: 'device-link-changed'));
  }

  void _onSimulatorModeChanged() {
    if (!mounted) return;
    setState(() {});
    if (IosSimulatorModeController.instance.active) {
      _diag.stop();
      unawaited(_applySimulatorModeUi());
    } else {
      unawaited(_refreshDevices());
    }
  }

  Future<void> _applySimulatorModeUi() async {
    if (!mounted) return;
    setState(() {
      _loadingDevices = false;
      _devices = <_IosDevice>[];
      _selectedDeviceId = null;
      _toolError = null;
      _deviceEligibilityHint = null;
      _apps = <InstalledIosApp>[];
      _appsInventoryOk = false;
      _appsLoadError =
          '시뮬 모드 — 폰(devicectl) 앱 목록을 쓰지 않아요. '
          '소스·앱 카드에서 빌드·실행하세요.';
    });
    _deviceLink.configure(deviceId: null);
  }

  bool get _iosTargetReadyForBuild => IosSimulatorModeController.instance.active
      ? IosSimulatorModeController.instance.hasSimulatorTarget
      : _selectedDeviceId != null;

  String? _iphoneTabTargetDeviceId() {
    if (IosSimulatorModeController.instance.active) {
      return IosSimulatorModeController.instance.selectedSimulatorId;
    }
    return _selectedDeviceId;
  }

  void _onJobControllerForDeviceLink() {
    _deviceLink.setPaused(JobController.instance.suspendBackgroundDevicectl);
    if (mounted) {
      if (_storageCapacityReadyPending) {
        unawaited(_onStorageCapacityReady());
      } else {
        unawaited(
          _autoUpdateConnectedIphone(trigger: 'job-contention-changed'),
        );
      }
    }
  }

  void _syncDeviceLinkMonitor() {
    if (deleteFixHotReloadSafeSession) return;
    final String? id = _selectedDeviceId;
    if (id == null) {
      _deviceLink.configure(deviceId: null);
      return;
    }
    _deviceLink.configure(deviceId: id, deviceName: _deviceDisplayName(id));
    _deviceLink.reportFromDeviceList(
      selectedId: id,
      selectedName: _deviceDisplayName(id),
      devices: _devices.map(
        ((_IosDevice d) =>
            (id: d.identifier, tunnelReady: d.isTunnelConnected)),
      ),
    );
    unawaited(_autoUpdateConnectedIphone(trigger: 'device-list-sync'));
  }

  void _selectIphoneDevice(String id) {
    if (_selectedDeviceId == id) {
      _selectedDeviceWasUserChosen = true;
      return;
    }
    setState(() {
      _selectedDeviceId = id;
      _selectedDeviceWasUserChosen = true;
      _apps = <InstalledIosApp>[];
      _appsAt = null;
      _appsInventoryOk = false;
      _appsInventoryDeviceId = null;
      _autoIphoneUpdateDeviceId = null;
    });
    unawaited(_autoUpdateConnectedIphone(trigger: 'device-selected'));
  }

  Future<void> _autoUpdateConnectedIphone({
    required String trigger,
    Set<String>? capacityKeys,
  }) async {
    final DeleteFixUpdateRequest? pendingRequest =
        _pendingOnlyChatUpdateRequest;
    final bool explicitRequest = pendingRequest != null;
    void reportRequestStatus(String message) {
      if (!explicitRequest || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 8)),
      );
    }

    if (deleteFixHotReloadSafeSession ||
        !mounted ||
        _aiInstallConfirmationVisible ||
        _autoIphoneUpdateRunning ||
        _storageCapacityRefreshing) {
      reportRequestStatus(
        'iPhone 업데이트 요청을 실행하지 못했어요. Delete Fix에서 진행 중인 작업을 확인해 주세요.',
      );
      return;
    }
    final List<_IosDevice> connectedDevices = _devices
        .where((d) => d.isTunnelConnected)
        .toList();
    if (connectedDevices.isEmpty) {
      _autoIphoneUpdateDeviceId = null;
      reportRequestStatus('연결된 iPhone을 기다리는 중이에요. 연결되면 요청한 앱만 자동 업데이트합니다.');
      return;
    }
    final List<_IosDevice> usbDevices = connectedDevices
        .where((d) => d.isUsbTransport)
        .toList();
    final List<_IosDevice> wirelessDevices = connectedDevices
        .where((d) => !d.isUsbTransport)
        .toList();
    final _IosDevice? selected = connectedDevices
        .where((d) => d.identifier == _selectedDeviceId)
        .firstOrNull;
    final _IosDevice? device =
        selected != null &&
            (selected.isUsbTransport || _selectedDeviceWasUserChosen)
        ? selected
        : usbDevices.length == 1
        ? usbDevices.single
        : usbDevices.isEmpty && wirelessDevices.length == 1
        ? wirelessDevices.single
        : null;
    if (device == null) {
      reportRequestStatus(
        '대상 iPhone을 하나로 확인하지 못했어요. Delete Fix에서 기기를 선택하면 요청한 앱만 업데이트합니다.',
      );
      return;
    }
    if (!device.isUsbTransport && !_showWirelessIosDevices) {
      reportRequestStatus('무선 iPhone 연결 설정을 기다리는 중이에요. 연결이 준비되면 요청한 앱만 확인합니다.');
      return;
    }
    final String id = device.identifier;
    if (_loadingApps || !_appsInventoryOk || _appsInventoryDeviceId != id) {
      reportRequestStatus('iPhone 앱 목록을 확인하는 중이에요. 확인되면 요청한 앱만 업데이트합니다.');
      return;
    }
    if (ProjectStore.instance.scanning ||
        ProjectStore.instance.scannedAt == null) {
      reportRequestStatus('앱 프로젝트 검색이 끝나기를 기다리는 중이에요.');
      return;
    }
    final DateTime projectScanAt = ProjectStore.instance.scannedAt!;
    if (_autoIphoneUpdateProjectScanAt != projectScanAt) {
      _autoIphoneUpdateProjectScanAt = projectScanAt;
      _autoIphoneUpdateDeviceId = null;
    }
    if (!explicitRequest && _autoIphoneUpdateDeviceId == id) return;
    if (DeployQueueRunner.isRunning ||
        JobController.instance.hasRunningIosHeavyContention) {
      reportRequestStatus('iPhone의 다른 빌드·설치 작업이 끝나면 요청을 이어갑니다.');
      return;
    }
    final DateTime now = DateTime.now();
    if (!explicitRequest &&
        _lastAutoIphoneUpdateCheck != null &&
        now.difference(_lastAutoIphoneUpdateCheck!) <
            const Duration(minutes: 1)) {
      return;
    }
    _lastAutoIphoneUpdateCheck = now;

    _autoIphoneUpdateRunning = true;
    try {
      if (!mounted ||
          DeployQueueRunner.isRunning ||
          JobController.instance.hasRunningIosHeavyContention) {
        reportRequestStatus('iPhone의 다른 빌드·설치 작업이 시작되어 요청을 대기 중이에요.');
        return;
      }

      final DeployBacklogService backlog = DeployBacklogService.instance;
      // refresh() is intentionally a no-op while another scan owns the service;
      // don't read that scan's stale rows and mark this device up to date.
      if (backlog.scanning) {
        reportRequestStatus('업데이트 후보를 확인 중이에요. 확인이 끝나면 요청을 이어갑니다.');
        return;
      }
      await backlog.refresh(
        projects: ProjectStore.instance.projects,
        iphoneApps: _apps,
      );
      if (!mounted ||
          _selectedDeviceId != id ||
          !_appsInventoryOk ||
          _appsInventoryDeviceId != id) {
        reportRequestStatus('iPhone 앱 목록이 갱신되는 중이에요. 갱신 후 요청을 이어갑니다.');
        return;
      }
      final Set<String> aiInstallRoots = (await IosInstallPreferences.load())
          .map((IosInstallPreference app) => app.projectRoot)
          .toSet();
      final DeleteFixUpdateSelection? requestSelection = explicitRequest
          ? DeleteFixUpdateSelection.resolve(
              request: pendingRequest,
              candidates: backlog.allEntries,
              protectedProjectRoots: aiInstallRoots,
            )
          : null;
      final List<DeployBacklogEntry> updates = explicitRequest
          ? requestSelection!.entries
                .where(
                  (e) =>
                      capacityKeys == null ||
                      capacityKeys.contains(StorageGuardCapacity.key(e, id)),
                )
                .toList()
          : backlog.needsDeployEntries
                .where(
                  (e) =>
                      e.selected &&
                      e.shouldAutoUpdateInstalledIphone &&
                      !aiInstallRoots.contains(e.projectRoot) &&
                      (capacityKeys == null ||
                          capacityKeys.contains(
                            StorageGuardCapacity.key(e, id),
                          )),
                )
                .toList();
      await _storageCapacity.cancelSatisfied(backlog.allEntries, id);
      final Set<String> waiting = await _storageCapacity.waitingKeys();
      updates.removeWhere(
        (entry) => waiting.contains(StorageGuardCapacity.key(entry, id)),
      );
      final bool requestWaitingForCapacity =
          explicitRequest &&
          requestSelection!.entries.any((entry) {
            final String key = StorageGuardCapacity.key(entry, id);
            return waiting.contains(key) ||
                (capacityKeys != null && !capacityKeys.contains(key));
          });
      if (updates.isEmpty) {
        if (explicitRequest) {
          final List<String> reasons = <String>[
            if (requestSelection!.notFound.isNotEmpty)
              '찾지 못함: ${requestSelection.notFound.join(', ')}',
            if (requestSelection.ambiguous.isNotEmpty)
              '이름이 겹침: ${requestSelection.ambiguous.join(', ')}',
            if (requestSelection.blocked.isNotEmpty)
              '기기 설치 버전·앱별 보류 설정 때문에 차단: ${requestSelection.blocked.join(', ')}',
          ];
          reportRequestStatus(
            requestWaitingForCapacity
                ? '저장 공간 조건을 기다리고 있어요. 조건이 충족되면 요청한 앱 업데이트를 자동으로 이어갑니다.'
                : reasons.isEmpty
                ? '요청한 앱에 설치 가능한 새 버전이 없거나 저장 공간 조건을 기다리고 있어요.'
                : '요청한 앱을 업데이트하지 않았어요. ${reasons.join(' · ')}',
          );
          await SilentLog.info(
            'only_chat_ios_update_request_not_run',
            'requested=${pendingRequest.appNames.join('|')} ${reasons.join('; ')}',
          );
          if (!requestWaitingForCapacity) {
            _pendingOnlyChatUpdateRequest = null;
          }
        }
        _autoIphoneUpdateDeviceId = id;
        final List<DeployBacklogEntry> staleSources = backlog.needsDeployEntries
            .where((e) => e.sourceVersionBehindDevice)
            .toList();
        for (final DeployBacklogEntry entry in staleSources) {
          await SilentLog.info(
            'iphone_auto_update_blocked_stale_source',
            'project=${entry.projectRoot} bundle=${entry.bundleId ?? "unknown"} '
                'source=${entry.localVersion} installed=${entry.deviceVersion}; '
                'install skipped to prevent downgrade; source version/build needs reconciliation',
          );
        }
        if (explicitRequest && staleSources.isNotEmpty && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 8),
              content: Text(
                '업데이트 보류: 요청한 앱 중 Mac 소스가 iPhone보다 낮은 앱 '
                '${staleSources.length}개가 있어 다운그레이드를 방지했습니다. '
                '앱 목록에서 소스 버전을 확인해 주세요.',
              ),
            ),
          );
        }
        return;
      }
      _autoIphoneUpdateDeviceId = id;
      await SilentLog.info(
        'iphone_auto_update_started',
        'trigger=$trigger device=$id pending=${updates.length}'
            '${explicitRequest ? ' requested=${pendingRequest.appNames.join('|')}' : ''}',
      );
      final DeployQueueRunReport report = await DeployQueueRunner.runSelected(
        entries: updates,
        iphoneDeviceId: id,
        iphoneDeviceName: device.name,
        launchIphoneAfter: false,
        automaticIphoneUpdate: true,
      );
      await SilentLog.info(
        'iphone_auto_update_finished',
        'device=$id ${report.message}',
      );
      if (explicitRequest &&
          report.attempted > 0 &&
          !requestWaitingForCapacity) {
        _pendingOnlyChatUpdateRequest = null;
      }
      if (explicitRequest &&
          (requestSelection!.notFound.isNotEmpty ||
              requestSelection.ambiguous.isNotEmpty ||
              requestSelection.blocked.isNotEmpty)) {
        reportRequestStatus(
          '가능한 앱 업데이트를 실행했어요. 나머지 요청은 후보 확인이 필요해요: '
          '${<String>[if (requestSelection.notFound.isNotEmpty) '찾지 못함 ${requestSelection.notFound.join(', ')}', if (requestSelection.ambiguous.isNotEmpty) '이름이 겹침 ${requestSelection.ambiguous.join(', ')}', if (requestSelection.blocked.isNotEmpty) '업데이트 조건 미충족 ${requestSelection.blocked.join(', ')}'].join(' · ')}',
        );
      }
      if (mounted && report.failed > 0) {
        await _showAutoIphoneUpdateProblem(
          detail: report.message,
          title: 'iPhone 자동 업데이트 실패',
        );
      } else if (mounted && report.skipped > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 8),
            content: Text(
              'iPhone 자동 업데이트 ${report.skipped}개가 대기 또는 건너뛰기 상태예요. '
              '작업 서랍에서 용량·연결·중복 시도 사유를 확인해 주세요.',
            ),
          ),
        );
      }
    } catch (e, stackTrace) {
      unawaited(
        SilentLog.error(
          'iphone_auto_update_failed',
          e,
          stackTrace: stackTrace,
          context: <String, Object?>{'device': id},
          pushFailureRecord: false,
        ),
      );
      if (mounted) {
        await _showAutoIphoneUpdateProblem(
          detail: e.toString(),
          title: 'iPhone 자동 업데이트 오류',
        );
      }
    } finally {
      _autoIphoneUpdateRunning = false;
      if (_storageCapacityReadyPending) unawaited(_onStorageCapacityReady());
      unawaited(_reconcileAiIosInstallPreferences());
    }
  }

  Future<void> _reconcileAiIosInstallPreferences() async {
    if (deleteFixHotReloadSafeSession ||
        !mounted ||
        _aiInstallReconcileRunning ||
        !_deviceLink.isConnected ||
        _loadingApps ||
        !_appsInventoryOk ||
        _appsInventoryDeviceId != _selectedDeviceId ||
        _selectedDeviceId == null) {
      return;
    }
    final String deviceId = _selectedDeviceId!;
    _aiInstallReconcileRunning = true;
    try {
      final List<IosInstallPreference> preferences =
          await IosInstallPreferences.load();
      if (preferences.isEmpty) return;
      await UnifiedScanCoordinator.instance.refresh(
        refreshDeployBacklog: true,
        iphoneApps: _apps,
      );
      if (!mounted ||
          _selectedDeviceId != deviceId ||
          !_deviceLink.isConnected ||
          !_appsInventoryOk ||
          _appsInventoryDeviceId != deviceId) {
        return;
      }

      final List<DeployBacklogEntry> entries =
          DeployBacklogService.instance.allEntries;
      final Map<String, InstalledIosApp> installed = <String, InstalledIosApp>{
        for (final InstalledIosApp app in _apps) app.bundleIdentifier: app,
      };
      final List<DeployBacklogEntry> actions = <DeployBacklogEntry>[];
      final List<String> labels = <String>[];
      for (final IosInstallPreference preference in preferences) {
        final DeployBacklogEntry? entry = entries
            .where(
              (DeployBacklogEntry e) =>
                  e.platform == DeployPlatform.iphone &&
                  e.projectRoot == preference.projectRoot &&
                  e.bundleId == preference.bundleId,
            )
            .firstOrNull;
        if (entry == null || entry.excluded) continue;
        final InstalledIosApp? installedApp = installed[preference.bundleId];
        var action = '';
        if (installedApp == null) {
          action = '설치';
        } else if (isComparableDeployVersion(entry.localVersion) &&
            isComparableDeployVersion(installedApp.version) &&
            compareDeployVersions(entry.localVersion, installedApp.version) >=
                0 &&
            (compareDeployVersions(entry.localVersion, installedApp.version) >
                    0 ||
                entry.hasConfirmedUpdate)) {
          action = '업데이트 ${installedApp.version} → ${entry.localVersion}';
        }
        if (action.isEmpty) continue;
        entry.selected = true;
        actions.add(entry);
        labels.add('${preference.name} · $action');
      }
      if (actions.isEmpty) return;
      if (DeployQueueRunner.isRunning ||
          _autoIphoneUpdateRunning ||
          JobController.instance.hasRunningIosCoreDeviceContention) {
        return;
      }
      final String fingerprint =
          '$deviceId\n${labels.join('\n')}\n${_apps.map((app) => '${app.bundleIdentifier}:${app.version}').join('|')}';
      if (_lastAiInstallPromptFingerprint == fingerprint) return;
      _lastAiInstallPromptFingerprint = fingerprint;

      _aiInstallConfirmationVisible = true;
      final bool confirmed;
      try {
        confirmed =
            await showDialog<bool>(
              context: context,
              builder: (BuildContext dialogContext) => AlertDialog(
                title: const Text('AI 채팅에 요청한 iPhone 앱'),
                content: Text(
                  '연결된 iPhone의 설치 목록을 확인했어요. 현재 Mac의 Delete Fix 소스를 기준으로 다음 작업을 진행할까요?\n\n${labels.join('\n')}',
                ),
                actions: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: const Text('나중에'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    child: const Text('진행'),
                  ),
                ],
              ),
            ) ??
            false;
      } finally {
        _aiInstallConfirmationVisible = false;
      }
      if (!confirmed ||
          !mounted ||
          _selectedDeviceId != deviceId ||
          !_deviceLink.isConnected ||
          !_appsInventoryOk ||
          _appsInventoryDeviceId != deviceId) {
        if (!confirmed) {
          unawaited(
            _autoUpdateConnectedIphone(
              trigger: 'ai-install-confirmation-declined',
            ),
          );
        }
        return;
      }
      final DeployQueueRunReport report = await DeployQueueRunner.runSelected(
        entries: actions,
        iphoneDeviceId: deviceId,
        iphoneDeviceName: _deviceDisplayName(deviceId),
        launchIphoneAfter: false,
      );
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(report.message)));
      }
      unawaited(
        _autoUpdateConnectedIphone(trigger: 'ai-install-confirmation-finished'),
      );
    } catch (error, stackTrace) {
      await SilentLog.error(
        'ai_ios_install_preference_reconcile_failed',
        '$error\n$stackTrace',
      );
    } finally {
      _aiInstallReconcileRunning = false;
    }
  }

  Future<void> _onStorageCapacityReady() async {
    if (!mounted) return;
    if (_storageCapacityRefreshing ||
        _autoIphoneUpdateRunning ||
        DeployQueueRunner.isRunning ||
        JobController.instance.hasRunningIosCoreDeviceContention) {
      _storageCapacityReadyPending = true;
      return;
    }
    _storageCapacityReadyPending = false;
    _storageCapacityRefreshing = true;
    _autoIphoneUpdateDeviceId = null;
    _lastAutoIphoneUpdateCheck = null;
    Set<String> keys = {};
    try {
      keys = await _storageCapacity.readyKeys();
      if (keys.isEmpty) return;
      await SilentLog.info(
        'storage_guard_capacity_ready',
        'Rechecking deferred iPhone builds.',
      );
      await _refreshDevices();
      await UnifiedScanCoordinator.instance.refresh(
        scanProjects: true,
        scanMacApps: false,
        force: true,
      );
    } catch (error) {
      await SilentLog.info('storage_guard_capacity_retry_error', '$error');
      return;
    } finally {
      _storageCapacityRefreshing = false;
    }
    if (!mounted) return;
    _autoIphoneUpdateDeviceId = null;
    _lastAutoIphoneUpdateCheck = null;
    await _autoUpdateConnectedIphone(
      trigger: 'storage-capacity-ready',
      capacityKeys: keys,
    );
    if (_storageCapacityReadyPending) unawaited(_onStorageCapacityReady());
  }

  Future<void> _showAutoIphoneUpdateProblem({
    required String title,
    required String detail,
  }) async {
    if (!mounted) return;
    final bool openBacklog =
        await showDialog<bool>(
          context: context,
          builder: (BuildContext dialogContext) => AlertDialog(
            icon: Icon(Icons.error_outline_rounded, color: Colors.red.shade700),
            title: Text(title, style: TextStyle(color: Colors.red.shade800)),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(detail),
                  const SizedBox(height: 12),
                  const Text(
                    '새 버전 설치는 확인되지 않았습니다. 작업 서랍에서 원인을 확인하고 다시 시도할 수 있어요.',
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('닫기'),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.red.shade700,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                icon: const Icon(Icons.build_circle_outlined),
                label: const Text('iPhone 대기열 열기'),
              ),
            ],
          ),
        ) ??
        false;
    if (openBacklog && mounted) {
      await _openDeployBacklogSheet(platform: DeployPlatform.iphone);
    }
  }

  String? _deviceDisplayName(String deviceId) {
    for (final _IosDevice d in _devices) {
      if (d.identifier == deviceId) return d.name;
    }
    return _deviceLink.deviceName;
  }

  bool get _selectedDeviceHasWirelessTunnel {
    final String? id = _selectedDeviceId;
    if (id == null) return false;
    return _devices.any(
      (_IosDevice d) =>
          d.identifier == id && d.isTunnelConnected && !d.isUsbTransport,
    );
  }

  /// Defers first `devicectl` burst slightly when memory-safe mode is on.
  void _scheduleInitialPhoneBootstrap() {
    if (MemorySafeModeController.instance.active) {
      Future<void>.delayed(const Duration(seconds: 6), () {
        if (mounted) unawaited(_bootstrapDevicesScan());
      });
    } else {
      unawaited(_bootstrapDevicesScan());
    }
  }

  Future<void> _consumeDeleteFixPendingUrl() async {
    try {
      final String? url = await _integrationLinkChannel.invokeMethod<String>(
        'takePendingURL',
      );
      if (url != null) await _handleDeleteFixIntegrationUrl(url);
    } on PlatformException catch (error) {
      unawaited(SilentLog.info('deletefix_integration_link_error', error.code));
    } on MissingPluginException {
      // The integration channel is available only in the native macOS runner.
    }
  }

  Future<void> _handleDeleteFixIntegrationUrl(String rawUrl) async {
    try {
      await _integrationLinkChannel.invokeMethod<String>('takePendingURL');
    } on PlatformException {
      // Keep handling the delivered URL even if pending-state cleanup fails.
    } on MissingPluginException {
      // The macOS runner provides this channel.
    }
    final Uri? uri = Uri.tryParse(rawUrl);
    final String apps = uri?.queryParameters['apps']?.trim() ?? '';
    if (uri?.scheme != 'deletefix' || uri?.host != 'ios-update' || !mounted) {
      return;
    }
    final DeleteFixUpdateRequest? request = DeleteFixUpdateRequest.parse(apps);
    if (request == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Only Chat에서 받은 앱 목록이 올바르지 않아 업데이트를 시작하지 않았어요.'),
        ),
      );
      return;
    }
    final List<String> mergedNames = <String>{
      ...?_pendingOnlyChatUpdateRequest?.appNames,
      ...request.appNames,
    }.toList(growable: false);
    final DeleteFixUpdateRequest? mergedRequest = DeleteFixUpdateRequest.parse(
      mergedNames.join(','),
    );
    if (mergedRequest == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('기존 업데이트 요청까지 합치면 앱 목록이 너무 커져 새 요청을 보류했어요.'),
        ),
      );
      return;
    }
    _pendingOnlyChatUpdateRequest = mergedRequest;
    unawaited(
      _autoUpdateConnectedIphone(trigger: 'only-chat-explicit-request'),
    );
  }

  Future<void> _toggleMemorySafeMode() async {
    final MemorySafeModeController m = MemorySafeModeController.instance;
    await m.setUserPreferred(!m.active);
  }

  @override
  void initState() {
    super.initState();
    if (Platform.isMacOS) {
      _integrationLinkChannel.setMethodCallHandler((MethodCall call) async {
        if (call.method == 'openURL' && call.arguments is String) {
          await _handleDeleteFixIntegrationUrl(call.arguments as String);
        }
      });
      unawaited(_consumeDeleteFixPendingUrl());
    }
    WidgetsBinding.instance.addObserver(this);
    ScanRefreshCoordinator.instance.start();
    _searchController.addListener(() {
      if (mounted) {
        setState(() => _query = _searchController.text.trim().toLowerCase());
      }
    });
    PinnedApps.instance.load();
    PinnedApps.instance.addListener(_onPinChanged);
    LinkedScripts.instance.addListener(_onLinkedScriptsChanged);
    ManualFolderLinks.instance.addListener(_onManualFoldersChanged);
    MemorySafeModeController.instance.addListener(_onMemorySafeModeChanged);
    if (!deleteFixHotReloadSafeSession) {
      _deviceLink.addListener(_onDeviceLinkChanged);
      DeviceLinkSelfHealCoordinator.instance.attach(
        monitor: _deviceLink,
        refreshDevices: _refreshDevices,
        showSnackKo: (String msg) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(behavior: SnackBarBehavior.floating, content: Text(msg)),
          );
        },
      );
      JobController.instance.addListener(_onJobControllerForDeviceLink);
    }
    unawaited(LinkedScripts.instance.load());
    unawaited(ManualFolderLinks.instance.load());
    unawaited(BuildShortcutsStore.instance.load());
    // Failure log: version-bump stale + persist install/build errors.
    FailureLogStore.instance.addListener(_onFailureLogChanged);
    ProjectStore.instance.addListener(_onProjectStoreChanged);
    AndroidExportPrefs.instance.addListener(_onAndroidExportPrefsChanged);
    unawaited(AndroidExportPrefs.instance.load());
    JobRetryHub.handler = _runJobRetry;
    AutoUpdateRepairBridge.instance.start();
    JobController.instance.attachRestoredRetryActions();
    RunningAppsService.instance.start();
    MacStorageHogsSheetHost.register(_openMacStorageHogs);
    if (Platform.isMacOS) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_registerLauncherIpc());
        unawaited(
          _storageCapacity.start(
            _onStorageCapacityReady,
            onError: (error) {
              unawaited(
                SilentLog.info('storage_guard_capacity_watch_error', '$error'),
              );
            },
          ),
        );
      });
    }
    _checkOnboarding();
    IosSimulatorModeController.instance.addListener(_onSimulatorModeChanged);
    unawaited(
      IosSimulatorModeController.instance.load().then((_) {
        if (!mounted) return;
        if (IosSimulatorModeController.instance.active) {
          unawaited(_applySimulatorModeUi());
        }
      }),
    );
    if (!deleteFixHotReloadSafeSession) _scheduleInitialPhoneBootstrap();
    unawaited(
      UnifiedScanCoordinator.instance.refresh(
        scanProjects: true,
        scanMacApps: true,
      ),
    );
    // Re-render relative timestamps occasionally without repainting the whole
    // home screen every second. Live job rows have their own lighter tickers.
    _relativeTimeTicker = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted) setState(() {});
    });
    if (!deleteFixHotReloadSafeSession) {
      _deviceDiscoveryTicker = Timer.periodic(const Duration(minutes: 1), (_) {
        final bool autoUpdatePending =
            _selectedDeviceId == null ||
            _autoIphoneUpdateDeviceId != _selectedDeviceId;
        if (!mounted ||
            (_tab != _TopTab.iphone && !autoUpdatePending) ||
            _loadingDevices ||
            JobController.instance.hasRunningIosCoreDeviceContention) {
          return;
        }
        unawaited(_refreshDevices(automatic: true));
      });
    }
    unawaited(_loadPackageLabel());
  }

  Future<void> _bootstrapDevicesScan() async {
    await _loadWirelessIosPref();
    if (!mounted) return;
    await _refreshDevices();
  }

  Future<void> _loadWirelessIosPref() async {
    try {
      final bool v = await RecoveryPrefs.getShowWirelessIosDevices();
      if (mounted) setState(() => _showWirelessIosDevices = v);
    } catch (_) {}
  }

  Future<void> _toggleWirelessIosDevices() async {
    final bool next = !_showWirelessIosDevices;
    await RecoveryPrefs.setShowWirelessIosDevices(next);
    if (!mounted) return;
    setState(() => _showWirelessIosDevices = next);
    await _refreshDevices();
  }

  /// USB 목록이 비었을 때 무선만 있는 경우 — 사용자가 명시적으로 무선 목록을 켭니다.
  Future<void> _enableWirelessDeviceList() async {
    await RecoveryPrefs.setShowWirelessIosDevices(true);
    await IosWirelessSetupProgress.markListEnabledOnce();
    if (!mounted) return;
    setState(() => _showWirelessIosDevices = true);
    await _refreshDevices();
  }

  bool _shouldOfferWirelessEnableButton() {
    if (_showWirelessIosDevices || _loadingDevices) return false;
    final String? h = _deviceEligibilityHint;
    return h != null && h.contains('무선');
  }

  String? _connectionModeBannerForSelection() {
    if (_selectedDeviceId == null || _devices.isEmpty) return null;
    for (final _IosDevice d in _devices) {
      if (d.identifier == _selectedDeviceId) {
        return d.isUsbTransport
            ? '연결 방식: USB 케이블 (wired) — 무선 경로와 다릅니다.'
            : '연결 방식: 무선 네트워크 — USB 케이블과 별개입니다.';
      }
    }
    return null;
  }

  String _deviceListFilterCaption() => _showWirelessIosDevices
      ? '목록 필터: USB 케이블 + 무선 기기'
      : '목록 필터: USB 케이블만 (무선 숨김)';

  String? _wirelessInstallHintForDropZone() {
    if (_selectedDeviceId == null || _devices.isEmpty) return null;
    for (final _IosDevice d in _devices) {
      if (d.identifier == _selectedDeviceId && !d.isUsbTransport) {
        return '선택된 기기는 무선 연결입니다. 드롭 설치·동기화는 USB보다 불안정할 수 있습니다.';
      }
    }
    return null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      // Disk discovery is foreground work. Stop before native window/app
      // teardown begins so a long Directory.list cannot hold Flutter's IO pool
      // open while the engine is shutting down. A resumed app refreshes via
      // ScanRefreshCoordinator.
      ProjectStore.instance.cancelActiveScan();
      MacAppStore.instance.cancelActiveScan();
    }
    if (state == AppLifecycleState.resumed) {
      _hasBeenResumed = true;
      ScanRefreshCoordinator.instance.onAppResumed();
      // Plugging in USB after switching back from Xcode/Finder often leaves the
      // picker stale until devicectl is polled again — refresh only when useful.
      if (!deleteFixHotReloadSafeSession &&
          _tab == _TopTab.iphone &&
          !_loadingDevices &&
          (_devices.isEmpty ||
              (_appsLoadError != null && _appsLoadError!.trim().isNotEmpty))) {
        unawaited(_refreshDevices(automatic: true));
      }
    } else if (state == AppLifecycleState.detached && _hasBeenResumed) {
      ProjectStore.instance.cancelActiveScan();
      MacAppStore.instance.cancelActiveScan();
      unawaited(
        CrashSessionTracker.instance.markPlannedExit(
          'normal_app_quit',
          onlyWhenIdle: true,
        ),
      );
      _deviceLink.disposeMonitor();
    }
  }

  @override
  void didHaveMemoryPressure() {
    unawaited(MemorySafeModeController.instance.onMemoryPressure());
  }

  Future<void> _loadPackageLabel() async {
    await AppBuildIdentity.instance.ensureLoaded();
    if (!mounted) return;
    setState(() => _packageLabel = AppBuildIdentity.instance.versionPlusBuild);
  }

  /// Explains how to know you're on the release build + where the app launcher is.
  void _showAboutBuildDialog() {
    final String label = _packageLabel ?? '불러오는 중…';
    showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('Delete Fix — 빌드 확인'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '현재 실행 중: $label',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              const Text(
                '이 번호가 바뀌면 scripts/build_release.sh 로 설치한 최신 앱을 '
                '실행 중인 것입니다.',
              ),
              const SizedBox(height: 12),
              const Text(
                '**오른쪽 아래 검은 배지**와 AppBar 푸터에 같은 이름·버전이 항상 보입니다. '
                '탭하면 버전이 복사됩니다. AI 답변 맨 아래 빌드 번호와 같으면 최신 앱입니다.',
              ),
              const SizedBox(height: 12),
              const Text(
                'flutter run -d macos 로 연 디버그 세션은 다른 실행 파일일 수 있어요. '
                '일상 사용은 /Applications/Delete Fix.app 을 여세요.',
              ),
              const SizedBox(height: 12),
              const Text(
                '앱 형식 런처: 상단 제목 옆 「앱 런처」 또는 더보기 메뉴의 '
                '「앱 형식으로 보기」.',
              ),
              const SizedBox(height: 12),
              const Text(
                'AI 채팅: 더보기 → 「AI 채팅」— 본인 API 키(Claude/Gemini/OpenAI)로 '
                '빌드 로그를 질문할 수 있어요. 대화는 약 30일 기기에 저장됩니다.',
                style: TextStyle(fontSize: 13, color: Colors.black87),
              ),
              const SizedBox(height: 12),
              const Text(
                '복구 자동 열기: 더보기 → 「복구 화면 자동 열기」— iOS 빌드 실패 시 '
                'Xcode·Runner·설정(⌘,)을 대신 엽니다. ⌘,는 손쉬운 사용 권한이 필요할 수 있어요.',
                style: TextStyle(fontSize: 13, color: Colors.black87),
              ),
              const SizedBox(height: 12),
              const Text(
                '로그에 "iOS … is not installed"가 나오면 Xcode → Settings → Platforms '
                '에서 해당 iOS 디바이스 지원을 설치해야 합니다. Delete Fix가 그 오류를 '
                '대신 없애 주지는 못합니다.',
                style: TextStyle(fontSize: 13, color: Colors.black54),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: label));
              if (ctx.mounted) Navigator.of(ctx).pop();
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('버전 문자열을 복사했어요.'),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            },
            child: const Text('버전 복사'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('확인'),
          ),
        ],
      ),
    );
  }

  void _openAiChat() {
    unawaited(() async {
      if (Platform.isMacOS) {
        await AiChatWindowLauncher.openSpec(AiChatWindowSpec());
        return;
      }
      if (!mounted) return;
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const AiChatScreen()));
    }());
  }

  void _openAiHistory() {
    unawaited(
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const AiHistoryScreen())),
    );
  }

  Future<void> _showRecoveryAutoOpenDialog() async {
    bool value = await RecoveryPrefs.getAutoOpenRecoveryUis();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) {
        return StatefulBuilder(
          builder:
              (BuildContext ctx2, void Function(void Function()) setLocal) {
                return AlertDialog(
                  title: const Text('복구 화면 자동 열기'),
                  content: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          'iOS 빌드가 CocoaPods 최소 버전 오류나 '
                          '「Xcode에 iOS 플랫폼 없음」으로 끝나면, '
                          'Delete Fix가 macOS의 `open`으로 Xcode나 '
                          'Runner.xcworkspace를 대신 열어 줍니다.',
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.35,
                            color: Colors.grey.shade800,
                          ),
                        ),
                        const SizedBox(height: 16),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('자동으로 열기'),
                          subtitle: const Text(
                            'Xcode 설정(⌘,)은 시스템 설정 → 개인정보 보호 및 보안 → '
                            '손쉬운 사용에서 이 앱을 허용해야 할 수 있습니다.',
                            style: TextStyle(fontSize: 12),
                          ),
                          value: value,
                          onChanged: (bool next) async {
                            await RecoveryPrefs.setAutoOpenRecoveryUis(next);
                            value = next;
                            setLocal(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                  actions: <Widget>[
                    FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('확인'),
                    ),
                  ],
                );
              },
        );
      },
    );
  }

  void _onFailureLogChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _quickCopyUnresolvedFailures() async {
    final String text = await AgentDiagnosticBundle.buildClipboardBundle(
      includeResolvedAndStale: false,
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    final int n = FailureLogStore.instance.openCount;
    final String? diagnosisLine = _diagnosisSummaryFromClipboard(text);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          diagnosisLine ??
              (n == 0
                  ? '미해결 실패 0건 — 자동 진단 + errors.log 번들을 복사했어요.'
                  : '미해결 $n건 + 자동 진단 번들을 복사했어요.'),
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
      ),
    );
  }

  /// First line from auto-diagnosis block in the copied bundle.
  String? _diagnosisSummaryFromClipboard(String text) {
    final RegExp re = RegExp(r'▌ 한 줄 요약: (.+?) \(');
    final RegExpMatch? m = re.firstMatch(text);
    return m != null ? '자동 진단: ${m.group(1)} · 클립보드에 복사됨' : null;
  }

  void _onPinChanged() {
    if (mounted) setState(() {});
  }

  void _onProjectStoreChanged() {
    if (!mounted) return;
    setState(() {});
    if (!ProjectStore.instance.scanning &&
        ProjectStore.instance.scannedAt != null) {
      unawaited(_autoUpdateConnectedIphone(trigger: 'project-scan-completed'));
    }
  }

  void _onAndroidExportPrefsChanged() {
    if (!mounted) return;
    if (!AndroidExportPrefs.instance.showAndroidTab &&
        _tab == _TopTab.android) {
      setState(() => _tab = _TopTab.iphone);
    } else {
      setState(() {});
    }
  }

  Future<void> _openAndroidApkTab() async {
    await AndroidExportPrefs.instance.setShowAndroidTab(true);
    if (!mounted) return;
    setState(() => _tab = _TopTab.android);
    _showSnack('Android 탭이 켜졌어요 — 상단 왼쪽 「Android」에서 카톡용 APK를 만들 수 있어요.');
  }

  Future<bool> _retryFailedJobForOnlyChat(String jobId) async {
    if (!mounted) return false;
    final Iterable<Job> matches = JobController.instance.jobs.where(
      (Job job) => job.id == jobId,
    );
    if (matches.length != 1) return false;
    final Job job = matches.single;
    final JobRetrySpec? spec = job.retrySpec;
    if (job.status != JobStatus.failed || spec == null) return false;
    if ((spec.kind == JobRetryKind.iosReinstall ||
            spec.kind == JobRetryKind.terminalInstall) &&
        (spec.deviceId ?? _selectedDeviceId) == null) {
      _showSnack('실패 작업을 찾았지만 선택된 iPhone이 없어 재빌드를 시작하지 않았어요.', isError: true);
      return false;
    }
    await _runJobRetry(spec);
    return true;
  }

  /// Uses the app's build/install handlers instead of replaying a saved shell
  /// command. iOS install retries refresh project discovery before dispatch.
  Future<void> _runJobRetry(JobRetrySpec spec) async {
    if (!mounted) return;
    setState(() => _drawerExpanded = true);
    final String? busyBid = spec.busyIosBundleId;
    if (busyBid != null) {
      setState(() => _busyBundleIds.add(busyBid));
    }
    try {
      // A failed job may have captured a path from an old project clone.
      // Refresh discovery before rebuilding so an explicit retry uses the
      // currently registered source for this bundle, never a stale terminal
      // working directory.
      JobRetrySpec effectiveSpec = spec;
      final bool sourceBuildRetry = spec.kind != JobRetryKind.installFromPath;
      if (sourceBuildRetry) {
        if ((spec.kind == JobRetryKind.iosReinstall ||
                spec.kind == JobRetryKind.terminalInstall) &&
            spec.bundleId?.isNotEmpty != true) {
          _showSnack('최신 소스를 확인할 번들 ID가 없어 재시도를 중단했어요.', isError: true);
          return;
        }
        final DateTime? previousScan = ProjectStore.instance.scannedAt;
        await ProjectStore.instance.rescan();
        if (!mounted) return;
        if (ProjectStore.instance.scannedAt == null ||
            ProjectStore.instance.scannedAt == previousScan) {
          _showSnack('프로젝트 최신 소스를 새로 확인하지 못해 재시도를 중단했어요.', isError: true);
          return;
        }
        final JobRetrySpec? rebound =
            spec.kind == JobRetryKind.iosReinstall ||
                spec.kind == JobRetryKind.terminalInstall
            ? await rebindIosRetryToLatestSource(
                spec,
                ProjectStore.instance.projects,
              )
            : await rebindBuildRetryToLatestSource(
                spec,
                ProjectStore.instance.projects,
              );
        if (rebound == null) {
          _showSnack('최신 등록 소스를 찾지 못해 재시도를 중단했어요.', isError: true);
          return;
        }
        effectiveSpec = rebound;
      }
      switch (spec.kind) {
        case JobRetryKind.iosReinstall:
          final String? deviceId = spec.deviceId ?? _selectedDeviceId;
          if (deviceId == null) {
            _showSnack('iPhone 기기를 먼저 선택해 주세요.', isError: true);
            return;
          }
          final InstallerPipeline pipeline = InstallerPipeline(
            deviceId: deviceId,
            deviceDisplayName:
                spec.deviceDisplayName ?? _iphoneDisplayNameForSelection(),
          );
          final bool ok = effectiveSpec.nativeIos
              ? await pipeline.rebuildNativeIosAndInstall(
                  projectRoot: effectiveSpec.projectRoot,
                  productNameGuess:
                      effectiveSpec.productNameGuess ??
                      effectiveSpec.subtitleHint,
                  bundleIdGuess: spec.bundleId,
                  launchAfter: true,
                  siblingBundleSuffix: spec.siblingBundleSuffix,
                  wirelessDeploy: spec.wirelessDeploy,
                )
              : await pipeline.rebuildAndInstall(
                  projectRoot: effectiveSpec.projectRoot,
                  bundleId: spec.bundleId ?? '',
                  launchAfter: true,
                  siblingBundleSuffix: spec.siblingBundleSuffix,
                  wirelessDeploy: spec.wirelessDeploy,
                );
          if (ok && mounted) await _refreshApps();
          break;
        case JobRetryKind.terminalInstall:
          final String? deviceId = spec.deviceId ?? _selectedDeviceId;
          if (deviceId == null) {
            _showSnack('iPhone 기기를 먼저 선택해 주세요.', isError: true);
            return;
          }
          await ExternalTerminalInstallQueue.enqueue(
            projectRoot: effectiveSpec.projectRoot,
            deviceId: deviceId,
            bundleId: spec.bundleId ?? '',
            deviceNameHint: spec.deviceDisplayName,
            siblingBundleSuffix: spec.siblingBundleSuffix,
          );
          break;
        case JobRetryKind.androidApkExport:
          await buildAndExportAndroidApkForKakao(
            projectRoot: effectiveSpec.projectRoot,
          );
          break;
        case JobRetryKind.androidAabExport:
          await buildAndExportAndroidAabForPlayStore(
            projectRoot: effectiveSpec.projectRoot,
          );
          break;
        case JobRetryKind.macRebuild:
          await rebuildMacReleaseOnly(projectRoot: effectiveSpec.projectRoot);
          break;
        case JobRetryKind.installFromPath:
          final String? deviceId = spec.deviceId ?? _selectedDeviceId;
          final String? path = spec.installPath;
          if (deviceId == null || path == null) {
            _showSnack('기기 또는 설치 파일 정보가 없어요.', isError: true);
            return;
          }
          await InstallerPipeline(deviceId: deviceId).installFromPath(path);
          break;
      }
    } finally {
      if (busyBid != null && mounted) {
        setState(() => _busyBundleIds.remove(busyBid));
      }
    }
  }

  @override
  void dispose() {
    if (Platform.isMacOS) {
      _integrationLinkChannel.setMethodCallHandler(null);
    }
    AutoUpdateRepairBridge.instance.stop();
    _storageCapacity.dispose();
    WidgetsBinding.instance.removeObserver(this);
    ScanRefreshCoordinator.instance.stop();
    FailureLogStore.instance.removeListener(_onFailureLogChanged);
    MemorySafeModeController.instance.removeListener(_onMemorySafeModeChanged);
    ProjectStore.instance.removeListener(_onProjectStoreChanged);
    AndroidExportPrefs.instance.removeListener(_onAndroidExportPrefsChanged);
    if (JobRetryHub.handler == _runJobRetry) {
      JobRetryHub.handler = null;
    }
    PinnedApps.instance.removeListener(_onPinChanged);
    LinkedScripts.instance.removeListener(_onLinkedScriptsChanged);
    ManualFolderLinks.instance.removeListener(_onManualFoldersChanged);
    _diag.dispose();
    IosSimulatorModeController.instance.removeListener(_onSimulatorModeChanged);
    DeviceLinkSelfHealCoordinator.instance.detach();
    _deviceLink.removeListener(_onDeviceLinkChanged);
    JobController.instance.removeListener(_onJobControllerForDeviceLink);
    // Stop the Mac singletons too — the home screen owns their lifetimes
    // because it is the only place that starts them eagerly.
    MacDiagnosticsService.instance.stop();
    MacStorageHogsSheetHost.unregister();
    RunningAppsService.instance.stop();
    _relativeTimeTicker?.cancel();
    _deviceDiscoveryTicker?.cancel();
    _deviceLink.disposeMonitor();
    _searchController.dispose();
    if (Platform.isMacOS) {
      unawaited(LauncherIpc.unregisterMain());
    }
    super.dispose();
  }

  /// Hard refresh: re-reads devices, apps, scanned projects, crashes, and
  /// pings the diagnostics service so every panel shows fresh numbers.
  /// Triggered by the toolbar refresh button, the F5 key, and ⌘R.
  Future<void> _refreshAll() async {
    if (_refreshingAll) return;
    setState(() => _refreshingAll = true);
    try {
      // Devices + `device info apps` first — avoids racing PhoneDiagnostics
      // (`device info processes` + storage) against the app inventory call.
      await _refreshDevices();
      await Future.wait<void>(<Future<void>>[
        UnifiedScanCoordinator.instance.refresh(
          scanProjects: true,
          scanMacApps: true,
          refreshDeployBacklog: true,
          iphoneApps: _apps,
          force: true,
        ),
        if (_selectedDeviceId != null) _diag.refreshOnce(),
      ]);
    } finally {
      if (mounted) setState(() => _refreshingAll = false);
    }
  }

  Future<void> _checkOnboarding() async {
    final show = await OnboardingOverlay.shouldShow();
    if (!mounted) return;
    if (show) setState(() => _showOnboarding = true);
  }

  Future<String?> _renameProject(FlutterProject project, String newName) async {
    final String? err = await renameProjectFolder(project, newName);
    if (!mounted) return err;
    if (err != null) {
      _showSnack(err, isError: true);
    } else {
      _showSnack('✓ 폴더 이름 변경: $newName');
      setState(() {});
    }
    return err;
  }

  DeployPlatform? _deployPlatformForTab(_TopTab tab) {
    switch (tab) {
      case _TopTab.android:
        return DeployPlatform.android;
      case _TopTab.mac:
        return DeployPlatform.mac;
      case _TopTab.iphone:
        return DeployPlatform.iphone;
    }
  }

  Future<void> _openDeployBacklogSheet({DeployPlatform? platform}) async {
    // Guard against rapid double-taps of 「앱 update하기」 → 「목록보기」.
    // The pre-open scan + the sheet's first frame can take several seconds;
    // every extra tap would otherwise open another window stacked on top.
    if (_deployBacklogSheetOpening) return;
    setState(() => _deployBacklogSheetOpening = true);
    try {
      await UnifiedScanCoordinator.instance.refresh(
        refreshDeployBacklog: true,
        iphoneApps: _apps,
      );
      if (!mounted) return;
      await showDeployBacklogSheet(
        context,
        onRefreshSources: () async {
          await _refreshAll();
        },
        iphoneDeviceId: _iphoneTabTargetDeviceId(),
        iphoneDeviceName: IosSimulatorModeController.instance.active
            ? IosSimulatorModeController.instance.selectedSimulatorName
            : _iphoneDisplayNameForSelection(),
        initialPlatform: platform ?? _deployPlatformForTab(_tab),
      );
    } finally {
      if (mounted) {
        setState(() => _deployBacklogSheetOpening = false);
      } else {
        _deployBacklogSheetOpening = false;
      }
    }
  }

  Future<int> _scanProjects({bool force = false}) async {
    try {
      final UnifiedScanResult r = await UnifiedScanCoordinator.instance.refresh(
        scanProjects: true,
        scanMacApps: false,
        force: force,
      );
      if (!mounted) return 0;
      setState(() {});
      return r.projectCount;
    } catch (_) {
      return 0;
    }
  }

  /// Parses `devicectl list devices --json-output` stdout into physical rows
  /// and those whose CoreDevice tunnel looks usable for Delete Fix.
  ({List<_IosDevice> physical, List<_IosDevice> tunnel})
  _parseDevicectlListJson(String stdout) {
    final Map<String, dynamic> parsed =
        jsonDecode(stdout) as Map<String, dynamic>;
    final List<dynamic> raw =
        (parsed['result']?['devices'] as List<dynamic>?) ?? const <dynamic>[];
    final List<_IosDevice> physical = raw
        .map((dynamic d) => _IosDevice.fromJson(d as Map<String, dynamic>))
        .where((_IosDevice d) => d.isPhysicalIos)
        .toList();
    final List<_IosDevice> tunnel = physical
        .where((_IosDevice d) => d.isTunnelConnected)
        .toList();
    return (physical: physical, tunnel: tunnel);
  }

  Future<void> _refreshDevices({bool automatic = false}) async {
    if (deleteFixHotReloadSafeSession) {
      if (!mounted) return;
      setState(() {
        _devices = <_IosDevice>[];
        _selectedDeviceId = null;
        _apps = <InstalledIosApp>[];
        _appsInventoryOk = false;
        _appsInventoryDeviceId = null;
        _loadingDevices = false;
        _loadingApps = false;
        _toolError = null;
        _appsLoadError = '핫 리로드 안전 세션에서는 iPhone 조회·설치 작업을 사용하지 않아요.';
      });
      return;
    }
    final Future<void>? peer = _devicesRefreshGate;
    if (peer != null) {
      await peer;
      return;
    }
    final Future<void> mine = _refreshDevicesBody(automatic: automatic);
    _devicesRefreshGate = mine;
    try {
      await mine;
    } finally {
      if (identical(_devicesRefreshGate, mine)) {
        _devicesRefreshGate = null;
      }
    }
  }

  Future<void> _refreshDevicesBody({required bool automatic}) async {
    if (IosSimulatorModeController.instance.active) {
      await _applySimulatorModeUi();
      return;
    }
    bool showWireless = _showWirelessIosDevices;
    try {
      showWireless = await RecoveryPrefs.getShowWirelessIosDevices();
    } catch (_) {}
    setState(() {
      _loadingDevices = true;
      _toolError = null;
      _appsLoadError = null;
      _deviceEligibilityHint = null;
      _showWirelessIosDevices = showWireless;
    });
    try {
      Future<ProcessResult> fetchList() => DevicectlCli.run(const <String>[
        'list',
        'devices',
        '--json-output',
        '-',
      ], timeout: const Duration(seconds: 35));

      ProcessResult result = await fetchList();
      if (result.exitCode != 0) {
        throw Exception(_devicectlFailureMessage(result));
      }
      ({List<_IosDevice> physical, List<_IosDevice> tunnel}) lists =
          _parseDevicectlListJson(result.stdout.toString());
      List<_IosDevice> parsedPhysical = lists.physical;
      List<_IosDevice> tunnelReady = lists.tunnel;
      bool didColdTunnelWarmup = false;

      if (parsedPhysical.isEmpty) {
        await SilentLog.info(
          'coredevice_list_empty_first_try',
          'retry_after_2s',
        );
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!mounted) return;
        result = await fetchList();
        if (result.exitCode != 0) {
          throw Exception(_devicectlFailureMessage(result));
        }
        lists = _parseDevicectlListJson(result.stdout.toString());
        parsedPhysical = lists.physical;
        tunnelReady = lists.tunnel;
      }

      if (parsedPhysical.isNotEmpty &&
          tunnelReady.isEmpty &&
          !JobController.instance.hasRunningIosHeavyContention &&
          (!automatic ||
              _lastAutomaticTunnelWarmup == null ||
              DateTime.now().difference(_lastAutomaticTunnelWarmup!) >=
                  const Duration(minutes: 5))) {
        final SystemPressureSnapshot bootRam =
            await SystemPressureProbe.sample();
        final bool skipWarmup =
            bootRam.likelyToKillIosBuild ||
            CrashSessionTracker.instance.pendingCrashReport != null;
        if (skipWarmup) {
          await SilentLog.info(
            'coredevice_cold_tunnel_warmup',
            'skipped ram=${bootRam.freeRamMb} pendingCrash='
                '${CrashSessionTracker.instance.pendingCrashReport != null}',
          );
        }
        if (!skipWarmup) {
          final List<String> warmIds = parsedPhysical
              .where((_IosDevice d) => !d.isTunnelConnected)
              .map((_IosDevice d) => d.identifier)
              .where((String id) => id.trim().isNotEmpty)
              .take(4)
              .toList();
          if (warmIds.isNotEmpty) {
            if (automatic) _lastAutomaticTunnelWarmup = DateTime.now();
            didColdTunnelWarmup = true;
            await SilentLog.info(
              'coredevice_cold_tunnel_warmup',
              'probe_devices=${warmIds.length}',
            );
            await IosConnectionHeal.warmTunnelCandidates(warmIds);
            if (!mounted) return;
            result = await fetchList();
            if (result.exitCode == 0) {
              lists = _parseDevicectlListJson(result.stdout.toString());
              parsedPhysical = lists.physical;
              tunnelReady = lists.tunnel;
            }
          }
        }
      }

      List<_IosDevice> eligible = tunnelReady
          .where((_IosDevice d) => showWireless || d.isUsbTransport)
          .toList();
      bool listedUuidWithoutTunnel = false;
      if (eligible.isEmpty) {
        final List<_IosDevice> pairedUsbFallback = parsedPhysical
            .where((_IosDevice d) => showWireless || d.isUsbTransport)
            .toList();
        if (pairedUsbFallback.isNotEmpty) {
          eligible = pairedUsbFallback;
          listedUuidWithoutTunnel = tunnelReady.isEmpty;
        }
      }

      String? hint;
      if (eligible.isEmpty && tunnelReady.isNotEmpty && !showWireless) {
        hint =
            'USB 케이블로 인식된 iPhone이 없습니다. 같은 기기가 **무선(네트워크)** 으로만 보입니다.\n'
            '케이블·포트를 바꿔 보거나, 아래 「무선 기기 목록 켜기」를 눌러 주세요. '
            '(USB와 무선은 서로 다른 경로입니다.)';
      } else if (listedUuidWithoutTunnel) {
        hint =
            'iPhone은 **목록·UUID까지 인식**됐지만 CoreDevice 터널이 아직 `connected` 가 '
            '아닐 수 있어요 (devicectl 에 **available (paired)** 만 보이는 경우).\n'
            '${didColdTunnelWarmup ? '▌ Delete Fix가 **자동 터널 웜업**을 시도했습니다. ' : ''}'
            '▌ **배포 대기열·터미널** 은 이 UUID 로 진행할 수 있어요 — 상단 연결이 빨간색이어도 '
            '한 번 「선택 항목 빌드·배포」를 다시 시도해 보세요.\n'
            '▌ 잠금 해제·USB 직결 후 「새로 고침」하면 초록 연결로 바뀌는 경우가 많습니다.';
      } else if (eligible.isEmpty &&
          parsedPhysical.isNotEmpty &&
          tunnelReady.isEmpty) {
        hint =
            '등록된 기기는 있지만 CoreDevice 터널이 준비되지 않았습니다.\n'
            '${didColdTunnelWarmup ? '▌ Delete Fix가 **자동 터널 웜업**(devicectl)을 시도했습니다. ' : ''}'
            '케이블 연결·잠금 해제·신뢰 확인 후 「새로 고침」을 눌러 주세요.\n'
            '▌ Xcode 기기 창을 열면 터널이 잡히는 경우가 있어요 — 위 자동 시도로 '
            '같은 효과를 노립니다.';
      }

      final int wirelessCount = parsedPhysical
          .where((_IosDevice d) => !d.isUsbTransport)
          .length;
      final List<_IosDevice> wirelessReadyRows = tunnelReady
          .where((_IosDevice d) => !d.isUsbTransport && d.isTunnelConnected)
          .toList();
      String? wirelessReadyName;
      if (wirelessReadyRows.length == 1) {
        wirelessReadyName = wirelessReadyRows.first.name;
      }

      if (!mounted) return;
      setState(() {
        final String? previousDeviceId = _selectedDeviceId;
        _devices = eligible;
        if (_selectedDeviceId == null ||
            !eligible.any(
              (_IosDevice d) => d.identifier == _selectedDeviceId,
            )) {
          _selectedDeviceId = eligible.isNotEmpty
              ? eligible.first.identifier
              : null;
        }
        if (_selectedDeviceId != previousDeviceId) {
          _selectedDeviceWasUserChosen = false;
          _apps = <InstalledIosApp>[];
          _appsAt = null;
          _appsInventoryOk = false;
          _appsInventoryDeviceId = null;
          _autoIphoneUpdateDeviceId = null;
        }
        _loadingDevices = false;
        _devicesAt = DateTime.now();
        _deviceEligibilityHint = hint;
      });
      unawaited(
        IosWirelessSetupProgress.recordScan(
          wirelessDeviceCount: wirelessCount,
          wirelessReadyCount: wirelessReadyRows.length,
          readyDeviceName: wirelessReadyName,
        ),
      );
      if (eligible.isNotEmpty) {
        final _IosDevice seed = eligible.first;
        unawaited(
          LastKnownIphonePerProject.rememberGlobal(
            deviceId: seed.identifier,
            deviceName: seed.name,
          ),
        );
      }
      _syncDeviceLinkMonitor();
      if (_deviceLink.status == DeviceLinkStatus.disconnected &&
          _selectedDeviceId != null) {
        unawaited(DeviceLinkSelfHealCoordinator.instance.nudgeIfDisconnected());
      }
      if (_selectedDeviceId != null) {
        if (JobController.instance.suspendBackgroundDevicectl ||
            JobController.instance.hasRunningIosCoreDeviceContention) {
          await SilentLog.info(
            'ios_apps_inventory_deferred',
            'reason=coredevice_pipeline_overlap device=$_selectedDeviceId',
          );
          if (!mounted) return;
          setState(() {
            _loadingApps = false;
            _appsLoadError =
                'iPhone **재설치·설치**가 진행 중이라 `devicectl` 터널을 비웁니다.\n'
                '앱 목록 새로고침을 건너뜁니다 — 작업이 끝나면 자동으로 다시 읽을 수 있어요.\n'
                '▌ CoreDevice가 끊길 때 자주 나는 타임아웃을 줄이기 위한 **자동 조율**입니다.';
            _appsInventoryOk = _apps.isNotEmpty;
          });
        } else if (shouldDeferAutomaticIosAppsInventory(
          automatic: automatic,
          selectedDeviceTunnelConnected: _devices.any(
            (_IosDevice d) =>
                d.identifier == _selectedDeviceId && d.isTunnelConnected,
          ),
          selectedDeviceIsWired: _devices.any(
            (_IosDevice d) =>
                d.identifier == _selectedDeviceId && d.isUsbTransport,
          ),
        )) {
          await SilentLog.info(
            'ios_apps_inventory_deferred',
            'reason=device_tunnel_not_connected path=automatic_device_refresh',
          );
          if (!mounted) return;
          setState(() {
            _loadingApps = false;
            _appsInventoryOk = false;
            _appsInventoryDeviceId = null;
          });
        } else {
          await _refreshApps(resumeDiagnostics: false);
          if (!mounted) return;
          _diag.start(_selectedDeviceId!);
        }
      } else {
        _diag.stop();
        setState(() {
          _apps = <InstalledIosApp>[];
          _appsInventoryOk = false;
          _appsInventoryDeviceId = null;
          _appsLoadError = null;
        });
        _syncDeviceLinkMonitor();
      }
    } on ProcessException catch (_) {
      if (!mounted) return;
      const String msg =
          'Xcode 명령행 도구(xcrun devicectl)를 찾지 못했어요. Xcode 또는 Xcode Command Line Tools가 설치돼 있어야 합니다.';
      setState(() {
        _loadingDevices = false;
        _toolError = msg;
        _deviceEligibilityHint = null;
      });
      _deviceLink.markDisconnected();
      unawaited(FailureLogStore.instance.recordToolFailure('기기 목록', msg));
    } catch (e) {
      if (!mounted) return;
      final String msg = '기기 목록을 불러오지 못했어요: $e';
      setState(() {
        _loadingDevices = false;
        _toolError = msg;
        _deviceEligibilityHint = null;
      });
      _deviceLink.markDisconnected();
      unawaited(FailureLogStore.instance.recordToolFailure('기기 목록', msg));
    }
  }

  /// CoreDevice sometimes prints diagnostics on stdout; merge both streams.
  String _devicectlFailureMessage(ProcessResult r) {
    final String err = r.stderr.toString().trim();
    final String out = r.stdout.toString().trim();
    if (err.isNotEmpty && out.isNotEmpty) {
      return '$err\n$out';
    }
    if (err.isNotEmpty) return err;
    if (out.isNotEmpty) return out;
    return 'exit code ${r.exitCode} (출력 없음)';
  }

  /// Finder 이름과 매칭 — `flutter devices` ID 매핑 힌트로 사용됩니다.
  String? _iphoneDisplayNameForSelection() {
    final String? id = _selectedDeviceId;
    if (id == null) return null;
    for (final _IosDevice d in _devices) {
      if (d.identifier == id) return d.name;
    }
    return null;
  }

  Future<List<InstalledIosApp>> _fetchInstalledAppsForDevice(
    String deviceId, {
    Duration timeout = const Duration(seconds: 55),
  }) async {
    final ProcessResult result = await DevicectlCli.run(<String>[
      'device',
      'info',
      'apps',
      '--device',
      deviceId,
      '--json-output',
      '-',
    ], timeout: timeout);
    if (result.exitCode != 0) {
      throw Exception(_devicectlFailureMessage(result));
    }
    final parsed = jsonDecode(result.stdout.toString()) as Map<String, dynamic>;
    final raw = (parsed['result']?['apps'] as List<dynamic>?) ?? const [];
    final List<InstalledIosApp> apps =
        raw
            .map(
              (dynamic a) =>
                  InstalledIosApp.fromJson(a as Map<String, dynamic>),
            )
            .where((InstalledIosApp a) => a.bundleIdentifier.trim().isNotEmpty)
            .toList()
          ..sort((InstalledIosApp a, InstalledIosApp b) {
            if (a.builtByDeveloper != b.builtByDeveloper) {
              return a.builtByDeveloper ? -1 : 1;
            }
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });
    return apps;
  }

  Future<void> _refreshApps({
    bool resumeDiagnostics = true,
    bool deepRecovery = true,
  }) async {
    final Future<void>? peer = _appsRefreshGate;
    if (peer != null) {
      await peer;
      return;
    }
    final Future<void> mine = _refreshAppsBody(
      resumeDiagnostics: resumeDiagnostics,
      deepRecovery: deepRecovery,
    );
    _appsRefreshGate = mine;
    try {
      await mine;
    } finally {
      if (identical(_appsRefreshGate, mine)) {
        _appsRefreshGate = null;
      }
    }
  }

  static const List<Duration> _appsInventoryTimeouts = <Duration>[
    Duration(seconds: 55),
    Duration(seconds: 72),
    Duration(seconds: 90),
    Duration(seconds: 90),
  ];

  Future<void> _refreshAppsBody({
    required bool resumeDiagnostics,
    required bool deepRecovery,
  }) async {
    final String? rawId = _selectedDeviceId;
    if (rawId == null) return;
    final String deviceId = rawId;
    _diag.enterAppsInventoryQuietPeriod();
    try {
      setState(() {
        _loadingApps = true;
        _appsLoadError = null;
        _appsInventoryOk = false;
      });
      if (JobController.instance.suspendBackgroundDevicectl ||
          JobController.instance.hasRunningIosCoreDeviceContention) {
        await SilentLog.info(
          'ios_apps_inventory_deferred',
          'reason=coredevice_pipeline_overlap path=_refreshAppsBody device=$deviceId',
        );
        if (!mounted) return;
        setState(() {
          _loadingApps = false;
          _appsLoadError =
              'iPhone **재설치·설치**가 진행 중이라 앱 목록 `devicectl` 호출을 건너뜁니다.\n'
              '작업이 끝나면 **[새로 고침]** 또는 자동 갱신으로 다시 시도하세요.';
          _appsInventoryOk = _apps.isNotEmpty;
        });
        return;
      }

      bool ramCritical = false;
      try {
        final SystemPressureSnapshot snap = await SystemPressureProbe.sample();
        ramCritical = snap.likelyToKillIosBuild;
        if (ramCritical) {
          await MemorySafeModeController.instance.applyAutoFromRamProbe(
            snap,
            reason: 'ios_apps_inventory_ram_guard',
          );
          await SilentLog.info('ios_apps_inventory_ram_guard', snap.oneLine());
        }
      } catch (_) {
        ramCritical = false;
      }
      // Cold CoreDevice tunnels often fail the first `device info apps` unless we
      // warm them — historically we only healed after a failure.
      await IosConnectionHeal.heal(deviceId);
      Object? lastError;
      final int maxAttempts = deepRecovery
          ? (ramCritical ? 2 : _appsInventoryTimeouts.length)
          : 1;
      for (int attempt = 0; attempt < maxAttempts; attempt++) {
        try {
          if (attempt > 0) {
            await IosConnectionHeal.heal(deviceId);
            await Future<void>.delayed(Duration(seconds: 2 + attempt * 2));
          }
          final List<InstalledIosApp> apps = await _fetchInstalledAppsForDevice(
            deviceId,
            timeout: _appsInventoryTimeouts[attempt],
          );
          if (!mounted) return;
          if (_selectedDeviceId != deviceId) return;
          setState(() {
            _apps = apps;
            _loadingApps = false;
            _appsAt = DateTime.now();
            _appsInventoryOk = true;
            _appsInventoryDeviceId = deviceId;
          });
          _deviceLink.markConnected(name: _deviceDisplayName(deviceId));
          unawaited(_refreshCrashes());
          unawaited(_reconcileAiIosInstallPreferences());
          unawaited(
            UnifiedScanCoordinator.instance.refreshDeployBacklogFromCache(
              iphoneApps: _apps,
            ),
          );
          unawaited(
            _autoUpdateConnectedIphone(trigger: 'apps-inventory-loaded'),
          );
          return;
        } catch (e) {
          lastError = e;
          final String es = e.toString();
          if (es.contains('시간 초과') || es.contains('exit code -15')) {
            unawaited(
              SilentLog.info(
                'devicectl_apps_list_stall',
                'device=$deviceId attempt=${attempt + 1} err=${es.length > 200 ? es.substring(0, 200) : es}',
              ),
            );
          }
        }
      }

      List<InstalledIosApp>? rescued;
      if (deepRecovery && !ramCritical) {
        rescued = await IosAutoRecovery.deepHealThenFetchInstalledApps(
          deviceId: deviceId,
          fetchInstalledApps: () => _fetchInstalledAppsForDevice(
            deviceId,
            timeout: const Duration(seconds: 95),
          ),
        );
      } else {
        // RAM-critical path: skip deepHeal (extra devicectl burst).
      }
      if (!mounted) return;
      final List<InstalledIosApp>? rescuedApps = rescued;
      if (rescuedApps != null) {
        if (_selectedDeviceId != deviceId) return;
        setState(() {
          _apps = rescuedApps;
          _loadingApps = false;
          _appsAt = DateTime.now();
          _appsInventoryOk = true;
          _appsInventoryDeviceId = deviceId;
          _appsLoadError = null;
        });
        _deviceLink.markConnected(name: _deviceDisplayName(deviceId));
        unawaited(_refreshCrashes());
        unawaited(_reconcileAiIosInstallPreferences());
        unawaited(
          _autoUpdateConnectedIphone(trigger: 'apps-inventory-recovered'),
        );
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text('자동 복구: 앱 목록을 다시 읽었습니다 (터널 웜업).'),
          ),
        );
        return;
      }

      final DateTime? cachedAt = _appsAt;
      if (_apps.isNotEmpty &&
          _appsInventoryDeviceId == deviceId &&
          cachedAt != null &&
          DateTime.now().difference(cachedAt) < const Duration(hours: 24)) {
        final int ageMin = DateTime.now().difference(cachedAt).inMinutes;
        if (!mounted) return;
        setState(() {
          _loadingApps = false;
          _appsInventoryOk = true;
          _appsInventoryDeviceId = null;
          _appsLoadError =
              'devicectl 시간 초과 — **$ageMin분 전** 캐시된 앱 목록을 표시합니다. '
              'USB·잠금 해제 후 **[새로 고침]** 으로 최신 목록을 받으세요.';
        });
        unawaited(
          SilentLog.info(
            'devicectl_apps_list_stall',
            'device=$deviceId fallback=cached_apps ageMin=$ageMin count=${_apps.length}',
          ),
        );
        return;
      }

      final String ramHint = ramCritical
          ? '▌ 자동 조율: **여유 RAM이 매우 적어** 깊은 터널 복구(추가 devicectl)는 건너뛰었습니다. '
                '다른 앱을 닫고 다시 **[새로 고침]** 해 주세요.\n'
          : '';
      final String msg =
          '앱 목록을 불러오지 못했어요: $lastError\n'
          '▌ Finder에 보여도 CoreDevice(devicectl) 터널이 잠시 비정상일 수 있어요 — '
          '번개/USB 재연결 후 「새로 고침」을 다시 눌러 주세요.\n'
          '$ramHint'
          '▌ Mac **여유 RAM**이 매우 적으면(수십 MB대) devicectl이 자주 타임아웃합니다. '
          '활동 모니터에서 메모리 압박을 줄인 뒤 Delete Fix만 다시 시도해 주세요.\n'
          '▌ ${IosProblemClassifier.immunityKo()}\n'
          '${ramCritical ? "▌ [자동 복구] RAM 보호 모드로 제한했습니다.\n" : "▌ [자동 복구] 깊은 터널 웜업을 1회 시도했으나 계속 실패했습니다.\n"}';
      setState(() {
        _loadingApps = false;
        _appsLoadError = msg;
        _appsInventoryOk = false;
      });
      unawaited(FailureLogStore.instance.recordToolFailure('앱 목록', msg));
    } finally {
      if (mounted) {
        _diag.leaveAppsInventoryQuietPeriod(
          deviceId,
          resumePolling: resumeDiagnostics,
        );
      }
    }
  }

  Future<void> _refreshCrashes() async {
    final deviceId = _selectedDeviceId;
    if (deviceId == null) return;
    setState(() => _loadingCrashes = true);
    try {
      final files = await _ctl.listFiles(
        deviceId: deviceId,
        domainType: 'systemCrashLogs',
      );
      if (!mounted) return;
      setState(() {
        _phoneCrashes = files;
        _loadingCrashes = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingCrashes = false);
    }
  }

  FlutterProject? _projectFor(InstalledIosApp app) {
    final String? manual = ManualFolderLinks.instance.pathFor(
      app.bundleIdentifier,
    );
    if (manual != null) {
      final Directory dir = Directory(manual);
      if (dir.existsSync()) {
        final DateTime mod = dir.statSync().modified;
        return FlutterProject(
          packageName: manual.split('/').last,
          rootPath: manual,
          iosBundleIds: <String>[app.bundleIdentifier],
          macosBundleIds: const <String>[],
          recentMacAppPath: null,
          lastModified: mod,
        );
      }
    }
    // 같은 번들 ID를 가진 프로젝트가 여러 개 스캔될 수 있다(오래된 복제
    // 폴더 등, 2026-07-20 실사용 사고 — "11Isle_SNS_contorl 2"라는 7/6일자
    // 방치된 복사본이 최신 폴더와 똑같은 iOS 번들 ID를 가지고 있어서, 파일
    // 시스템 스캔 순서(보장 안 됨)에 따라 그 오래된 복사본이 먼저 매치돼
    // 선택됨 — assets/ 폴더가 최신 폴더에만 있어 빌드가 "unable to find
    // directory entry in pubspec.yaml" 로 실패했다). 첫 매치를 그냥 쓰지
    // 않고, 매치되는 후보 전부를 모아 lastModified가 가장 최신인 걸
    // 고른다 — 방치된 옛 복사본보다 지금 작업 중인 폴더를 우선한다.
    FlutterProject? best;
    for (final FlutterProject p in ProjectStore.instance.projects) {
      if (!p.matchesBundleId(app.bundleIdentifier)) continue;
      if (best == null || p.lastModified.isAfter(best.lastModified)) {
        best = p;
      }
    }
    return best;
  }

  List<IosDeviceTransportRow> _deviceTransportRows() {
    return _devices
        .map(
          (_IosDevice d) => IosDeviceTransportRow(
            identifier: d.identifier,
            name: d.name,
            isUsbTransport: d.isUsbTransport,
            isTunnelConnected: d.isTunnelConnected,
            transportLabelKo: d.transportLabelKo,
          ),
        )
        .toList();
  }

  IosWirelessDeployHost _wirelessDeployHost() {
    return IosWirelessDeployHost(
      context: context,
      getDevices: _deviceTransportRows,
      selectedDeviceId: _selectedDeviceId,
      showWirelessInList: _showWirelessIosDevices,
      enableWirelessList: _enableWirelessDeviceList,
      refreshDevices: _refreshDevices,
      selectDevice: (String id) {
        _selectIphoneDevice(id);
        _syncDeviceLinkMonitor();
      },
    );
  }

  Future<IosWirelessDeployReady?> _runWirelessDeployPreflight() async {
    if (!mounted) return null;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: Duration(minutes: 2),
        content: Row(
          children: <Widget>[
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            ),
            SizedBox(width: 12),
            Expanded(child: Text('무선 배포 준비 중… (무선 목록·기기 검색은 몇 초 걸릴 수 있어요)')),
          ],
        ),
      ),
    );
    final IosWirelessDeployResult result = await IosWirelessDeploy.prepare(
      _wirelessDeployHost(),
    );
    if (mounted) messenger.hideCurrentSnackBar();
    if (!mounted) return null;

    switch (result) {
      case IosWirelessDeployOk(:final IosWirelessDeployReady ready):
        return ready;
      case IosWirelessDeployBlocked(:final IosWirelessSetupReason reason):
        if (reason == IosWirelessSetupReason.cancelled) {
          _showSnack('무선 배포를 취소했어요. 설정 안내에서 단계를 확인할 수 있어요.');
        }
        return null;
    }
  }

  Future<void> _showWirelessSetupGuide() async {
    await IosWirelessDeploy.showSetupGuide(_wirelessDeployHost());
  }

  Future<void> _wirelessDeployProject(
    FlutterProject p, {
    bool flutterInstallAsSeparateApp = false,
  }) async {
    final IosWirelessDeployReady? prep = await _runWirelessDeployPreflight();
    if (prep == null || !mounted) return;
    if (prep.deviceId != _selectedDeviceId) {
      _selectIphoneDevice(prep.deviceId);
      _syncDeviceLinkMonitor();
    }
    if (!mounted) return;
    _showSnack(
      prep.usedWirelessTransport
          ? '무선(${prep.deviceName})으로 빌드·설치를 시작합니다.'
          : 'USB(${prep.deviceName})로 빌드·설치를 시작합니다.',
    );
    await _startIphoneProjectBuild(
      p,
      flutterInstallAsSeparateApp: flutterInstallAsSeparateApp,
      wirelessDeploy: prep.usedWirelessTransport,
    );
  }

  Future<void> _wirelessDeployInstalledApp(InstalledIosApp app) async {
    final FlutterProject? project = _projectFor(app);
    if (project == null) {
      _showSnack('소스 프로젝트와 짝이 맞는 앱만 무선 배포할 수 있어요.', isError: true);
      return;
    }
    final IosWirelessDeployReady? prep = await _runWirelessDeployPreflight();
    if (prep == null || !mounted) return;
    if (prep.deviceId != _selectedDeviceId) {
      _selectIphoneDevice(prep.deviceId);
      _syncDeviceLinkMonitor();
    }
    if (!mounted) return;
    _showSnack(
      prep.usedWirelessTransport
          ? '「${app.name}」 무선(${prep.deviceName}) 재설치를 시작합니다.'
          : '「${app.name}」 USB(${prep.deviceName}) 재설치를 시작합니다.',
    );
    final bool ok = await _reinstall(
      app,
      wirelessDeploy: prep.usedWirelessTransport,
    );
    if (ok && prep.usedWirelessTransport) {
      await IosWirelessSetupProgress.markDeploySucceeded();
    }
  }

  Future<void> _launchIphoneBuildViaTerminal(
    FlutterProject p, {
    bool flutterInstallAsSeparateApp = false,
    bool nativeInstallAsSeparateApp = false,
  }) async {
    if (!mounted) return;
    final DeployTabGuardVerdict guard = await DeployTabGuard.evaluate(
      tab: DeployActiveTab.iphone,
      project: p,
    );
    if (!mounted) return;
    if (!await DeployTabGuard.showIfBlocked(context, guard)) return;

    final IosDeployDevicePick? pick = await IosDeployDeviceResolver.resolve(
      liveDeviceId: _selectedDeviceId,
      liveDeviceName: _iphoneDisplayNameForSelection(),
      projectRoot: p.rootPath,
    );
    final String? deviceId = pick?.deviceId;
    final String? deviceNameHint =
        pick?.deviceName ?? _iphoneDisplayNameForSelection();
    final bool usingLastKnownFallback = pick?.usingRemembered ?? false;
    if (deviceId == null || deviceId.isEmpty) {
      _showSnack(
        IosSimulatorModeController.instance.active
            ? '시뮬 모드 — 오른쪽 토글을 켜 주세요.'
            : '폰을 먼저 선택하거나 직전 연결값이 필요해요.',
        isError: true,
      );
      return;
    }
    if (usingLastKnownFallback && pick != null) {
      _showSnack('▌ ${pick.logLineKo()} — Terminal 명령을 만듭니다.');
    }
    final bool flutter = await isFlutterProjectFolder(p.rootPath);
    final bool native =
        !flutter &&
        isNativeAppleBuildableKind(p.kind) &&
        discoverNativeXcodeLayout(p.rootPath) != null;
    if (!flutter && !native) {
      _showSnack(
        'Flutter 또는 루트 Xcode 프로젝트만 Terminal 빌드를 열 수 있어요.',
        isError: true,
      );
      return;
    }
    final String? bundle = flutter
        ? await _bundleIdFromProject(p.rootPath)
        : await _resolveIosBundleIdOrPrompt(p);
    if (bundle == null || bundle.isEmpty) {
      _showSnack(
        flutter
            ? 'Runner 번들 ID를 읽지 못했어요.'
            : 'Xcode PRODUCT_BUNDLE_IDENTIFIER 를 읽지 못했어요.',
        isError: true,
      );
      return;
    }
    String? suffix;
    if (flutterInstallAsSeparateApp || nativeInstallAsSeparateApp) {
      suffix = await SiblingInstallPrefs.suffixForProject(
        projectRoot: p.rootPath,
        baseBundleId: bundle,
      );
      if (nativeInstallAsSeparateApp &&
          !await _confirmSiblingSafetyOrAbort(
            projectRoot: p.rootPath,
            siblingSuffix: suffix,
          )) {
        return;
      }
    }
    if (usingLastKnownFallback) {
      // Note: `usingLastKnownFallback` is read by deviceNameHint above; no
      // behavior change here — just left in place so future code (e.g.
      // skipping a re-probe gate) can branch on it cleanly.
    }
    await IosBuildRouteCoordinator.launchTerminalOnly(
      projectRoot: p.rootPath,
      bundleId: bundle,
      deviceId: deviceId,
      deviceNameHint: deviceNameHint,
      siblingBundleSuffix: suffix,
      productNameHint: p.productName,
      onCopyTerminalRecipe: () =>
          _copyPhoneTerminalRecipeForProject(p, siblingApp: false),
      onCopySiblingTerminalRecipe: suffix != null
          ? () => _copyPhoneTerminalRecipeForProject(p, siblingApp: true)
          : null,
    );
  }

  Future<void> _startIphoneProjectBuild(
    FlutterProject p, {
    bool nativeInstallAsSeparateApp = false,
    bool flutterInstallAsSeparateApp = false,
    bool wirelessDeploy = false,
  }) async {
    if (wirelessDeploy && IosSimulatorModeController.instance.active) {
      _showSnack('시뮬 모드에서는 무선 배포 대신 USB 시뮬레이터를 씁니다.', isError: true);
      return;
    }
    await _launchIphoneBuildViaTerminal(
      p,
      flutterInstallAsSeparateApp: flutterInstallAsSeparateApp,
      nativeInstallAsSeparateApp: nativeInstallAsSeparateApp,
    );
  }

  Future<void> _uninstall(InstalledIosApp app) async {
    final deviceId = _selectedDeviceId;
    if (deviceId == null) return;

    final bool risky = !app.removable && !app.builtByDeveloper;
    final bool devMismatch = !app.removable && app.builtByDeveloper;

    final String confirmBody;
    if (risky) {
      confirmBody =
          'Apple 도구가 이 앱을 삭제 불가(non-removable)로 표시했습니다.\n\n'
          '${app.bundleIdentifier}\n\n'
          '시스템·스토어 앱이면 devicectl이 거부할 수 있어요. 그래도 삭제를 시도할까요?';
    } else if (devMismatch) {
      confirmBody =
          'removable=false 로 표시됐지만 개발 설치로 보입니다.\n\n'
          '${app.bundleIdentifier}\n\n'
          '폰에서 이 앱을 제거합니다.';
    } else {
      confirmBody =
          '${app.bundleIdentifier}\n\n'
          '폰에서 이 앱을 완전히 지웁니다.';
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('${app.name} 삭제할까요?'),
        content: Text(confirmBody),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red.shade600,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _busyBundleIds.add(app.bundleIdentifier));
    try {
      final result = await Process.run('xcrun', <String>[
        'devicectl',
        'device',
        'uninstall',
        'app',
        '--device',
        deviceId,
        app.bundleIdentifier,
      ]);
      if (result.exitCode != 0) {
        throw Exception(
          result.stderr.toString().trim().isEmpty
              ? result.stdout.toString().trim()
              : result.stderr.toString().trim(),
        );
      }
      if (!mounted) return;
      _showSnack('${app.name} 삭제 완료');
      await _refreshApps();
    } catch (e) {
      if (!mounted) return;
      _showSnack('삭제 실패: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyBundleIds.remove(app.bundleIdentifier));
    }
  }

  /// Clipboard block: `flutter build ios --release` + `flutter install` /
  /// `devicectl` — for when the in-app reinstall job keeps dying.
  Future<void> _copyIosTerminalRecipe({
    required FlutterProject project,
    required InstalledIosApp app,
  }) async {
    final String? did = _selectedDeviceId;
    if (did == null) {
      _showSnack('먼저 상단에서 아이폰을 선택해 주세요.', isError: true);
      return;
    }
    final bool flutter = await isFlutterProjectFolder(project.rootPath);
    final bool native =
        !flutter &&
        isNativeAppleBuildableKind(project.kind) &&
        discoverNativeXcodeLayout(project.rootPath) != null;
    if (!flutter && !native) {
      _showSnack(
        'Flutter 또는 루트 Xcode 프로젝트일 때만 이 레시피를 만들 수 있어요.',
        isError: true,
      );
      return;
    }
    String? nameHint;
    for (final _IosDevice d in _devices) {
      if (d.identifier == did) {
        nameHint = d.name;
        break;
      }
    }
    if (native) {
      final String? bundle = await _resolveIosBundleIdOrPrompt(project);
      if (bundle == null || bundle.isEmpty) return;
      try {
        final IosTerminalRecipeResult built =
            await IosTerminalRecipeService.build(
              projectRoot: project.rootPath,
              coreDeviceUuid: did,
              bundleIdentifier: bundle,
              deviceNameHint: nameHint,
              productNameHint: project.productName,
            );
        await Clipboard.setData(ClipboardData(text: built.recipe));
        if (!mounted) return;
        _showSnack(built.clipboardStatusKo(copiedToClipboard: true));
      } catch (e) {
        if (!mounted) return;
        _showSnack('복사 실패: $e', isError: true);
      }
      return;
    }
    try {
      final IosTerminalRecipeResult built =
          await IosTerminalRecipeService.build(
            projectRoot: project.rootPath,
            coreDeviceUuid: did,
            bundleIdentifier: app.bundleIdentifier,
            deviceNameHint: nameHint,
            productNameHint: project.productName,
          );
      await Clipboard.setData(ClipboardData(text: built.recipe));
      if (!mounted) return;
      _showSnack(
        built.usedMirror
            ? '${built.clipboardStatusKo(copiedToClipboard: true)} '
                  'Terminal에 붙여 넣어 실행하세요.'
            : '터미널용 명령을 클립보드에 복사했어요 — '
                  'Terminal에 붙여 넣어 한 줄씩 실행하세요.',
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack('복사 실패: $e', isError: true);
    }
  }

  /// Discovered-project row: clipboard recipe (no Terminal.app auto-open).
  Future<void> _copyPhoneTerminalRecipeForProject(
    FlutterProject project, {
    required bool siblingApp,
  }) async {
    final String? did = _selectedDeviceId;
    if (did == null) {
      _showSnack('먼저 상단에서 아이폰을 선택해 주세요.', isError: true);
      return;
    }
    final bool flutter = project.kind == ProjectKind.flutter;
    final bool native = !flutter && isNativeAppleBuildableKind(project.kind);
    if (!flutter && !native) {
      _showSnack('Flutter 또는 Xcode 프로젝트만 터미널 명령을 만들 수 있어요.', isError: true);
      return;
    }

    String? nameHint;
    for (final _IosDevice d in _devices) {
      if (d.identifier == did) {
        nameHint = d.name;
        break;
      }
    }

    String? bundle;
    if (flutter) {
      if (project.iosBundleIds.isNotEmpty) {
        bundle = project.iosBundleIds.first;
      } else {
        bundle = await readFlutterIosRunnerBundleId(project.rootPath);
      }
    } else {
      bundle = await _resolveIosBundleIdOrPrompt(project);
    }
    if (bundle == null || bundle.isEmpty) {
      _showSnack('번들 ID를 찾지 못했어요. ios/ 설정을 확인하세요.', isError: true);
      return;
    }

    String? siblingNote;
    if (siblingApp) {
      String baseForAlloc = bundle;
      if (flutter) {
        final String? current = await readFlutterIosRunnerBundleId(
          project.rootPath,
        );
        if (current == null || current.isEmpty) {
          _showSnack('ios/Runner 번들 ID를 읽지 못했어요.', isError: true);
          return;
        }
        baseForAlloc = current;
      }
      final String suffix = await SiblingInstallPrefs.suffixForProject(
        projectRoot: project.rootPath,
        baseBundleId: baseForAlloc,
      );
      if (flutter) {
        final SiblingBundleIdPatchPlan plan = planSiblingBundleIdPatch(
          currentInPbx: baseForAlloc,
          suffixSegment: suffix,
        );
        bundle = plan.buildBundleId;
        siblingNote = '접미사 .$suffix → $bundle';
      } else {
        bundle = '$bundle.$suffix';
        siblingNote = '접미사 .$suffix';
      }
    }

    try {
      // New behaviour: write the script to disk and *launch* Terminal.app
      // to exec it. Clipboard copy stays as a backup so the user can paste
      // the same commands elsewhere if needed. (Old behaviour was
      // clipboard-only, which forced the user to paste into zsh and deal
      // with comment-paste errors.)
      final IphoneBuildLaunchResult r = await IphoneBuildTerminal.launch(
        projectRoot: project.rootPath,
        coreDeviceUuid: did,
        bundleIdentifier: bundle,
        deviceNameHint: nameHint,
        productNameHint: project.productName,
        siblingSuffixNote: siblingNote,
      );
      // Always keep a clipboard backup so the user can paste manually if
      // they close Terminal or want to run on another machine.
      await Clipboard.setData(ClipboardData(text: r.recipeForClipboard));
      if (!mounted) return;
      if (r.launched) {
        final String speedNote = r.speedStatusLinesKo.isEmpty
            ? ''
            : '\n${r.speedStatusLinesKo.take(3).join('\n')}';
        _showSnack(
          siblingApp
              ? '▌ Terminal에서 「별도 앱」 빌드·설치를 시작했어요. '
                    '(스크립트: ${r.scriptPath}) · 클립보드에도 같은 명령을 복사해 뒀어요.$speedNote'
              : '▌ Terminal에서 빌드·설치를 시작했어요. '
                    '(스크립트: ${r.scriptPath}) · 클립보드에도 같은 명령을 복사해 뒀어요.$speedNote',
        );
      } else {
        _showSnack(
          '⚠ Terminal 자동 실행 실패 (${r.error ?? "원인 미상"}). '
          '클립보드의 명령을 직접 Terminal에 붙여 실행하세요. '
          '스크립트도 ${r.scriptPath} 에 저장돼 있어요.',
          isError: true,
        );
      }
    } catch (e) {
      if (!mounted) return;
      _showSnack('터미널 실행 실패: $e', isError: true);
    }
  }

  VoidCallback? _onCopyIosTerminalRecipeFor(
    InstalledIosApp app,
    FlutterProject? project,
  ) {
    if (project == null || _selectedDeviceId == null) return null;
    final bool canRecipe =
        project.kind == ProjectKind.flutter ||
        isNativeAppleBuildableKind(project.kind);
    if (!canRecipe) return null;
    final FlutterProject p = project;
    return () => unawaited(_copyIosTerminalRecipe(project: p, app: app));
  }

  VoidCallback? _onLaunchViaTerminalFor(FlutterProject? project) {
    if (project == null || _selectedDeviceId == null) return null;
    final bool canTerminal =
        project.kind == ProjectKind.flutter ||
        isNativeAppleBuildableKind(project.kind);
    if (!canTerminal) return null;
    final FlutterProject p = project;
    return () => unawaited(_launchIphoneBuildViaTerminal(p));
  }

  VoidCallback? _onProjectInstallScriptFor(FlutterProject? project) {
    if (project == null || _selectedDeviceId == null) return null;
    final String did = _selectedDeviceId!;
    final FlutterProject p = project;

    final ProjectRebuildRoute? rebuild =
        ProjectRebuildScript.findNativeIosDeviceRouteSync(p.rootPath);
    if (rebuild != null) {
      return () => unawaited(
        ProjectRebuildScript.runInAppJob(route: rebuild, deviceId: did),
      );
    }

    if (p.kind != ProjectKind.flutter) {
      final String? rel = ProjectIosInstallScript.findRelativePathSync(
        p.rootPath,
      );
      if (rel == null) return null;
      return () => unawaited(
        ProjectIosInstallScript.runInAppJob(
          projectRoot: p.rootPath,
          relativePath: rel,
          deviceId: did,
        ),
      );
    }

    final String? rel = ProjectIosInstallScript.findRelativePathSync(
      p.rootPath,
    );
    if (rel == null) return null;
    return () => unawaited(
      ProjectIosInstallScript.runInAppJob(
        projectRoot: p.rootPath,
        relativePath: rel,
        deviceId: did,
      ),
    );
  }

  /// Run the sibling-install safety preflight. Returns `true` if the install
  /// should proceed (no risk, or user explicitly acknowledged), `false` if
  /// the user cancelled. Skipped when [siblingSuffix] is null/empty — i.e.
  /// not a sibling install.
  Future<bool> _confirmSiblingSafetyOrAbort({
    required String projectRoot,
    required String? siblingSuffix,
  }) async {
    if (siblingSuffix == null || siblingSuffix.trim().isEmpty) return true;
    if (!mounted) return false;
    final SiblingSafetyDecision decision =
        await SiblingInstallSafetySheet.confirmIfNeeded(
          context: context,
          projectRoot: projectRoot,
        );
    if (decision == SiblingSafetyDecision.userCancelled) {
      _showSnack('▌ 별도 앱 설치를 취소했어요. 원본 앱 데이터가 보호됩니다.');
      return false;
    }
    return true;
  }

  /// Install a second copy with a suffixed bundle id (keeps the original app + data).
  Future<void> _reinstallAsSeparateApp(InstalledIosApp app) async {
    final String? deviceId = _selectedDeviceId;
    final FlutterProject? project = _projectFor(app);
    if (deviceId == null || project == null) {
      _showSnack('기기를 선택했는지, 이 앱과 짝지은 프로젝트가 있는지 확인해 주세요.', isError: true);
      return;
    }
    if (!mounted) return;
    final DeployTabGuardVerdict guard = await DeployTabGuard.evaluate(
      tab: DeployActiveTab.iphone,
      project: project,
    );
    if (!mounted) return;
    if (!await DeployTabGuard.showIfBlocked(context, guard)) return;

    final bool flutter = await isFlutterProjectFolder(project.rootPath);
    if (!flutter) {
      await _launchIphoneBuildViaTerminal(
        project,
        nativeInstallAsSeparateApp: true,
      );
      return;
    }

    final String? baseBundle = await _bundleIdFromProject(project.rootPath);
    if (baseBundle == null || baseBundle.isEmpty) {
      _showSnack(
        'Runner 번들 id를 못 읽었어요. ios/Runner.xcodeproj 를 확인해 주세요.',
        isError: true,
      );
      return;
    }
    if (!mounted) return;
    final String siblingSuffix = await SiblingInstallPrefs.suffixForProject(
      projectRoot: project.rootPath,
      baseBundleId: baseBundle,
    );
    if (mounted) {
      _showSnack('별도 앱 접미사(자동·이 폴더 고정): $siblingSuffix');
    }
    if (!await _confirmSiblingSafetyOrAbort(
      projectRoot: project.rootPath,
      siblingSuffix: siblingSuffix,
    )) {
      return;
    }

    await _launchIphoneBuildViaTerminal(
      project,
      flutterInstallAsSeparateApp: true,
    );
  }

  Future<bool> _reinstall(
    InstalledIosApp app, {
    bool wirelessDeploy = false,
  }) async {
    final String? deviceId = _selectedDeviceId;
    final FlutterProject? project = _projectFor(app);
    if (deviceId == null || project == null) return false;
    if (!mounted) return false;
    final DeployTabGuardVerdict guard = await DeployTabGuard.evaluate(
      tab: DeployActiveTab.iphone,
      project: project,
    );
    if (!mounted) return false;
    if (!await DeployTabGuard.showIfBlocked(context, guard)) return false;

    final bool flutter = await isFlutterProjectFolder(project.rootPath);

    if (!flutter) {
      if (!isNativeAppleBuildableKind(project.kind) ||
          discoverNativeXcodeLayout(project.rootPath) == null) {
        _showSnack('이 앱과 짝지은 소스가 Flutter/Xcode 자동 빌드 형식이 아니에요.', isError: true);
        return false;
      }
      await _launchIphoneBuildViaTerminal(project);
      return true;
    }

    final String? baseBundle = await _bundleIdFromProject(project.rootPath);
    if (baseBundle == null || baseBundle.isEmpty) {
      _showSnack(
        'Runner 번들 id를 못 읽었어요. ios/Runner.xcodeproj 를 확인해 주세요.',
        isError: true,
      );
      return false;
    }
    if (!mounted) return false;

    final bool? rememberedSibling = await ReinstallChoicePrefs.getDefault();
    if (!mounted) return false;
    bool? pickSibling;
    if (rememberedSibling != null) {
      pickSibling = rememberedSibling;
      _showSnack(
        '기본값(${rememberedSibling ? '별도 앱' : '덮어쓰기'}) 사용 중 · 30일간 유지 · '
        '설정에서 변경 가능',
      );
    } else {
      pickSibling = await showDialog<bool>(
        context: context,
        builder: (BuildContext ctx) => AlertDialog(
          title: Text('${app.name} 재설치'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '현재 프로젝트 번들 ID: $baseBundle\n'
                '폰에 표시된 ID: ${app.bundleIdentifier}',
                style: const TextStyle(fontFamily: 'Menlo', fontSize: 11),
              ),
              const SizedBox(height: 12),
              const Text(
                '「덮어쓰기」는 같은 ID로 다시 설치해 기존 앱 데이터가 새 빌드로 이어집니다.\n'
                '「별도 앱」은 번들 ID 끝에 **프로젝트마다 자동으로 붙는 짧은 접미사**를 써서 '
                '옆에 두 번째 앱을 깝니다. 끝나면 소스의 project.pbxproj 는 자동으로 원래 ID로 돌아갑니다.',
              ),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('덮어쓰기'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('별도 앱'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () async {
                    final bool? asSibling = await showDialog<bool>(
                      context: ctx,
                      builder: (BuildContext ctx2) => AlertDialog(
                        title: const Text('30일간 기본값으로 사용할 선택'),
                        content: const Text(
                          '앞으로 30일 동안 재설치 버튼을 누르면 이 확인 없이 '
                          '바로 아래 선택으로 진행해요. (설정에서 초기화 가능)',
                        ),
                        actions: <Widget>[
                          TextButton(
                            onPressed: () => Navigator.of(ctx2).pop(),
                            child: const Text('취소'),
                          ),
                          OutlinedButton(
                            onPressed: () => Navigator.of(ctx2).pop(false),
                            child: const Text('덮어쓰기'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.of(ctx2).pop(true),
                            child: const Text('별도 앱'),
                          ),
                        ],
                      ),
                    );
                    if (asSibling == null) return;
                    await ReinstallChoicePrefs.setDefault(asSibling);
                    if (ctx.mounted) Navigator.of(ctx).pop(asSibling);
                  },
                  child: const Text('30일간 이 확인 그만 보기'),
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('취소'),
            ),
          ],
        ),
      );
    }
    if (pickSibling == null) return false;
    if (!mounted) return false;

    String? siblingSuffix;
    if (pickSibling) {
      siblingSuffix = await SiblingInstallPrefs.suffixForProject(
        projectRoot: project.rootPath,
        baseBundleId: baseBundle,
      );
      if (mounted) {
        _showSnack('별도 앱 접미사(자동·이 폴더 고정): $siblingSuffix');
      }
    }
    if (!await _confirmSiblingSafetyOrAbort(
      projectRoot: project.rootPath,
      siblingSuffix: siblingSuffix,
    )) {
      return false;
    }

    await _launchIphoneBuildViaTerminal(
      project,
      flutterInstallAsSeparateApp: pickSibling,
    );
    return true;
  }

  Future<void> _launch(InstalledIosApp app) async {
    final deviceId = _selectedDeviceId;
    if (deviceId == null) return;
    await InstallerPipeline(deviceId: deviceId).launch(app.bundleIdentifier);
  }

  String? _lastSnackMsg;
  DateTime? _lastSnackAt;

  void _showSnack(String msg, {bool isError = false, SnackBarAction? action}) {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    if (messenger == null) return;
    final DateTime now = DateTime.now();
    if (_lastSnackMsg == msg &&
        _lastSnackAt != null &&
        now.difference(_lastSnackAt!) < const Duration(seconds: 4)) {
      return;
    }
    _lastSnackMsg = msg;
    _lastSnackAt = now;
    unawaited(
      _showSnackAsync(messenger, msg, isError: isError, action: action),
    );
  }

  Future<void> _showSnackAsync(
    ScaffoldMessengerState messenger,
    String msg, {
    required bool isError,
    SnackBarAction? action,
  }) async {
    if (await UiNagPrefs.getSnackClearPrevious()) {
      messenger.clearSnackBars();
    }
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(msg, maxLines: 4, overflow: TextOverflow.ellipsis),
        backgroundColor: isError ? Colors.red.shade700 : null,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: isError ? 8 : 5),
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 72),
        action: action,
      ),
    );
  }

  String? _linkedScriptLabel(String bundleId) {
    final path = LinkedScripts.instance.pathFor(bundleId);
    if (path == null) return null;
    return path.split('/').last;
  }

  Future<void> _runLinkedScript(InstalledIosApp app) async {
    final path = LinkedScripts.instance.pathFor(app.bundleIdentifier);
    if (path == null) return;
    if (!mounted) return;
    setState(() => _drawerExpanded = true);
    await runDroppedCommandScript(path);
  }

  /// Which app row was under the cursor (extra padding = easier to hit).
  String? _bundleUnderDrop(Offset global, List<InstalledIosApp> apps) {
    const double pad = 12;
    for (final InstalledIosApp app in apps) {
      final BuildContext? ctx = _keyForCard(
        app.bundleIdentifier,
      ).currentContext;
      final RenderBox? box = ctx?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final Offset topLeft = box.localToGlobal(Offset.zero);
      final Rect rect = Rect.fromLTWH(
        topLeft.dx - pad,
        topLeft.dy - pad,
        box.size.width + 2 * pad,
        box.size.height + 2 * pad,
      );
      if (rect.contains(global)) return app.bundleIdentifier;
    }
    return null;
  }

  bool _hitTopInstallZone(Offset global) {
    const double pad = 12;
    final BuildContext? ctx = _topInstallDropAreaKey.currentContext;
    final RenderBox? box = ctx?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return false;
    final Offset topLeft = box.localToGlobal(Offset.zero);
    final Rect rect = Rect.fromLTWH(
      topLeft.dx - pad,
      topLeft.dy - pad,
      box.size.width + 2 * pad,
      box.size.height + 2 * pad,
    );
    return rect.contains(global);
  }

  Future<bool> _pathIsDirectory(String raw) async {
    final String p = SourceRoots.normalizeDroppedPath(raw);
    try {
      return FileSystemEntity.typeSync(p) == FileSystemEntityType.directory;
    } catch (_) {
      return false;
    }
  }

  bool _isDirectorySync(String raw) {
    final String p = SourceRoots.normalizeDroppedPath(raw);
    try {
      return FileSystemEntity.typeSync(p) == FileSystemEntityType.directory;
    } catch (_) {
      return false;
    }
  }

  Future<void> _handleDropOnAppRow(
    InstalledIosApp app,
    DropDoneDetails details,
  ) async {
    bool isCmd(String p) {
      final String l = p.toLowerCase();
      return l.endsWith('.command') || l.endsWith('.sh');
    }

    for (final XFile f in details.files) {
      final String raw = f.path;
      if (isCmd(raw)) {
        await LinkedScripts.instance.linkToApp(app.bundleIdentifier, f);
        if (mounted) setState(() {});
        _showSnack('『${app.name}』에 실행 파일 붙였어요 · 그 줄의 「실행」');
        continue;
      }
      final String path = SourceRoots.normalizeDroppedPath(raw);
      if (await _pathIsDirectory(raw)) {
        if (await isFlutterProjectFolder(path)) {
          await ManualFolderLinks.instance.linkFolder(
            app.bundleIdentifier,
            path,
          );
          if (mounted) setState(() {});
          _showSnack('『${app.name}』에 코드 폴더 붙였어요. 파란 「재설치」를 눌러 보세요.');
        } else {
          _showSnack(
            'Flutter 폴더만 붙일 수 있어요 (안에 pubspec.yaml 이 있어야 해요).',
            isError: true,
          );
        }
        continue;
      }
      final String lower = raw.toLowerCase();
      if (lower.endsWith('.app') || lower.endsWith('.ipa')) {
        await _runInstallDrops(<XFile>[f]);
        continue;
      }
      _showSnack(
        '이 줄에는 실행 파일, 코드 폴더, 또는 .ipa / .app 만 놓을 수 있어요.',
        isError: true,
      );
    }
  }

  /// Registers every dropped **directory** as a [SourceRoots] entry (Mac tab
  /// parity) and rescans. Returns `(added, duplicates, flutterProjectCount)`.
  Future<(int, int, int)> _ingestDroppedFolders(List<XFile> files) async {
    int added = 0;
    int duplicates = 0;
    int projectCount = 0;
    for (final XFile f in files) {
      if (!await _pathIsDirectory(f.path)) continue;
      final String n = SourceRoots.normalizeDroppedPath(f.path);
      if (await SourceRoots.instance.add(n)) {
        added++;
      } else {
        duplicates++;
      }
    }
    if (added > 0 || duplicates > 0) {
      final UnifiedScanResult r = await UnifiedScanCoordinator.instance.refresh(
        scanProjects: true,
        scanMacApps: true,
        force: true,
      );
      projectCount = r.projectCount;
    }
    if (mounted) setState(() {});
    return (added, duplicates, projectCount);
  }

  Future<void> _onTopStripFolderDrop(List<XFile> files) async {
    final (int a, int d, int n) = await _ingestDroppedFolders(files);
    if (!mounted) return;
    final List<String> bits = <String>[];
    if (a > 0) bits.add('새 소스 $a곳');
    if (d > 0) bits.add('이미 있던 $d곳');
    if (a > 0 || d > 0) {
      bits.add('스캔 완료 — Mac·iPhone에서 프로젝트 짝지음');
      if (n > 0) {
        bits.add('이 창에서 Flutter $n개 인식');
      } else {
        bits.add('이 폴더 안에서 pubspec 있는 Flutter 루트는 아직 0개예요(하위 폴더를 확인)');
      }
    }
    _showSnack(
      bits.isEmpty ? '이 줄에는 폴더(소스 루트)만 놓을 수 있어요.' : bits.join(' · '),
      isError: bits.isEmpty,
    );
  }

  Future<void> _handleDropDone(DropDoneDetails details) async {
    setState(() => _isDragging = false);
    if (details.files.isEmpty) {
      _showSnack(
        '놓은 항목을 받지 못했어요. (다시 드래그하거나, 시스템 설정 → 개인 정보 보호에서 '
        'Delete Fix에 폴더 접근을 허용해 주세요.)',
        isError: true,
        action: SnackBarAction(
          label: DeleteFixStrings.current().fullDiskWhichRowHelp,
          onPressed: () => unawaited(showFullDiskAccessGuideSheet(context)),
        ),
      );
      unawaited(
        SilentLog.error(
          'drop_empty',
          'DropDoneDetails.files was empty',
          context: <String, Object?>{
            'globalPosition':
                '${details.globalPosition.dx},${details.globalPosition.dy}',
          },
        ),
      );
      return;
    }
    final Offset globalPos = details.globalPosition;
    final List<InstalledIosApp> apps = _filteredApps();

    bool isCmdPath(String p) {
      final String l = p.toLowerCase();
      return l.endsWith('.command') || l.endsWith('.sh');
    }

    final String? hitBundle = _bundleUnderDrop(globalPos, apps);
    if (hitBundle != null) {
      final InstalledIosApp app = apps.firstWhere(
        (InstalledIosApp a) => a.bundleIdentifier == hitBundle,
      );
      await _handleDropOnAppRow(app, details);
      return;
    }

    if (_hitTopInstallZone(globalPos)) {
      await _runInstallDrops(details.files);
      return;
    }

    // Same registry as the Mac tab: drop a **parent folder** anywhere on the
    // iPhone pane (not on an app row, not on the blue install tile) to scan
    // every Flutter project inside and auto-match phone apps by bundle id.
    final List<String> folderPaths = <String>[];
    for (final XFile f in details.files) {
      if (await _pathIsDirectory(f.path)) {
        folderPaths.add(SourceRoots.normalizeDroppedPath(f.path));
      }
    }
    if (folderPaths.isNotEmpty) {
      final bool cmdWithoutRow = details.files.any(
        (XFile f) => isCmdPath(f.path),
      );
      final (int added, int duplicates, int projectCount) =
          await _ingestDroppedFolders(details.files);

      final Set<String> folderSet = folderPaths.toSet();
      final List<XFile> installOnly = <XFile>[];
      for (final XFile f in details.files) {
        final String n = SourceRoots.normalizeDroppedPath(f.path);
        if (folderSet.contains(n)) continue;
        final String lower = f.path.toLowerCase();
        if (lower.endsWith('.app') || lower.endsWith('.ipa')) {
          installOnly.add(f);
        }
      }
      if (installOnly.isNotEmpty) {
        if (_selectedDeviceId != null) {
          await _runInstallDrops(installOnly);
        } else {
          _showSnack(
            '.ipa / .app 은 기기를 선택한 뒤 파란 설치 칸 위에 놓아 주세요.',
            isError: true,
          );
        }
      }

      if (added > 0 || duplicates > 0) {
        final List<String> bits = <String>[];
        if (added > 0) bits.add('새 소스 폴더 $added곳');
        if (duplicates > 0) bits.add('이미 등록된 폴더 $duplicates곳');
        bits.add('Mac 탭과 같은 목록으로 스캔했어요 — 아래 앱과 자동 짝지음');
        if (projectCount > 0) {
          bits.add('Flutter $projectCount개 인식');
        } else {
          bits.add('이 폴더 트리에서 Flutter 루트 0개 — pubspec이 있는 하위 폴더를 넣었는지 확인');
        }
        if (cmdWithoutRow) {
          bits.add('(.command/.sh 은 앱 줄 위로만)');
        }
        _showSnack(bits.join(' · '), isError: cmdWithoutRow);
      } else if (!cmdWithoutRow && installOnly.isEmpty) {
        _showSnack('폴더를 추가하지 못했어요.', isError: true);
      } else if (cmdWithoutRow && added == 0 && duplicates == 0) {
        _showSnack('실행 파일(.command/.sh)은 아래 앱 줄 위로만 놓아 주세요.', isError: true);
      }
      if (mounted) setState(() {});
      return;
    }

    if (details.files.any((XFile f) => isCmdPath(f.path))) {
      _showSnack('실행 파일은 아래 앱 이름 있는 줄 위로만 놓아 주세요.', isError: true);
      return;
    }

    _showSnack(
      '위 파란 칸(설치) 또는 아래 앱 줄 위로만 놓을 수 있어요. '
      '코드 상위 폴더는 창 빈 곳에 놓으면 전체 스캔에 넣을 수 있어요.',
      isError: true,
    );
  }

  Future<void> _runInstallDrops(List<XFile> installFiles) async {
    final deviceId = _selectedDeviceId;
    if (deviceId == null) {
      _showSnack('폰이 연결되어야 설치할 수 있어요. 케이블을 연결해 주세요.', isError: true);
      return;
    }
    final pipeline = InstallerPipeline(
      deviceId: deviceId,
      deviceDisplayName: _iphoneDisplayNameForSelection(),
    );
    setState(() => _drawerExpanded = true);
    for (final XFile f in installFiles) {
      final String norm = SourceRoots.normalizeDroppedPath(f.path);
      final String lower = norm.toLowerCase();
      if (lower.endsWith('.app') || lower.endsWith('.ipa')) {
        unawaited(
          pipeline.installFromPath(norm).then((bool ok) {
            if (ok) _refreshApps();
          }),
        );
      } else if (await isFlutterProjectFolder(norm)) {
        unawaited(
          pipeline
              .rebuildAndInstall(
                projectRoot: norm,
                bundleId: await _bundleIdFromProject(norm) ?? '',
                launchAfter: true,
              )
              .then((bool ok) {
                if (ok) _refreshApps();
              }),
        );
      } else {
        final Directory dir = Directory(norm);
        if (await dir.exists()) {
          final (int added, int dups, int pc) = await _ingestDroppedFolders(
            <XFile>[XFile(norm)],
          );
          if (!mounted) return;
          if (added > 0 || dups > 0) {
            final List<String> bits = <String>[];
            if (added > 0) bits.add('새 소스 $added곳');
            if (dups > 0) bits.add('이미 있던 $dups곳');
            bits.add('설치 칸에 놓은 폴더를 소스로 등록했어요 — 스캔 완료');
            if (pc > 0) {
              bits.add('Flutter $pc개 인식');
            } else {
              bits.add('이 경로에서 Flutter 루트 0개(pubspec)');
            }
            _showSnack(bits.join(' · '));
            unawaited(
              SilentLog.info(
                'install_drop_folder_registered',
                'path=$norm added=$added duplicates=$dups projects=$pc',
              ),
            );
          } else {
            _logInstallDropRejected(
              norm,
              leaf: norm.split('/').last,
              reason: '폴더는 있으나 소스 등록에 실패했을 수 있어요 (권한·심볼릭 링크 등).',
            );
          }
        } else {
          _logInstallDropRejected(
            norm,
            leaf: norm.split('/').last,
            reason: '디렉터리가 아니거나 읽을 수 없습니다.',
          );
        }
      }
    }
  }

  void _logInstallDropRejected(
    String norm, {
    required String leaf,
    required String reason,
  }) {
    _showSnack(
      '이 타입은 여기 맞지 않아요: $leaf',
      isError: true,
      action: SnackBarAction(
        label: DeleteFixStrings.current().fullDiskWhichRowHelp,
        onPressed: () => unawaited(showFullDiskAccessGuideSheet(context)),
      ),
    );
    unawaited(
      SilentLog.error(
        'install_drop_rejected',
        reason,
        context: <String, Object?>{'path': norm},
        pushFailureRecord: false,
      ),
    );
    unawaited(
      FailureLogStore.instance.recordToolFailure(
        '드롭 거부 (설치 칸)',
        '$reason\n경로: $norm\n'
            '설치 칸에는 Flutter 프로젝트(pubspec.yaml), .app, .ipa, '
            '또는 등록 가능한 폴더가 필요합니다.\n'
            '깊은 트리가 막히면 시스템 설정 → 개인 정보 보호 및 보안 → '
            '전체 디스크 접근에 Delete Fix를 추가해 보세요.',
      ),
    );
  }

  Future<void> _pickFolderAndInstall() async {
    final path = await FixShortcuts.pickFolder(
      prompt: '설치할 Flutter 프로젝트 폴더를 선택하세요',
    );
    if (path == null) return;
    if (!mounted) return;
    await _runInstallDrops(<XFile>[XFile(path)]);
  }

  /// Runs `scripts/build_release.sh` from the user's **source** checkout of
  /// this app (path remembered in [SelfBuildPrefs]).
  Future<void> _startSelfBuildFromMenu() async {
    String? root = await SelfBuildPrefs.getRepoRoot();
    root = _coerceSelfBuildRepoRoot(root);
    root ??= DeleteFixRepoLocator.discoverSync();
    root ??= await DeleteFixRepoLocator.discoverAsync();
    var usedPicker = false;
    if (root == null) {
      usedPicker = true;
      root = await FixShortcuts.pickFolder(
        prompt:
            'Delete Fix 소스(17AppDelete) 루트 — scripts/build_release.sh 가 있는 폴더',
      );
      if (root == null || root.isEmpty) return;
    }
    root = SourceRoots.normalizeDroppedPath(root);
    final String scriptPath = '$root/scripts/build_release.sh';
    if (!File(scriptPath).existsSync()) {
      if (!mounted) return;
      _showSnack(
        'scripts/build_release.sh 가 없어요. 더보기 메뉴에서 다시 눌러 올바른 루트를 고르세요.',
        isError: true,
      );
      await SelfBuildPrefs.clearRepoRoot();
      return;
    }
    await SelfBuildPrefs.setRepoRoot(root);
    if (!mounted) return;

    final SelfBuildCompareResult compare = await SelfBuildVersionCheck.compare(
      root,
    );
    if (!mounted) return;

    if (compare.freshness == SelfBuildFreshness.runningOlderThanInstalled) {
      _showSnack(
        '실행 중 ${compare.running.versionPlusBuild} · '
        'Applications ${compare.applications?.versionPlusBuild ?? "?"} — '
        '최신 앱은 Applications/바탕화면 바로가기로 여는 것을 권장합니다.',
      );
    }

    final bool proceed = await showSelfBuildVersionDialog(context, compare);
    if (!proceed || !mounted) return;

    if (compare.shouldOfferSkip) {
      _showSnack('그래도 빌드합니다 — scripts/build_release.sh 실행');
    } else if (!usedPicker) {
      _showSnack('소스 루트를 찾았어요 — 빌드 스크립트를 실행합니다.\n$root');
    }
    setState(() => _drawerExpanded = true);
    unawaited(runDeleteFixReleaseBuildJob(repoRoot: root));
  }

  /// Builds Delete Fix in Terminal.app — safe when in-app self-build crashes or won't compile.
  Future<void> _startSelfBuildViaTerminal({bool fullClean = false}) async {
    String? root = await SelfBuildPrefs.getRepoRoot();
    root = _coerceSelfBuildRepoRoot(root);
    root ??= DeleteFixRepoLocator.discoverSync();
    root ??= await DeleteFixRepoLocator.discoverAsync();
    if (root == null) {
      root = await FixShortcuts.pickFolder(
        prompt: 'Delete Fix 소스 루트 — scripts/build_release.sh',
      );
      if (root == null || root.isEmpty) return;
    }
    root = SourceRoots.normalizeDroppedPath(root);
    if (!File('$root/scripts/build_release.sh').existsSync()) {
      if (!mounted) return;
      _showSnack('scripts/build_release.sh 가 없어요.', isError: true);
      return;
    }
    await SelfBuildPrefs.setRepoRoot(root);
    final bool ok = await DeleteFixSelfBuildTerminal.launch(
      repoRoot: root,
      fast: !fullClean,
      fullClean: fullClean,
    );
    if (!mounted) return;
    _showSnack(
      ok
          ? 'Terminal에서 Delete Fix 빌드를 시작했어요.\n'
                '끝나면 /Applications/Delete Fix.app 을 다시 실행하세요.'
          : 'Terminal을 열지 못했어요. 아래 명령을 복사해 직접 실행하세요.',
      isError: !ok,
    );
    if (!ok) {
      await DeleteFixSelfBuildTerminal.copyRecipe(
        repoRoot: root,
        fast: !fullClean,
        fullClean: fullClean,
      );
    }
  }

  // ignore: unused_element
  Future<void> _copySelfBuildTerminalRecipe({bool fullClean = false}) async {
    String? root = await SelfBuildPrefs.getRepoRoot();
    root = _coerceSelfBuildRepoRoot(root);
    root ??= DeleteFixRepoLocator.discoverSync();
    root ??= await DeleteFixRepoLocator.discoverAsync();
    if (root == null) {
      root = await FixShortcuts.pickFolder(
        prompt: 'Delete Fix 소스 루트 — scripts/build_release.sh',
      );
      if (root == null || root.isEmpty) return;
    }
    root = SourceRoots.normalizeDroppedPath(root);
    if (!File('$root/scripts/build_release.sh').existsSync()) {
      if (!mounted) return;
      _showSnack('scripts/build_release.sh 가 없어요.', isError: true);
      return;
    }
    await SelfBuildPrefs.setRepoRoot(root);
    await DeleteFixSelfBuildTerminal.copyRecipe(
      repoRoot: root,
      fast: !fullClean,
      fullClean: fullClean,
    );
    if (!mounted) return;
    _showSnack('Delete Fix 자체 빌드 명령을 클립보드에 복사했어요 — Terminal에 붙여 넣으세요.');
  }

  /// Returns [raw] only when the folder exists and contains the release script.
  String? _coerceSelfBuildRepoRoot(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final String n = SourceRoots.normalizeDroppedPath(raw);
    if (!DeleteFixRepoLocator.isValidRepo(n)) return null;
    return n;
  }

  Future<void> _focusDropZone() async {
    final ctx = _dropZoneKey.currentContext;
    if (ctx != null) {
      await Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    }
    if (!mounted) return;
    setState(() => _pulseDropZone = true);
    Future<void>.delayed(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _pulseDropZone = false);
    });
  }

  /// Resolves an iOS bundle id for an Xcode-flavoured project. Tries the
  /// cached scan result, then a fresh recursive pbxproj search, then finally
  /// pops up an actionable dialog (Open in Xcode / Rescan) so the user can
  /// fix the project without restarting Delete Fix.
  Future<String?> _resolveIosBundleIdOrPrompt(FlutterProject p) async {
    if (p.iosBundleIds.isNotEmpty && p.iosBundleIds.first.isNotEmpty) {
      return p.iosBundleIds.first;
    }
    final String? rescanned = await _bundleIdFromProject(p.rootPath);
    if (rescanned != null && rescanned.isNotEmpty) return rescanned;
    if (!mounted) return null;
    await _showBundleIdMissingDialog(p);
    return null;
  }

  Future<void> _showBundleIdMissingDialog(FlutterProject p) async {
    final List<String> xcodes = await _findAnyXcodeProjects(
      Directory(p.rootPath),
      maxHits: 4,
      maxDepth: 4,
    );
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('iOS 번들 ID를 못 읽었어요'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '"${p.productName}" 의 Xcode 프로젝트에서 '
                'PRODUCT_BUNDLE_IDENTIFIER 값을 찾지 못했어요.',
                style: const TextStyle(height: 1.4),
              ),
              const SizedBox(height: 10),
              if (xcodes.isEmpty)
                const Text(
                  '· 이 폴더에서 .xcodeproj 자체를 찾지 못했어요. '
                  '폴더를 잘못 고른 것이 아닌지 확인해 주세요.',
                  style: TextStyle(fontSize: 12.5, height: 1.4),
                )
              else ...<Widget>[
                const Text(
                  '· 발견된 .xcodeproj:',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
                ),
                const SizedBox(height: 4),
                for (final String x in xcodes)
                  Padding(
                    padding: const EdgeInsets.only(left: 8, bottom: 2),
                    child: Text(
                      '· ${x.replaceFirst(p.rootPath, '.')}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                const SizedBox(height: 10),
                const Text(
                  '해결 방법: Xcode에서 프로젝트를 열고\n'
                  '  TARGETS → Signing & Capabilities → Bundle Identifier\n'
                  '에 값(예: com.yourname.yourapp)을 채운 뒤 저장하세요.\n'
                  '저장한 다음 「다시 스캔」 후 다시 빌드를 눌러 주세요.',
                  style: TextStyle(fontSize: 12.5, height: 1.45),
                ),
              ],
            ],
          ),
        ),
        actions: <Widget>[
          if (xcodes.isNotEmpty)
            TextButton.icon(
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text('Xcode 에서 열기'),
              onPressed: () async {
                Navigator.of(ctx).pop();
                await Process.run('open', <String>[xcodes.first]);
              },
            ),
          TextButton.icon(
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('다시 스캔'),
            onPressed: () {
              Navigator.of(ctx).pop();
              ProjectStore.instance.rescan();
            },
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('닫기'),
          ),
        ],
      ),
    );
  }

  Future<String?> _bundleIdFromProject(String projectRoot) async {
    // Flutter layout first (fast path).
    final String? fromFlutter = await _readBundleIdFromPbx(
      File('$projectRoot/ios/Runner.xcodeproj/project.pbxproj'),
    );
    if (fromFlutter != null) return fromFlutter;
    // Fallback: any `.xcodeproj` we can find under projectRoot (handles Xcode
    // workspaces where the actual project sits in a subfolder, e.g.
    // 4vpnBlocker/Veli/Veli.xcodeproj). Search up to a few levels deep.
    final List<String> xcodes = await _findAnyXcodeProjects(
      Directory(projectRoot),
      maxHits: 8,
      maxDepth: 4,
    );
    for (final String xcode in xcodes) {
      final String? id = await _readBundleIdFromPbx(
        File('$xcode/project.pbxproj'),
      );
      if (id != null) return id;
    }
    return null;
  }

  Future<String?> _readBundleIdFromPbx(File pbx) async {
    if (!await pbx.exists()) return null;
    try {
      final String text = await pbx.readAsString();
      for (final RegExpMatch m in RegExp(
        r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*([^;]+);',
      ).allMatches(text)) {
        final String id = m.group(1)!.trim().replaceAll('"', '');
        if (id.isEmpty) continue;
        if (id.endsWith('.RunnerTests')) continue;
        // Skip extension/helper targets so we return the main app's bundle id.
        if (id.endsWith('.dnsproxy') ||
            id.endsWith('.WidgetExtension') ||
            id.endsWith('.NotificationService') ||
            id.endsWith('.ShareExtension')) {
          continue;
        }
        return id;
      }
    } on FileSystemException {
      /* fall through */
    }
    return null;
  }

  Future<List<String>> _findAnyXcodeProjects(
    Directory root, {
    int maxHits = 8,
    int maxDepth = 4,
  }) async {
    final List<String> out = <String>[];
    Future<void> walk(Directory dir, int depth) async {
      if (out.length >= maxHits || depth > maxDepth) return;
      try {
        await for (final FileSystemEntity e in dir.list(followLinks: false)) {
          if (out.length >= maxHits) break;
          if (e is! Directory) continue;
          final String name = e.path.split('/').last;
          if (name.endsWith('.xcodeproj')) {
            out.add(e.path);
            continue;
          }
          if (name.startsWith('.')) continue;
          if (const <String>{
            'build',
            'DerivedData',
            'Pods',
            'node_modules',
            'Carthage',
            '.dart_tool',
            '.swiftpm',
          }.contains(name)) {
            continue;
          }
          await walk(e, depth + 1);
        }
      } on FileSystemException {
        /* ignore */
      }
    }

    await walk(root, 0);
    return out;
  }

  void _openInspector(InstalledIosApp app) {
    final deviceId = _selectedDeviceId;
    if (deviceId == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AppInspectorSheet(
        deviceId: deviceId,
        appName: app.name,
        bundleId: app.bundleIdentifier,
        canBrowseContainer: app.builtByDeveloper,
        matchedProject: _projectFor(app),
        allCrashes: _phoneCrashes,
        onJobFinished: _refreshApps,
      ),
    );
  }

  void _openDiagnostics() {
    final id = _selectedDeviceId;
    if (id == null) return;
    _diag.start(id);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DiagnosticsSheet(service: _diag),
    );
  }

  /// Mac-side mirror of [_openDiagnostics]: opens the full Mac status sheet
  /// (running apps + recent crash reports + per-process error logs).
  void _openMacDiagnostics() {
    MacDiagnosticsService.instance.start();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const MacDiagnosticsSheet(),
    );
  }

  void _openMacStorageHogs() {
    unawaited(showMacStorageHogsSheet(context));
  }

  Future<void> _openBuildShortcutsWindow() async {
    if (Platform.isMacOS) {
      try {
        await BuildShortcutsWindowLauncher.open();
        return;
      } catch (_) {
        /* fall through */
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => Theme(
          data: deleteFixLightTheme(),
          child: BuildShortcutsScreen(
            defaultPlatform: _buildShortcutPlatformForTab(_tab),
            onRunShortcut: (BuildShortcut s) => _runBuildShortcut(s),
          ),
        ),
      ),
    );
  }

  BuildShortcutPlatform _buildShortcutPlatformForTab(_TopTab tab) {
    switch (tab) {
      case _TopTab.android:
        return BuildShortcutPlatform.android;
      case _TopTab.mac:
        return BuildShortcutPlatform.mac;
      case _TopTab.iphone:
        return BuildShortcutPlatform.iphone;
    }
  }

  Future<BuildShortcutRunResult> _runBuildShortcut(
    BuildShortcut shortcut,
  ) async {
    final BuildShortcutRunResult result = await BuildShortcutsRunner.run(
      shortcut,
      liveIphoneDeviceId: _selectedDeviceId,
      liveIphoneDeviceName: _iphoneDisplayNameForSelection(),
      snackContext: mounted ? context : null,
    );
    if (mounted) {
      _showSnack(result.message, isError: !result.ok);
    }
    return result;
  }

  // ignore: unused_element
  Future<void> _pinProjectToBuildShortcuts(FlutterProject project) async {
    final BuildShortcutPlatform platform = _buildShortcutPlatformForTab(_tab);
    final BuildShortcut? added = await BuildShortcutsStore.instance.addProject(
      project: project,
      platform: platform,
    );
    if (!mounted) return;
    if (added == null) {
      _showSnack('바로가기를 추가하지 못했어요.', isError: true);
      return;
    }
    _showSnack('▌ 바로가기 추가: ${added.label} → ${platform.label}');
  }

  /// Registers IPC handlers for secondary launcher windows ([LauncherIpc]).
  Future<void> _registerLauncherIpc() async {
    await LauncherIpc.registerMain(
      LauncherIpcMainBindings(
        buildIosSnapshot: () async {
          final List<Map<String, dynamic>> apps = _filteredApps().map((
            InstalledIosApp a,
          ) {
            final FlutterProject? p = _projectFor(a);
            return <String, dynamic>{
              'name': a.name,
              'bundleIdentifier': a.bundleIdentifier,
              'version': a.version,
              'builtByDeveloper': a.builtByDeveloper,
              'removable': a.removable,
              if (p != null) 'projectRoot': p.rootPath,
              if (p != null) 'projectPackageName': p.packageName,
              if (p?.recentMacAppPath != null)
                'recentMacAppPath': p!.recentMacAppPath,
            };
          }).toList();
          String label = 'iPhone';
          final String? did = _selectedDeviceId;
          if (did != null) {
            for (final _IosDevice d in _devices) {
              if (d.identifier == did) {
                label = d.name;
                break;
              }
            }
          }
          return <String, dynamic>{
            'deviceLabel': label,
            'apps': apps,
            'busyBundleIds': _busyBundleIds.toList(),
          };
        },
        getIosInstallCandidates: () async {
          final String? deviceId = _selectedDeviceId;
          await UnifiedScanCoordinator.instance.refresh(
            refreshDeployBacklog: true,
            iphoneApps: _apps,
          );
          final List<DeployBacklogEntry> sourceApps = DeployBacklogService
              .instance
              .allEntries
              .where(
                (DeployBacklogEntry e) =>
                    e.platform == DeployPlatform.iphone &&
                    e.bundleId?.isNotEmpty == true,
              )
              .toList(growable: false);
          if (deviceId == null ||
              !_devices.any((_IosDevice d) => d.identifier == deviceId)) {
            return <String, dynamic>{
              'connected': false,
              'inventoryVerified': false,
              'sourceApps': sourceApps
                  .map(
                    (DeployBacklogEntry e) => <String, Object?>{
                      'name': e.displayTitle,
                      'bundleId': e.bundleId,
                      'version': e.localVersion,
                      'projectRoot': e.projectRoot,
                      'excluded': e.excluded,
                    },
                  )
                  .toList(),
              'candidates': <Object>[],
            };
          }
          final List<DeployBacklogEntry> excluded = sourceApps
              .where((DeployBacklogEntry e) => e.excluded)
              .toList(growable: false);
          final List<DeployBacklogEntry> candidates = sourceApps
              .where((DeployBacklogEntry e) => !e.excluded && e.needsDeploy)
              .toList(growable: false);
          final bool connected =
              _deviceLink.deviceId == deviceId && _deviceLink.isConnected;
          final bool inventoryVerified =
              _appsInventoryOk && _appsInventoryDeviceId == deviceId;
          return <String, dynamic>{
            'connected': connected,
            'inventoryVerified': inventoryVerified,
            'device': _devices
                .firstWhere((_IosDevice d) => d.identifier == deviceId)
                .name,
            'deviceId': deviceId,
            'installedApps': _apps
                .map(
                  (InstalledIosApp a) => <String, Object?>{
                    'name': a.name,
                    'bundleId': a.bundleIdentifier,
                    'version': a.version,
                    'builtByDeveloper': a.builtByDeveloper,
                    'removable': a.removable,
                  },
                )
                .toList(),
            'sourceApps': sourceApps
                .map(
                  (DeployBacklogEntry e) => <String, Object?>{
                    'name': e.displayTitle,
                    'bundleId': e.bundleId,
                    'version': e.localVersion,
                    'projectRoot': e.projectRoot,
                    'excluded': e.excluded,
                  },
                )
                .toList(),
            'candidates': candidates
                .map(
                  (DeployBacklogEntry e) => <String, Object?>{
                    'name': e.displayTitle,
                    'bundleId': e.bundleId,
                    'version': e.localVersion,
                    'projectRoot': e.projectRoot,
                  },
                )
                .toList(),
            'excluded': excluded
                .map((DeployBacklogEntry e) => e.displayTitle)
                .toList(),
          };
        },
        installIosCandidates: (List<String> roots, String expectedDeviceId) async {
          final String? deviceId = _selectedDeviceId;
          if (deviceId == null ||
              deviceId != expectedDeviceId ||
              !_devices.any((_IosDevice d) => d.identifier == deviceId) ||
              _deviceLink.deviceId != deviceId ||
              !_deviceLink.isConnected) {
            return <String, dynamic>{
              'started': false,
              'message':
                  '확인한 iPhone이 현재 선택된 기기와 다르거나 연결을 확인하지 못했습니다. 설치를 시작하지 않았습니다.',
            };
          }

          // Re-read the physical device after the chat's confirmation dialog.
          // The inventory shown in chat can become stale while the user decides.
          late final List<InstalledIosApp> freshInstalledApps;
          try {
            freshInstalledApps = await _fetchInstalledAppsForDevice(deviceId);
          } catch (_) {
            return <String, dynamic>{
              'started': false,
              'message':
                  'iPhone의 최신 설치 앱 목록을 다시 읽지 못했습니다. 연결·잠금 상태를 확인한 뒤 다시 시도해 주세요. 설치는 시작하지 않았습니다.',
            };
          }
          if (!mounted ||
              _selectedDeviceId != deviceId ||
              !_devices.any((_IosDevice d) => d.identifier == deviceId) ||
              _deviceLink.deviceId != deviceId ||
              !_deviceLink.isConnected ||
              freshInstalledApps.isEmpty) {
            return <String, dynamic>{
              'started': false,
              'message': 'iPhone 연결 또는 최신 앱 목록을 확인하지 못했습니다. 설치를 시작하지 않았습니다.',
            };
          }
          setState(() {
            _apps = freshInstalledApps;
            _appsAt = DateTime.now();
            _appsInventoryOk = true;
            _appsInventoryDeviceId = deviceId;
            _appsLoadError = null;
          });
          await UnifiedScanCoordinator.instance.refresh(
            refreshDeployBacklog: true,
            iphoneApps: freshInstalledApps,
          );
          if (!mounted ||
              _selectedDeviceId != deviceId ||
              _deviceLink.deviceId != deviceId ||
              !_deviceLink.isConnected ||
              !_appsInventoryOk ||
              _appsInventoryDeviceId != deviceId) {
            return <String, dynamic>{
              'started': false,
              'message':
                  '확인 중 iPhone 연결 또는 앱 목록이 바뀌어 설치를 시작하지 않았습니다. 목록을 다시 확인해 주세요.',
            };
          }
          final Set<String> requested = roots.toSet();
          final List<DeployBacklogEntry> selected = DeployBacklogService
              .instance
              .allEntries
              .where(
                (DeployBacklogEntry e) =>
                    e.platform == DeployPlatform.iphone &&
                    requested.contains(e.projectRoot) &&
                    !e.excluded &&
                    e.needsDeploy &&
                    e.canQueue,
              )
              .toList(growable: false);
          if (selected.isEmpty) {
            return <String, dynamic>{
              'started': false,
              'message': '선택한 앱 중 현재 설치 가능한 후보가 없습니다. 목록을 다시 확인해 주세요.',
            };
          }
          final String deviceName = _devices
              .firstWhere((_IosDevice d) => d.identifier == deviceId)
              .name;
          final DeployQueueRunReport report =
              await DeployQueueRunner.runSelected(
                entries: selected,
                iphoneDeviceId: deviceId,
                iphoneDeviceName: deviceName,
              );
          return <String, dynamic>{
            'started': report.attempted > 0,
            'attempted': report.attempted,
            'succeeded': report.succeeded,
            'failed': report.failed,
            'skipped': report.skipped,
            'message': report.message,
          };
        },
        openDeployBacklog: () =>
            _openDeployBacklogSheet(platform: DeployPlatform.iphone),
        openIosApps: () async {
          if (!mounted) return;
          setState(() => _tab = _TopTab.iphone);
        },
        openMacApps: () async {
          if (!mounted) return;
          setState(() => _tab = _TopTab.mac);
        },
        excludeIosProjects: (List<String> roots) async {
          final Set<String> allowedRoots = DeployBacklogService
              .instance
              .allEntries
              .where(
                (DeployBacklogEntry e) => e.platform == DeployPlatform.iphone,
              )
              .map((DeployBacklogEntry e) => e.projectRoot)
              .toSet();
          for (final String root in roots.toSet().intersection(allowedRoots)) {
            await DeployTrackStore.instance.setExcluded(
              projectRoot: root,
              platform: DeployPlatform.iphone,
              excluded: true,
            );
            DeployBacklogService.instance.applyEntryTrackPatch(
              projectRoot: root,
              platform: DeployPlatform.iphone,
              excluded: true,
            );
          }
        },
        reinstallIosByBundleId: (String bid) async {
          final InstalledIosApp? app = _findIosApp(bid);
          if (app != null) await _reinstall(app);
        },
        reinstallIosSiblingByBundleId: (String bid) async {
          final InstalledIosApp? app = _findIosApp(bid);
          if (app != null) await _reinstallAsSeparateApp(app);
        },
        launchIosByBundleId: (String bid) async {
          final InstalledIosApp? app = _findIosApp(bid);
          if (app != null) await _launch(app);
        },
        launchIosWithLogByBundleId: (String bid) async {
          final InstalledIosApp? app = _findIosApp(bid);
          if (app != null) await _launchWithLiveLog(app);
        },
        uninstallIosByBundleId: (String bid) async {
          final InstalledIosApp? app = _findIosApp(bid);
          if (app != null) await _uninstall(app);
        },
        openInspectorIosByBundleId: (String bid) async {
          final InstalledIosApp? app = _findIosApp(bid);
          if (app != null) _openInspector(app);
        },
        buildMacSnapshot: () async => <String, dynamic>{
          'apps': MacAppStore.instance.apps
              .map((MacApp e) => e.toJson())
              .toList(),
          'scanning': MacAppStore.instance.scanning,
        },
        getProjectDiscoverySnapshot: (String query) async {
          final Map<String, Object?> snapshot =
              await ProjectDiscoverySnapshot.read(query);
          final String q = query.trim().toLowerCase();
          final bool deviceConnected =
              _selectedDeviceId != null &&
              _devices.any((d) => d.identifier == _selectedDeviceId);
          final List<Map<String, Object?>> iphoneMatches =
              <Map<String, Object?>>[];
          if (deviceConnected) {
            for (final InstalledIosApp app in _apps) {
              final FlutterProject? project = _projectFor(app);
              if (project == null) continue;
              final bool queryMatches =
                  q.isEmpty ||
                  <String>[
                    app.name,
                    app.bundleIdentifier,
                    project.productName,
                    project.packageName,
                    project.rootPath.split(Platform.pathSeparator).last,
                  ].any(
                    (String value) =>
                        value.isNotEmpty && q.contains(value.toLowerCase()),
                  );
              if (!queryMatches && snapshot['namedProjectMatchCount'] != 0) {
                continue;
              }
              iphoneMatches.add(<String, Object?>{
                'app': app.name,
                'bundleId': app.bundleIdentifier,
                'project': project.productName,
                'projectRoot': project.rootPath,
                'match': 'iOS bundle ID',
              });
            }
          }
          snapshot['iphoneInventory'] = <String, Object?>{
            'connected': deviceConnected,
            'installedAppCount': deviceConnected ? _apps.length : null,
          };
          snapshot['matchedIphoneAppCount'] = iphoneMatches.length;
          snapshot['iphoneAppMatches'] = iphoneMatches
              .take(12)
              .toList(growable: false);
          return snapshot;
        },
        launchMacAtPath: (String bundlePath) async {
          await launchMacApp(bundlePath);
        },
        revealMacPath: (String bundlePath) async {
          await Process.run('open', <String>['-R', bundlePath]);
        },
        buildShortcutsSnapshot: () async {
          await BuildShortcutsStore.instance.load();
          final List<String> busy = <String>[];
          for (final BuildShortcut s in BuildShortcutsStore.instance.items) {
            if (BuildShortcutsRunner.isProjectBusy(s.projectRoot)) {
              busy.add(s.projectRoot);
            }
          }
          String iphoneLabel = 'iPhone';
          final String? did = _selectedDeviceId;
          if (did != null) {
            for (final _IosDevice d in _devices) {
              if (d.identifier == did) {
                iphoneLabel = d.name;
                break;
              }
            }
          }
          final ConnectedAndroidDevice? android =
              await AndroidDeviceProbe.pickDefaultReadyDevice();
          return <String, dynamic>{
            'shortcuts': BuildShortcutsStore.instance.items
                .map((BuildShortcut s) => s.toJson())
                .toList(),
            'busyRoots': busy,
            'iphoneDeviceLabel': iphoneLabel,
            'androidDeviceLabel': android?.displayLabel ?? 'Android',
          };
        },
        runBuildShortcutById: (String id) async {
          await BuildShortcutsStore.instance.load();
          BuildShortcut? shortcut;
          for (final BuildShortcut s in BuildShortcutsStore.instance.items) {
            if (s.id == id) {
              shortcut = s;
              break;
            }
          }
          if (shortcut == null) {
            return <String, dynamic>{'ok': false, 'message': '바로가기를 찾지 못했어요.'};
          }
          final BuildShortcutRunResult result = await _runBuildShortcut(
            shortcut,
          );
          return <String, dynamic>{'ok': result.ok, 'message': result.message};
        },
        addBuildShortcutFromPath:
            ({required String droppedPath, required String platform}) async {
              final BuildShortcutPlatform? p = BuildShortcutPlatform.tryParse(
                platform,
              );
              if (p == null) {
                return <String, dynamic>{'ok': false};
              }
              final BuildShortcut? added = await BuildShortcutsStore.instance
                  .addFromDroppedPath(droppedPath: droppedPath, platform: p);
              return <String, dynamic>{'ok': added != null};
            },
        removeBuildShortcutById: (String id) async {
          await BuildShortcutsStore.instance.remove(id);
        },
        retryFailedJob: _retryFailedJobForOnlyChat,
      ),
    );
  }

  InstalledIosApp? _findIosApp(String bundleIdentifier) {
    for (final InstalledIosApp a in _apps) {
      if (a.bundleIdentifier == bundleIdentifier) return a;
    }
    return null;
  }

  /// Springboard-style grid (icons + names + 실행/재설치). macOS tab opens the
  /// Mac launcher; iPhone tab opens the device-app launcher.
  Future<void> _openAppLauncherMode() async {
    if (Platform.isMacOS) {
      try {
        if (_tab == _TopTab.mac) {
          if (await LauncherNativeWindow.showExisting('mac')) return;
          await LauncherNativeWindow.open('mac');
          return;
        }
        final String? deviceId = _selectedDeviceId;
        if (deviceId == null) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('먼저 상단에서 아이폰 기기를 선택해 주세요.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
          return;
        }
        if (await LauncherNativeWindow.showExisting('iphone')) return;
        await LauncherNativeWindow.open('iphone');
        return;
      } catch (_) {
        /* fall through */
      }
    }

    if (!mounted) return;

    if (_tab == _TopTab.mac) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => Theme(
            data: deleteFixLightTheme(),
            child: const MacAppLauncherScreen(),
          ),
        ),
      );
      return;
    }

    final String? deviceId = _selectedDeviceId;
    if (deviceId == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('먼저 상단에서 아이폰 기기를 선택해 주세요.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    String deviceLabel = 'iPhone';
    for (final _IosDevice d in _devices) {
      if (d.identifier == deviceId) {
        deviceLabel = d.name;
        break;
      }
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => Theme(
          data: deleteFixLightTheme(),
          child: IosAppLauncherScreen(
            deviceLabel: deviceLabel,
            getApps: _filteredApps,
            isBusy: (String id) => _busyBundleIds.contains(id),
            resolveProject: _projectFor,
            onReinstall: _reinstall,
            onReinstallAsSeparateApp: _reinstallAsSeparateApp,
            onLaunch: _launch,
            onLaunchWithLog: _launchWithLiveLog,
            onMore: _openInspector,
            onUninstall: _uninstall,
          ),
        ),
      ),
    );
  }

  void _openInternalLog() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const InternalLogView(),
    );
  }

  Future<void> _launchWithLiveLog(InstalledIosApp app) async {
    final deviceId = _selectedDeviceId;
    if (deviceId == null) return;
    final FlutterProject? project = _projectFor(app);
    setState(() => _drawerExpanded = true);
    unawaited(
      IphoneDeviceLogStream.startSession(
        coreDeviceUuid: deviceId,
        bundleId: app.bundleIdentifier,
        processName: app.name,
        projectRoot: project?.rootPath,
        deviceLabel: app.name,
      ),
    );
    await InstallerPipeline(
      deviceId: deviceId,
    ).launch(app.bundleIdentifier, streamConsole: true);
  }

  Future<void> _startIphoneLiveDebugSession({
    String? bundleId,
    String? processName,
    String? projectRoot,
  }) async {
    final String? deviceId = _selectedDeviceId;
    if (deviceId == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('▌ iPhone을 선택한 뒤 다시 시도하세요 (USB 직결 권장).'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    setState(() => _drawerExpanded = true);
    await IphoneDeviceLogStream.startSession(
      coreDeviceUuid: deviceId,
      bundleId: bundleId,
      processName: processName,
      projectRoot: projectRoot,
    );
  }

  void _openCrashesSheet() {
    final deviceId = _selectedDeviceId;
    if (deviceId == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AllCrashesSheet(
        deviceId: deviceId,
        crashes: _phoneCrashes,
        onRefresh: _refreshCrashes,
        loading: _loadingCrashes,
      ),
    );
  }

  List<InstalledIosApp> _filteredApps() {
    return _apps.where((InstalledIosApp a) {
      if (_showOnlyDevApps && !a.builtByDeveloper) return false;
      if (_query.isEmpty) return true;
      return a.name.toLowerCase().contains(_query) ||
          a.bundleIdentifier.toLowerCase().contains(_query);
    }).toList();
  }

  Widget _buildBuildSidebar(BuildContext context) {
    final List<FlutterProject> projects = ProjectStore.instance.projects;
    final int matchedPhoneApps = _apps
        .where(
          (InstalledIosApp a) => projects.any(
            (FlutterProject p) => p.iosBundleIds.contains(a.bundleIdentifier),
          ),
        )
        .length;
    final int projectsWithBuilds = projects
        .where((FlutterProject p) => p.recentMacAppPath != null)
        .length;
    final Widget sourcePanel = SourceRootsPanel(
      roots: SourceRoots.instance.roots,
      scanning: ProjectStore.instance.scanning,
      projects: projects,
      projectsWithBuilds: projectsWithBuilds,
      matchedAppCount: matchedPhoneApps,
      scannedAt: ProjectStore.instance.scannedAt,
      currentlyScanning: ProjectStore.instance.currentPath,
      foundDuringScan: ProjectStore.instance.foundDuringScan,
      focusedRootPath: _focusedIphoneRootPath,
      onRemove: (String p) async {
        await SourceRoots.instance.remove(p);
        if (_focusedIphoneRootPath == p) {
          setState(() => _focusedIphoneRootPath = null);
        }
        unawaited(_scanProjects());
      },
      onRescan: () => unawaited(_scanProjects()),
      onFocus: (String? p) => setState(() => _focusedIphoneRootPath = p),
      matchLabel: '$matchedPhoneApps개가 폰에 설치돼 있음',
      buildOverrideEnabled: _iosTargetReadyForBuild,
      buildOverrideIcon: IosSimulatorModeController.instance.active
          ? Icons.developer_mode_rounded
          : Icons.phone_iphone_rounded,
      buildOverrideTooltip: _iosTargetReadyForBuild
          ? (IosSimulatorModeController.instance.active
                ? '시뮬레이터 — Terminal에서 빌드·실행'
                : 'Terminal.app에서 빌드·설치 (Delete Fix 안 installer 안 씀)')
          : '폰을 선택하거나 시뮬 모드를 켜 주세요',
      busyRoots: _busyIphoneProjectRoots,
      onTerminalBuildToPhone: _iosTargetReadyForBuild
          ? (
              BuildContext ctx,
              FlutterProject p, {
              bool nativeInstallAsSeparateApp = false,
              bool flutterInstallAsSeparateApp = false,
            }) => _launchIphoneBuildViaTerminal(
              p,
              nativeInstallAsSeparateApp: nativeInstallAsSeparateApp,
              flutterInstallAsSeparateApp: flutterInstallAsSeparateApp,
            )
          : null,
      onBuildFlutterOverride:
          (
            BuildContext ctx,
            FlutterProject p, {
            bool nativeInstallAsSeparateApp = false,
            bool flutterInstallAsSeparateApp = false,
          }) => _startIphoneProjectBuild(
            p,
            nativeInstallAsSeparateApp: nativeInstallAsSeparateApp,
            flutterInstallAsSeparateApp: flutterInstallAsSeparateApp,
          ),
      onCopyPhoneTerminalRecipe: _iosTargetReadyForBuild
          ? (BuildContext ctx, FlutterProject p) =>
                _copyPhoneTerminalRecipeForProject(p, siblingApp: false)
          : null,
      onCopySiblingPhoneTerminalRecipe: _iosTargetReadyForBuild
          ? (BuildContext ctx, FlutterProject p) =>
                _copyPhoneTerminalRecipeForProject(p, siblingApp: true)
          : null,
      onWirelessDeployToPhone:
          (
            BuildContext ctx,
            FlutterProject p, {
            bool flutterInstallAsSeparateApp = false,
          }) => _wirelessDeployProject(
            p,
            flutterInstallAsSeparateApp: flutterInstallAsSeparateApp,
          ),
      onRename: (FlutterProject p, String newName) =>
          _renameProject(p, newName),
      onBuildHealthScan: () => ProjectBuildHealthSheet.show(context),
      deviceName: _iphoneDisplayNameForSelection(),
    );
    return Container(
      width: 290,
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        border: Border(right: BorderSide(color: Colors.grey.shade200)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          IphoneActionHeader(
            targetReady: _iosTargetReadyForBuild,
            deviceName: _iphoneDisplayNameForSelection(),
            scanning: ProjectStore.instance.scanning,
            onRescan: () => unawaited(_scanProjects()),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(10),
              child: sourcePanel,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIphoneCommandCenter(BuildContext context) {
    final List<FlutterProject> projects = ProjectStore.instance.projects;
    final int matchedPhoneApps = _apps
        .where(
          (InstalledIosApp a) => projects.any(
            (FlutterProject p) => p.iosBundleIds.contains(a.bundleIdentifier),
          ),
        )
        .length;
    return IphoneCommandCenter(
      projects: projects,
      phoneAppCount: matchedPhoneApps,
      scanning: ProjectStore.instance.scanning,
      targetReady: _iosTargetReadyForBuild,
      deviceName: _iphoneDisplayNameForSelection(),
      busyRoots: _busyIphoneProjectRoots,
      onRescan: () => unawaited(_scanProjects()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final DeleteFixStrings s = DeleteFixStrings.current();
    final visibleApps = _filteredApps();
    final pinnedSet = PinnedApps.instance.ids;
    final pinned = visibleApps
        .where((InstalledIosApp a) => pinnedSet.contains(a.bundleIdentifier))
        .toList();
    final rest = visibleApps
        .where((InstalledIosApp a) => !pinnedSet.contains(a.bundleIdentifier))
        .toList();

    final scaffold = Scaffold(
      appBar: AppBar(
        title: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text('Delete Fix'),
              if (deleteFixHotReloadSafeSession) ...<Widget>[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDCEBFF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'HOT RELOAD · DEBUG',
                    style: TextStyle(
                      color: Color(0xFF174EA6),
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.apps_rounded, size: 20),
                label: Text(
                  s.appLauncher,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                onPressed: () => unawaited(_openAppLauncherMode()),
              ),
              const SizedBox(width: 12),
              _RefreshChip(
                strings: s,
                busy: _refreshingAll,
                lastDevicesAt: _devicesAt,
                lastAppsAt: _appsAt,
                onTap: _refreshAll,
              ),
              if (_tab == _TopTab.iphone) ...<Widget>[
                const SizedBox(width: 10),
                ListenableBuilder(
                  listenable: IosSimulatorModeController.instance,
                  builder: (BuildContext context, Widget? child) {
                    if (IosSimulatorModeController.instance.active) {
                      return Material(
                        color: const Color(0xFFE8DEFF),
                        borderRadius: BorderRadius.circular(20),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                Icons.developer_mode_rounded,
                                size: 16,
                                color: Colors.purple.shade800,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '시뮬',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                  color: Colors.purple.shade900,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    return ListenableBuilder(
                      listenable: _deviceLink,
                      builder: (BuildContext context, Widget? child) {
                        return DeviceConnectionStatusBar(
                          strings: s,
                          compact: true,
                          status: _deviceLink.status,
                          deviceName: _deviceLink.deviceName,
                          wirelessConnected: _selectedDeviceHasWirelessTunnel,
                          onRefresh: _refreshDevices,
                        );
                      },
                    );
                  },
                ),
              ],
            ],
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(30),
          child: AppBuildIdentityFooter(
            onTap: () =>
                AppBuildIdentity.instance.copyVersionToClipboard(context),
            onLongPress: _showAboutBuildDialog,
          ),
        ),
        actions: <Widget>[
          const StorageReportHandoffAction(),
          ListenableBuilder(
            listenable: LocaleController.instance,
            builder: (BuildContext _, Widget? _) {
              final AppLanguageMode m = LocaleController.instance.mode;
              return PopupMenuButton<AppLanguageMode>(
                tooltip: s.languageMenuTooltip,
                icon: const Icon(Icons.translate_rounded),
                onSelected: (AppLanguageMode v) async {
                  await LocaleController.instance.setMode(v);
                  if (mounted) setState(() {});
                },
                itemBuilder: (BuildContext _) =>
                    <PopupMenuEntry<AppLanguageMode>>[
                      CheckedPopupMenuItem<AppLanguageMode>(
                        value: AppLanguageMode.system,
                        checked: m == AppLanguageMode.system,
                        child: Text(s.languageFollowSystem),
                      ),
                      CheckedPopupMenuItem<AppLanguageMode>(
                        value: AppLanguageMode.english,
                        checked: m == AppLanguageMode.english,
                        child: Text(s.languageEnglish),
                      ),
                      CheckedPopupMenuItem<AppLanguageMode>(
                        value: AppLanguageMode.korean,
                        checked: m == AppLanguageMode.korean,
                        child: Text(s.languageKorean),
                      ),
                      CheckedPopupMenuItem<AppLanguageMode>(
                        value: AppLanguageMode.japanese,
                        checked: m == AppLanguageMode.japanese,
                        child: Text(s.languageJapanese),
                      ),
                    ],
              );
            },
          ),
          IconButton(
            tooltip: s.refreshAllTooltip,
            onPressed: _refreshingAll ? null : _refreshAll,
            icon: _refreshingAll
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: s.aiChatTooltip,
            onPressed: _openAiChat,
            icon: const Icon(Icons.chat_bubble_outline_rounded),
          ),
          ListenableBuilder(
            listenable: FailureLogStore.instance,
            builder: (BuildContext context, Widget? _) {
              final int n = FailureLogStore.instance.openCount;
              return Badge(
                isLabelVisible: n > 0,
                label: Text(
                  n > 99 ? '99+' : '$n',
                  style: const TextStyle(fontSize: 10),
                ),
                child: IconButton(
                  tooltip: s.failuresLogTooltip,
                  onPressed: () => showFailureLogSheet(context),
                  icon: const Icon(Icons.warning_amber_rounded),
                ),
              );
            },
          ),
          IconButton(
            tooltip: s.onboardingReplayTooltip,
            onPressed: () => setState(() => _showOnboarding = true),
            icon: const Icon(Icons.help_outline_rounded),
          ),
          ListenableBuilder(
            listenable: MemorySafeModeController.instance,
            builder: (BuildContext _, Widget? child) {
              final bool memSafe = MemorySafeModeController.instance.active;
              return PopupMenuButton<String>(
                tooltip: s.moreMenuTooltip,
                icon: const Icon(Icons.more_vert_rounded),
                onSelected: (String value) {
                  switch (value) {
                    case 'devices':
                      unawaited(_refreshDevices());
                      break;
                    case 'toggle_wireless_ios':
                      unawaited(_toggleWirelessIosDevices());
                      break;
                    case 'toggle_memory_safe':
                      unawaited(_toggleMemorySafeMode());
                      break;
                    case 'ios_build_routing':
                      unawaited(showBuildRoutingSettingsSheet(context));
                      break;
                    case 'build_output_info':
                      unawaited(showBuildOutputInfoSheet(context));
                      break;
                    case 'android_apk':
                      unawaited(_openAndroidApkTab());
                      break;
                    case 'wireless_setup_guide':
                      unawaited(_showWirelessSetupGuide());
                      break;
                    case 'iphone_link_context':
                      unawaited(
                        showMacIphoneLinkContextSheet(
                          context,
                          coreDeviceIdHint: _selectedDeviceId,
                        ),
                      );
                      break;
                    case 'live_device_diagnose':
                      unawaited(
                        DeviceDiagnosePanel.show(
                          context,
                          expectedUdid: _selectedDeviceId,
                        ),
                      );
                      break;
                    case 'iphone_live_debug':
                      unawaited(_startIphoneLiveDebugSession());
                      break;
                    case 'phone_diagnostics':
                      _openDiagnostics();
                      break;
                    case 'mac_diagnostics':
                      _openMacDiagnostics();
                      break;
                    case 'phone_crashes':
                      _openCrashesSheet();
                      break;
                    case 'projects':
                      unawaited(_scanProjects());
                      break;
                    case 'apps':
                      _refreshApps();
                      break;
                    case 'log':
                    case 'app_console':
                      _openInternalLog();
                      break;
                    case 'failures':
                      showFailureLogSheet(context);
                      break;
                    case 'activity_bundle':
                      unawaited(_quickCopyUnresolvedFailures());
                      break;
                    case 'launcher':
                      unawaited(_openAppLauncherMode());
                      break;
                    case 'build_shortcuts':
                      unawaited(_openBuildShortcutsWindow());
                      break;
                    case 'about_build':
                      _showAboutBuildDialog();
                      break;
                    case 'ai_chat':
                      _openAiChat();
                      break;
                    case 'ai_history':
                      _openAiHistory();
                      break;
                    case 'ai_settings':
                      unawaited(showAiSettingsSheet(context));
                      break;
                    case 'recovery_auto_open':
                      _showRecoveryAutoOpenDialog();
                      break;
                    case 'self_build':
                      unawaited(_startSelfBuildFromMenu());
                      break;
                    case 'self_build_terminal':
                      unawaited(_startSelfBuildViaTerminal());
                      break;
                    case 'self_build_terminal_full':
                      unawaited(_startSelfBuildViaTerminal(fullClean: true));
                      break;
                    case 'storage_hogs':
                      _openMacStorageHogs();
                      break;
                    case 'full_disk_guide':
                      unawaited(showFullDiskAccessGuideSheet(context));
                      break;
                    case 'full_disk':
                      unawaited(FixShortcuts.openFullDiskAccessSettings());
                      break;
                  }
                },
                itemBuilder: (BuildContext _) => <PopupMenuEntry<String>>[
                  const PopupMenuItem<String>(
                    value: 'devices',
                    child: ListTile(
                      leading: Icon(Icons.devices_other_rounded),
                      title: Text('기기 다시 검색'),
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'toggle_wireless_ios',
                    child: ListTile(
                      leading: Icon(
                        _showWirelessIosDevices
                            ? Icons.check_box_rounded
                            : Icons.check_box_outline_blank_rounded,
                      ),
                      title: const Text('무선(Network) 기기 목록에 포함'),
                      subtitle: const Text(
                        '끄면 USB 케이블만 표시합니다. 무선과 USB는 Xcode/CoreDevice에서 별 경로입니다.',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'toggle_memory_safe',
                    child: ListTile(
                      leading: Icon(
                        memSafe
                            ? Icons.check_box_rounded
                            : Icons.check_box_outline_blank_rounded,
                      ),
                      title: const Text('메모리 절약 모드'),
                      subtitle: const Text(
                        'iPhone 진단 폴링 느림 · 첫 기기 검색 약간 지연 (RAM 부족 시)',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'android_apk',
                    child: ListTile(
                      leading: Icon(
                        Icons.android_rounded,
                        color: Colors.green.shade700,
                      ),
                      title: const Text('Android APK (카톡으로 보내기)'),
                      subtitle: const Text(
                        '상단 Android 탭 열기 · Flutter APK 빌드·공유',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'ios_build_routing',
                    child: ListTile(
                      leading: Icon(Icons.terminal_rounded),
                      title: Text('빌드 · Terminal · Android 설정'),
                      subtitle: Text(
                        'Terminal / 자동 재시도 / Android 탭 표시',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'build_output_info',
                    child: ListTile(
                      leading: Icon(Icons.folder_special_rounded),
                      title: Text('빌드 출력 · 정보 센터'),
                      subtitle: Text(
                        'APK·build 폴더 위치 / 카톡용 출력 경로 변경',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'wireless_setup_guide',
                    child: ListTile(
                      leading: Icon(Icons.wifi_rounded),
                      title: Text('무선 배포 · 설정 안내 (Wi‑Fi)'),
                      subtitle: Text(
                        'Xcode Connect via network · 단계별 체크리스트',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'iphone_link_context',
                    child: ListTile(
                      leading: const Icon(Icons.security_rounded),
                      title: const Text('Mac↔iPhone 연결·보안 진단'),
                      subtitle: Text(
                        s.iphoneLinkContextTooltip,
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'live_device_diagnose',
                    child: ListTile(
                      leading: Icon(Icons.health_and_safety_rounded),
                      title: Text('연결 진단 (라이브) · 복사'),
                      subtitle: Text(
                        'Finder는 보이는데 앱은 못 본다고 할 때 — 양쪽 계층을 동시에 비춰주고 클립보드로 복사',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'iphone_live_debug',
                    child: ListTile(
                      leading: Icon(Icons.phone_iphone_rounded),
                      title: Text('iPhone 라이브 로그 + 미러링'),
                      subtitle: Text(
                        'idevicesyslog → 작업 창 · 오류 자동 복사 · agent_live_context',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'phone_diagnostics',
                    enabled: _selectedDeviceId != null,
                    child: ListTile(
                      leading: const Icon(Icons.monitor_heart_rounded),
                      title: Text(s.phoneDiagnosticsTooltip),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'mac_diagnostics',
                    child: ListTile(
                      leading: const Icon(Icons.desktop_mac_rounded),
                      title: Text(s.macDiagnosticsTooltip),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'phone_crashes',
                    enabled: _selectedDeviceId != null,
                    child: ListTile(
                      leading: const Icon(Icons.bug_report_outlined),
                      title: Text(s.crashesTooltip),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'apps',
                    child: ListTile(
                      leading: Icon(Icons.refresh_rounded),
                      title: Text('앱 목록 새로고침'),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'build_shortcuts',
                    child: ListTile(
                      leading: Icon(Icons.bolt_rounded),
                      title: Text('빌드 바로가기'),
                      subtitle: Text(
                        '아이콘 탭 = Terminal 빌드·설치 · 별도 창',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'launcher',
                    child: ListTile(
                      leading: Icon(Icons.apps_rounded),
                      title: Text('앱 형식으로 보기'),
                      subtitle: Text(
                        '아이콘·이름 런처 화면',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'about_build',
                    child: ListTile(
                      leading: const Icon(Icons.verified_outlined),
                      title: const Text('빌드 확인 · 앱 런처 안내'),
                      subtitle: Text(
                        _packageLabel ?? '불러오는 중…',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'projects',
                    child: ListTile(
                      leading: const Icon(Icons.code_rounded),
                      title: Text(
                        'Mac 소스 다시 스캔 (${ProjectStore.instance.projects.length}개)',
                      ),
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'self_build',
                    child: ListTile(
                      leading: const Icon(Icons.upgrade_rounded),
                      title: const Text('Delete Fix 자체 최신 빌드'),
                      subtitle: Text(
                        'scripts/build_release.sh (경로 한 번 저장)',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'self_build_terminal',
                    child: ListTile(
                      leading: Icon(Icons.terminal_rounded),
                      title: Text('Terminal에서 Delete Fix 빌드'),
                      subtitle: Text(
                        '앱 안 빌드가 실패·크래시할 때 — --fast',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'self_build_terminal_full',
                    child: ListTile(
                      leading: Icon(Icons.cleaning_services_rounded),
                      title: Text('Terminal — 전체 클린 빌드'),
                      subtitle: Text(
                        'build_release.sh --full-clean',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem<String>(
                    value: 'storage_hogs',
                    child: ListTile(
                      leading: Icon(Icons.sd_storage_rounded),
                      title: Text('용량 큰 항목 검사'),
                      subtitle: Text(
                        'DerivedData·build/·10일 자동 정리(선택)',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'app_console',
                    child: ListTile(
                      leading: Icon(Icons.terminal_rounded),
                      title: Text('앱 콘솔 (지금 뭐 하는 중)'),
                      subtitle: Text(
                        '작업 로그 · errors.log · 복사',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'failures',
                    child: ListTile(
                      leading: Icon(Icons.warning_amber_rounded),
                      title: Text('실패 기록 (Agent용 복사)'),
                      subtitle: Text(
                        '설치·빌드 오류 모음',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'activity_bundle',
                    child: ListTile(
                      leading: Icon(Icons.content_paste_go_rounded),
                      title: Text('활동·로그 전부 복사'),
                      subtitle: Text(
                        '실패 + errors.log + ai.log + AI 대화 + 작업 로그',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem<String>(
                    value: 'ai_chat',
                    child: ListTile(
                      leading: Icon(Icons.chat_bubble_outline_rounded),
                      title: Text('AI 채팅 (내 API 키)'),
                      subtitle: Text(
                        'Claude / Gemini / OpenAI',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'ai_history',
                    child: ListTile(
                      leading: Icon(Icons.history_rounded),
                      title: Text('AI 대화 기록'),
                      subtitle: Text(
                        '약 30일 보관',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'ai_settings',
                    child: ListTile(
                      leading: Icon(Icons.key_rounded),
                      title: Text('AI API 키 · 예산'),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'recovery_auto_open',
                    child: ListTile(
                      leading: Icon(Icons.launch_rounded),
                      title: Text('복구 화면 자동 열기'),
                      subtitle: Text(
                        '실패 시 Xcode · Runner · 설정',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem<String>(
                    value: 'full_disk_guide',
                    child: ListTile(
                      leading: const Icon(Icons.help_outline_rounded),
                      title: Text(s.menuWhichFullDiskRow),
                      subtitle: Text(
                        s.menuOpenFullDiskSubtitle,
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'full_disk',
                    child: ListTile(
                      leading: const Icon(Icons.folder_special_outlined),
                      title: Text(s.menuOpenFullDiskPane),
                      subtitle: Text(
                        s.menuOpenFullDiskSubtitle,
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'log',
                    child: ListTile(
                      leading: Icon(Icons.description_outlined),
                      title: Text('내부 기록 보기'),
                      subtitle: Text(
                        '여기서 바로 읽을 수 있어요',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
      body: Stack(
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _buildBuildSidebar(context),
              Expanded(
                child: Column(
                  children: <Widget>[
                    ListenableBuilder(
                      listenable: Listenable.merge(<Listenable>[
                        MemorySafeModeController.instance,
                        AndroidExportPrefs.instance,
                      ]),
                      builder: (BuildContext _, Widget? child) {
                        return _TopTabBar(
                          strings: s,
                          showAndroidTab:
                              AndroidExportPrefs.instance.showAndroidTab,
                          selected: _tab,
                          onChange: (_TopTab t) {
                            setState(() => _tab = t);
                            if (t == _TopTab.mac) {
                              ScanRefreshCoordinator.instance.onMacTabVisible();
                            }
                          },
                          onSelfBuild: () =>
                              unawaited(_startSelfBuildFromMenu()),
                          onSelfBuildTerminal: () =>
                              unawaited(_startSelfBuildViaTerminal()),
                          onTopStripFolderDrop: _onTopStripFolderDrop,
                          isDirectorySync: _isDirectorySync,
                          onStripDragHighlight: (bool v) =>
                              setState(() => _isDragging = v),
                          memorySafeModeActive:
                              MemorySafeModeController.instance.active,
                          memorySafeBootFromEnv: MemorySafeModeController
                              .instance
                              .bootstrappedFromLowMemoryEnv,
                          onOpenDeployBacklog: () =>
                              unawaited(_openDeployBacklogSheet()),
                          onOpenDeployBacklogForPlatform: (DeployPlatform p) =>
                              unawaited(_openDeployBacklogSheet(platform: p)),
                          buildShortcutPlatform: _buildShortcutPlatformForTab(
                            _tab,
                          ),
                          onRunBuildShortcut: (BuildShortcut s) async {
                            await _runBuildShortcut(s);
                          },
                          onOpenBuildShortcutsWindow: () =>
                              unawaited(_openBuildShortcutsWindow()),
                        );
                      },
                    ),
                    if (_tab == _TopTab.android)
                      Expanded(child: const AndroidExportTab())
                    else if (_tab == _TopTab.mac)
                      Expanded(child: const MacAppsTab())
                    else
                      Expanded(
                        child: DropTarget(
                          onDragEntered: (_) =>
                              setState(() => _isDragging = true),
                          onDragExited: (_) =>
                              setState(() => _isDragging = false),
                          onDragDone: (DropDoneDetails details) {
                            setState(() => _isDragging = false);
                            _handleDropDone(details);
                          },
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    const Expanded(
                                      child: IosSimulatorModeBanner(),
                                    ),
                                    const SizedBox(width: 12),
                                    const IosSimulatorModeToggle(),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                _buildIphoneCommandCenter(context),
                                const SizedBox(height: 12),
                                const TerminalOnlyBuildBanner(),
                                const SizedBox(height: 12),
                                Column(
                                  key: _topInstallDropAreaKey,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: <Widget>[
                                    ListenableBuilder(
                                      listenable: Listenable.merge(<Listenable>[
                                        _deviceLink,
                                        IosSimulatorModeController.instance,
                                      ]),
                                      builder: (BuildContext context, Widget? child) {
                                        if (IosSimulatorModeController
                                            .instance
                                            .active) {
                                          return _SimulatorTargetCard(
                                            name:
                                                IosSimulatorModeController
                                                    .instance
                                                    .selectedSimulatorName ??
                                                'iOS Simulator',
                                            id:
                                                IosSimulatorModeController
                                                    .instance
                                                    .selectedSimulatorId ??
                                                '—',
                                            busy: IosSimulatorModeController
                                                .instance
                                                .busy,
                                            onRefresh: () => unawaited(
                                              IosSimulatorModeController
                                                  .instance
                                                  .refreshSimulator(),
                                            ),
                                          );
                                        }
                                        return _DeviceCard(
                                          strings: s,
                                          loading: _loadingDevices,
                                          loadingApps: _loadingApps,
                                          appsInventoryOk: _appsInventoryOk,
                                          devices: _devices,
                                          selectedId: _selectedDeviceId,
                                          linkStatus: _deviceLink.status,
                                          linkDeviceName:
                                              _deviceLink.deviceName,
                                          connectionBanner:
                                              _connectionModeBannerForSelection(),
                                          listFilterCaption:
                                              _deviceListFilterCaption(),
                                          onEnableWirelessDevices:
                                              _shouldOfferWirelessEnableButton()
                                              ? _enableWirelessDeviceList
                                              : null,
                                          onWirelessSetupGuide:
                                              _showWirelessSetupGuide,
                                          onSelect: (String id) {
                                            _selectIphoneDevice(id);
                                            _syncDeviceLinkMonitor();
                                            _diag.start(id);
                                            _refreshApps();
                                          },
                                          error: _toolError,
                                          appsLoadError: _appsLoadError,
                                          onRefresh: _refreshDevices,
                                          lastCheckedAt: _devicesAt,
                                        );
                                      },
                                    ),
                                    const SizedBox(height: 14),
                                    _DropZone(
                                      key: _dropZoneKey,
                                      strings: s,
                                      deviceConnected:
                                          _iosTargetReadyForBuild ||
                                          (_deviceLink.isConnected &&
                                              (_appsInventoryOk ||
                                                  _loadingApps)),
                                      wirelessHint:
                                          _wirelessInstallHintForDropZone(),
                                      pulse: _pulseDropZone,
                                      onOpenFullDiskAccess: () => unawaited(
                                        showFullDiskAccessGuideSheet(context),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 22),
                                _SectionHeader(
                                  title: pinned.isNotEmpty
                                      ? '고정 · 자주 쓰는 앱'
                                      : '폰에 깔린 개발 앱',
                                  subtitle: _appsAt == null
                                      ? s.appsSectionSubtitleNever
                                      : s.appsSectionSubtitleWithTimes(
                                          s.formatTimeHms(_appsAt!),
                                          s.formatRelative(_appsAt!),
                                        ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      IconButton(
                                        tooltip: '앱 목록 새로고침',
                                        onPressed:
                                            _selectedDeviceId == null ||
                                                _loadingApps
                                            ? null
                                            : _refreshApps,
                                        icon: _loadingApps
                                            ? const SizedBox(
                                                width: 14,
                                                height: 14,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                    ),
                                              )
                                            : const Icon(
                                                Icons.refresh_rounded,
                                                size: 18,
                                              ),
                                      ),
                                      IconButton(
                                        tooltip: '앱 형식으로 보기 — 아이콘 격자 런처',
                                        onPressed: _selectedDeviceId == null
                                            ? null
                                            : () => unawaited(
                                                _openAppLauncherMode(),
                                              ),
                                        icon: const Icon(
                                          Icons.apps_rounded,
                                          size: 20,
                                        ),
                                      ),
                                      FilterChip(
                                        label: const Text('개발 앱만'),
                                        selected: _showOnlyDevApps,
                                        onSelected: (bool v) => setState(
                                          () => _showOnlyDevApps = v,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      SizedBox(
                                        width: 220,
                                        child: TextField(
                                          controller: _searchController,
                                          decoration: InputDecoration(
                                            isDense: true,
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                                  horizontal: 12,
                                                  vertical: 10,
                                                ),
                                            hintText: '검색',
                                            prefixIcon: const Icon(
                                              Icons.search_rounded,
                                              size: 18,
                                            ),
                                            filled: true,
                                            fillColor: Colors.white,
                                            border: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              borderSide: BorderSide.none,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                                if (_loadingApps)
                                  const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 40),
                                    child: Center(
                                      child: CircularProgressIndicator(),
                                    ),
                                  )
                                else if (visibleApps.isEmpty)
                                  _EmptyState(
                                    showingDevOnly: _showOnlyDevApps,
                                    onShowDropZone: _focusDropZone,
                                    onPickFolder: _pickFolderAndInstall,
                                  )
                                else ...<Widget>[
                                  for (final InstalledIosApp app in pinned)
                                    Padding(
                                      key: _keyForCard(app.bundleIdentifier),
                                      padding: const EdgeInsets.only(
                                        bottom: 12,
                                      ),
                                      child: _AppCard(
                                        app: app,
                                        project: _projectFor(app),
                                        busy: _busyBundleIds.contains(
                                          app.bundleIdentifier,
                                        ),
                                        pinned: true,
                                        linkedScriptLabel: _linkedScriptLabel(
                                          app.bundleIdentifier,
                                        ),
                                        onRunLinkedScript: () =>
                                            _runLinkedScript(app),
                                        onClearLinkedScript: () async {
                                          await LinkedScripts.instance.unlink(
                                            app.bundleIdentifier,
                                          );
                                        },
                                        manualFolderLinked: ManualFolderLinks
                                            .instance
                                            .hasLink(app.bundleIdentifier),
                                        onUnlinkManualFolder: () async {
                                          await ManualFolderLinks.instance
                                              .unlink(app.bundleIdentifier);
                                        },
                                        onReinstall: () => _reinstall(app),
                                        onLaunch: () => _launch(app),
                                        onLaunchWithLog: () =>
                                            _launchWithLiveLog(app),
                                        onUninstall: () => _uninstall(app),
                                        onForceUninstall: () => _uninstall(app),
                                        onCopyIosTerminalRecipe:
                                            _onCopyIosTerminalRecipeFor(
                                              app,
                                              _projectFor(app),
                                            ),
                                        onLaunchViaTerminal:
                                            _onLaunchViaTerminalFor(
                                              _projectFor(app),
                                            ),
                                        onProjectInstallScript:
                                            _onProjectInstallScriptFor(
                                              _projectFor(app),
                                            ),
                                        onWirelessDeploy:
                                            _projectFor(app) != null
                                            ? () => unawaited(
                                                _wirelessDeployInstalledApp(
                                                  app,
                                                ),
                                              )
                                            : null,
                                        onMore: () => _openInspector(app),
                                        onTogglePin: () => PinnedApps.instance
                                            .toggle(app.bundleIdentifier),
                                        deviceName:
                                            _iphoneDisplayNameForSelection(),
                                      ),
                                    ),
                                  if (pinned.isNotEmpty) ...<Widget>[
                                    const SizedBox(height: 8),
                                    const _SectionHeader(
                                      title: '폰에 깔린 모든 개발 앱',
                                    ),
                                    const SizedBox(height: 12),
                                  ],
                                  for (final InstalledIosApp app in rest)
                                    Padding(
                                      key: _keyForCard(app.bundleIdentifier),
                                      padding: const EdgeInsets.only(
                                        bottom: 12,
                                      ),
                                      child: _AppCard(
                                        app: app,
                                        project: _projectFor(app),
                                        busy: _busyBundleIds.contains(
                                          app.bundleIdentifier,
                                        ),
                                        pinned: false,
                                        linkedScriptLabel: _linkedScriptLabel(
                                          app.bundleIdentifier,
                                        ),
                                        onRunLinkedScript: () =>
                                            _runLinkedScript(app),
                                        onClearLinkedScript: () async {
                                          await LinkedScripts.instance.unlink(
                                            app.bundleIdentifier,
                                          );
                                        },
                                        manualFolderLinked: ManualFolderLinks
                                            .instance
                                            .hasLink(app.bundleIdentifier),
                                        onUnlinkManualFolder: () async {
                                          await ManualFolderLinks.instance
                                              .unlink(app.bundleIdentifier);
                                        },
                                        onReinstall: () => _reinstall(app),
                                        onLaunch: () => _launch(app),
                                        onLaunchWithLog: () =>
                                            _launchWithLiveLog(app),
                                        onUninstall: () => _uninstall(app),
                                        onForceUninstall: () => _uninstall(app),
                                        onCopyIosTerminalRecipe:
                                            _onCopyIosTerminalRecipeFor(
                                              app,
                                              _projectFor(app),
                                            ),
                                        onLaunchViaTerminal:
                                            _onLaunchViaTerminalFor(
                                              _projectFor(app),
                                            ),
                                        onProjectInstallScript:
                                            _onProjectInstallScriptFor(
                                              _projectFor(app),
                                            ),
                                        onWirelessDeploy:
                                            _projectFor(app) != null
                                            ? () => unawaited(
                                                _wirelessDeployInstalledApp(
                                                  app,
                                                ),
                                              )
                                            : null,
                                        onMore: () => _openInspector(app),
                                        onTogglePin: () => PinnedApps.instance
                                            .toggle(app.bundleIdentifier),
                                        deviceName:
                                            _iphoneDisplayNameForSelection(),
                                      ),
                                    ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    AnimatedBuilder(
                      animation: JobController.instance,
                      builder: (BuildContext _, _) {
                        final shouldOpen = JobController.instance.shouldOpen;
                        if (shouldOpen && !_drawerExpanded) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (!mounted) return;
                            setState(() => _drawerExpanded = true);
                            JobController.instance.markOpened();
                          });
                        }
                        return JobDrawer(
                          expanded: _drawerExpanded,
                          onToggle: () => setState(() {
                            _drawerExpanded = !_drawerExpanded;
                            if (_drawerExpanded) {
                              JobController.instance.markOpened();
                            }
                          }),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_isDragging) const _DropOverlay(),
          if (_showOnboarding)
            OnboardingOverlay(
              onClose: () async {
                await OnboardingOverlay.markSeen();
                if (!mounted) return;
                setState(() => _showOnboarding = false);
              },
            ),
        ],
      ),
    );

    // F5 + ⌘R both kick off the same hard refresh. Wrapping with a Focus that
    // grabs focus on first frame so the shortcut works without a click.
    return Shortcuts(
      shortcuts: <LogicalKeySet, Intent>{
        LogicalKeySet(LogicalKeyboardKey.f5): const _RefreshAllIntent(),
        LogicalKeySet(LogicalKeyboardKey.meta, LogicalKeyboardKey.keyR):
            const _RefreshAllIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _RefreshAllIntent: CallbackAction<_RefreshAllIntent>(
            onInvoke: (_) {
              _refreshAll();
              return null;
            },
          ),
        },
        child: Focus(autofocus: true, child: scaffold),
      ),
    );
  }
}

class _RefreshAllIntent extends Intent {
  const _RefreshAllIntent();
}

enum _TopTab { android, iphone, mac }

/// Top-of-screen segmented control that switches between the iPhone view
/// (devicectl-driven) and the Mac view (local /Applications scanner).
class _TopTabBar extends StatelessWidget {
  const _TopTabBar({
    required this.strings,
    required this.showAndroidTab,
    required this.selected,
    required this.onChange,
    required this.onSelfBuild,
    required this.onSelfBuildTerminal,
    required this.onTopStripFolderDrop,
    required this.isDirectorySync,
    required this.onStripDragHighlight,
    required this.memorySafeModeActive,
    required this.memorySafeBootFromEnv,
    required this.onOpenDeployBacklog,
    required this.onOpenDeployBacklogForPlatform,
    required this.buildShortcutPlatform,
    required this.onRunBuildShortcut,
    required this.onOpenBuildShortcutsWindow,
  });
  final DeleteFixStrings strings;
  final bool showAndroidTab;
  final _TopTab selected;
  final ValueChanged<_TopTab> onChange;
  final VoidCallback onSelfBuild;
  final VoidCallback onSelfBuildTerminal;
  final Future<void> Function(List<XFile> files) onTopStripFolderDrop;
  final bool Function(String rawPath) isDirectorySync;
  final ValueChanged<bool> onStripDragHighlight;
  final bool memorySafeModeActive;
  final bool memorySafeBootFromEnv;
  final VoidCallback onOpenDeployBacklog;
  final void Function(DeployPlatform platform) onOpenDeployBacklogForPlatform;
  final BuildShortcutPlatform buildShortcutPlatform;
  final Future<void> Function(BuildShortcut shortcut) onRunBuildShortcut;
  final VoidCallback onOpenBuildShortcutsWindow;

  @override
  Widget build(BuildContext context) {
    final Widget inner = Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          UpdateAllAppsStrip(
            onOpenHub: onOpenDeployBacklog,
            onOpenHubForPlatform: onOpenDeployBacklogForPlatform,
          ),
          const SizedBox(height: 8),
          BuildShortcutsStrip(
            defaultPlatform: buildShortcutPlatform,
            onRunShortcut: onRunBuildShortcut,
            onOpenWindow: onOpenBuildShortcutsWindow,
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: SegmentedButton<_TopTab>(
                  style: ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  segments: <ButtonSegment<_TopTab>>[
                    if (showAndroidTab)
                      ButtonSegment<_TopTab>(
                        value: _TopTab.android,
                        label: const Text('Android'),
                        icon: const Icon(Icons.android_rounded, size: 18),
                        tooltip: 'Flutter APK → 카카오톡 공유',
                      ),
                    ButtonSegment<_TopTab>(
                      value: _TopTab.iphone,
                      label: const Text('iPhone'),
                      icon: const Icon(Icons.phone_iphone_rounded, size: 18),
                      tooltip: strings.iphoneTabHint,
                    ),
                    ButtonSegment<_TopTab>(
                      value: _TopTab.mac,
                      label: const Text('Mac'),
                      icon: const Icon(Icons.desktop_mac_rounded, size: 18),
                      tooltip: strings.macTabHint,
                    ),
                  ],
                  selected: <_TopTab>{selected},
                  onSelectionChanged: (Set<_TopTab> s) => onChange(s.first),
                ),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: strings.buildThisAppTooltip,
                child: IconButton.filledTonal(
                  visualDensity: VisualDensity.compact,
                  onPressed: onSelfBuild,
                  icon: const Icon(Icons.upgrade_rounded, size: 20),
                ),
              ),
              Tooltip(
                message: 'Terminal에서 Delete Fix 빌드',
                child: IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: onSelfBuildTerminal,
                  icon: Icon(
                    Icons.terminal_rounded,
                    color: Colors.blueGrey.shade700,
                  ),
                ),
              ),
            ],
          ),
          if (selected == _TopTab.iphone &&
              memorySafeModeActive &&
              !UiNagPrefs.minimizeRamNagsCache) ...<Widget>[
            const SizedBox(height: 6),
            Material(
              color: Colors.orange.shade50,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.shield_moon_outlined,
                      size: 16,
                      color: Colors.orange.shade900,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        memorySafeBootFromEnv
                            ? '메모리 절약 모드 (환경 변수) — 더보기(⋮)에서 끌 수 있어요'
                            : '메모리 절약 모드 — 더보기(⋮)에서 끌 수 있어요',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.orange.shade900,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );

    return DropTarget(
      onDragEntered: (_) => onStripDragHighlight(true),
      onDragExited: (_) => onStripDragHighlight(false),
      onDragDone: (DropDoneDetails details) {
        onStripDragHighlight(false);
        if (details.files.isEmpty) return;
        final bool allDirs = details.files.every(
          (XFile f) => isDirectorySync(f.path),
        );
        if (!allDirs) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text(strings.topStripSnackbarFoldersOnly),
              backgroundColor: Colors.red.shade800,
            ),
          );
          return;
        }
        unawaited(onTopStripFolderDrop(details.files));
      },
      child: inner,
    );
  }
}

/// Small chip in the title bar that shows when devices/apps were last read,
/// pulses while refreshing, and triggers a hard refresh on tap.
class _RefreshChip extends StatelessWidget {
  const _RefreshChip({
    required this.strings,
    required this.busy,
    required this.lastDevicesAt,
    required this.lastAppsAt,
    required this.onTap,
  });

  final DeleteFixStrings strings;
  final bool busy;
  final DateTime? lastDevicesAt;
  final DateTime? lastAppsAt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final newest = _newest(lastDevicesAt, lastAppsAt);
    final label = busy
        ? strings.refreshChipBusy
        : newest == null
        ? strings.refreshChipNever
        : strings.refreshChipSummary(newest);
    return Tooltip(
      message: newest == null
          ? strings.refreshChipTooltipNever
          : strings.refreshChipTooltip(strings.formatTimeHms(newest)),
      child: Material(
        color: scheme.primaryContainer.withValues(alpha: 0.55),
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: busy ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (busy)
                  const SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.6),
                  )
                else
                  Icon(Icons.bolt_rounded, size: 14, color: scheme.primary),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static DateTime? _newest(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.isAfter(b) ? a : b;
  }
}

// --------------------------------------------------------------------------
// UI building blocks
// --------------------------------------------------------------------------

class _DeviceCard extends StatelessWidget {
  // ignore: unused_element_parameter
  const _DeviceCard({
    required this.strings,
    required this.loading,
    required this.loadingApps,
    required this.appsInventoryOk,
    required this.devices,
    required this.selectedId,
    required this.linkStatus,
    this.linkDeviceName,
    this.connectionBanner,
    required this.listFilterCaption,
    required this.onSelect,
    required this.error,
    required this.appsLoadError,
    required this.onRefresh,
    this.onEnableWirelessDevices,
    this.onWirelessSetupGuide,
    // ignore: unused_element_parameter
    this.eligibilityHint,
    this.lastCheckedAt,
  });
  final DeleteFixStrings strings;
  final bool loading;
  final bool loadingApps;
  final bool appsInventoryOk;
  final List<_IosDevice> devices;
  final String? selectedId;
  final DeviceLinkStatus linkStatus;
  final String? linkDeviceName;

  /// Selected row: USB vs 무선 — never merge with cable wording.
  final String? connectionBanner;

  /// Explains whether the picker lists wireless rows or USB-only.
  final String listFilterCaption;
  final ValueChanged<String> onSelect;
  final String? error;
  final String? appsLoadError;
  final VoidCallback onRefresh;

  /// When USB-only filter hides wireless-only phones — explicit fallback.
  final VoidCallback? onEnableWirelessDevices;
  final VoidCallback? onWirelessSetupGuide;

  /// Explains USB-only filter / tunnel not ready after devicectl scan.
  final String? eligibilityHint;
  final DateTime? lastCheckedAt;

  bool get _isXcodeMissing =>
      error != null && error!.contains('xcrun devicectl');

  @override
  Widget build(BuildContext context) {
    final bool hasError = error != null;
    final bool appsConcern =
        appsLoadError != null && appsLoadError!.trim().isNotEmpty;
    // A listed/paired device is not necessarily online; only its active tunnel
    // can turn this selected-device status green.
    final _IosDevice? selectedDevice = devices
        .where((_IosDevice d) => d.identifier == selectedId)
        .firstOrNull;
    final bool selectedTunnelReady = selectedDevice?.isTunnelConnected == true;
    final bool selectedWirelessConnected =
        selectedTunnelReady && selectedDevice?.isUsbTransport == false;
    final DeviceLinkStatus displayLinkStatus = hasError
        ? linkStatus
        : loading
        ? DeviceLinkStatus.checking
        : selectedTunnelReady
        ? DeviceLinkStatus.connected
        : linkStatus == DeviceLinkStatus.unknown
        ? DeviceLinkStatus.unknown
        : DeviceLinkStatus.disconnected;
    final bool showActions =
        hasError || (!loading && devices.isEmpty) || appsConcern;
    final Color cardFill = hasError
        ? Colors.red.shade50
        : displayLinkStatus == DeviceLinkStatus.connected
        ? Colors.green.shade50
        : displayLinkStatus == DeviceLinkStatus.disconnected
        ? Colors.red.shade50
        : Colors.lightBlue.shade50;
    final Color cardBorder = hasError
        ? Colors.red.shade200
        : displayLinkStatus == DeviceLinkStatus.connected
        ? Colors.green.shade300
        : displayLinkStatus == DeviceLinkStatus.disconnected
        ? Colors.red.shade300
        : Colors.lightBlue.shade200;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardFill,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (selectedId != null ||
              displayLinkStatus != DeviceLinkStatus.unknown) ...<Widget>[
            DeviceConnectionStatusBar(
              strings: strings,
              status: displayLinkStatus,
              deviceName: linkDeviceName,
              wirelessConnected: selectedWirelessConnected,
              onRefresh: onRefresh,
            ),
            const SizedBox(height: 12),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Icon(
                hasError
                    ? Icons.error_outline_rounded
                    : appsConcern
                    ? Icons.warning_amber_rounded
                    : Icons.phone_iphone_rounded,
                size: 32,
                color: hasError
                    ? Colors.red.shade700
                    : appsConcern
                    ? Colors.deepOrange.shade700
                    : Colors.lightBlue.shade800,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    if (hasError && !_isXcodeMissing)
                      _DeviceConnectionErrorPanel(raw: error!)
                    else if (hasError && _isXcodeMissing)
                      Text(
                        error!,
                        style: TextStyle(
                          fontSize: 14,
                          color: Colors.red.shade900,
                          fontWeight: FontWeight.w600,
                        ),
                      )
                    else if (loading)
                      Text(
                        strings.deviceScanning,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      )
                    else if (devices.isEmpty)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            strings.noIphoneConnected,
                            style: TextStyle(
                              fontSize: 16,
                              color: Colors.grey.shade800,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            strings.trustCableHint,
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.grey.shade700,
                            ),
                          ),
                          if (eligibilityHint != null &&
                              eligibilityHint!.trim().isNotEmpty) ...<Widget>[
                            const SizedBox(height: 10),
                            Text(
                              eligibilityHint!,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.35,
                                color: Colors.deepOrange.shade900,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                          if (onEnableWirelessDevices != null) ...<Widget>[
                            const SizedBox(height: 12),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                onPressed: onEnableWirelessDevices,
                                icon: const Icon(Icons.wifi_rounded, size: 20),
                                label: const Text('무선 기기 목록 켜기 (USB와 별개)'),
                              ),
                            ),
                          ],
                        ],
                      )
                    else
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: loadingApps
                                        ? Colors.blue.shade600
                                        : appsInventoryOk
                                        ? Colors.green.shade600
                                        : Colors.deepOrange.shade600,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  loadingApps
                                      ? strings.deviceSeenLoadingApps
                                      : appsInventoryOk
                                      ? strings.connectedAppsListReady
                                      : strings.deviceSeenAppsNotListed,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: loadingApps
                                        ? Colors.blue.shade900
                                        : appsInventoryOk
                                        ? Colors.green.shade900
                                        : Colors.deepOrange.shade900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: devices.map((_IosDevice d) {
                              final bool selected = d.identifier == selectedId;
                              return ChoiceChip(
                                label: Text(
                                  '${d.name} · ${d.transportLabelKo}',
                                ),
                                selected: selected,
                                onSelected: (_) => onSelect(d.identifier),
                              );
                            }).toList(),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              listFilterCaption,
                              style: TextStyle(
                                fontSize: 11,
                                height: 1.3,
                                color: Colors.blueGrey.shade700,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (onWirelessSetupGuide != null) ...<Widget>[
                            const SizedBox(height: 6),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: onWirelessSetupGuide,
                                icon: Icon(
                                  Icons.wifi_find_rounded,
                                  size: 18,
                                  color: Colors.deepOrange.shade800,
                                ),
                                label: Text(
                                  '무선 배포 · 설정 안내 (Wi‑Fi)',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: Colors.deepOrange.shade900,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          if (connectionBanner != null &&
                              connectionBanner!.trim().isNotEmpty) ...<Widget>[
                            const SizedBox(height: 10),
                            _ConnectionModeBanner(text: connectionBanner!),
                          ],
                          if (appsConcern) ...<Widget>[
                            const SizedBox(height: 8),
                            SelectableText(
                              appsLoadError!,
                              style: TextStyle(
                                fontSize: 11,
                                height: 1.3,
                                color: Colors.deepOrange.shade900,
                                fontFamily: 'Menlo',
                              ),
                            ),
                          ],
                        ],
                      ),
                    if (lastCheckedAt != null) ...<Widget>[
                      const SizedBox(height: 6),
                      Text(
                        '${strings.lastCheckedPrefix}: ${strings.formatTimeHms(lastCheckedAt!)} '
                        '(${strings.formatRelative(lastCheckedAt!)})',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade600,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: strings.deviceRowRefreshTooltip,
                onPressed: loading ? null : onRefresh,
                icon: loading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          if (showActions) ...<Widget>[
            const SizedBox(height: 12),
            ErrorActionRow(
              actions: _isXcodeMissing
                  ? <ErrorAction>[
                      ErrorAction(
                        primary: true,
                        tag: 'install_xcode_clt',
                        label: strings.installCommandLineTools,
                        icon: Icons.download_rounded,
                        run: FixShortcuts.installXcodeCommandLineTools,
                        hint: strings.installCltHint,
                      ),
                      ErrorAction(
                        tag: 'open_xcode_appstore',
                        label: strings.openXcodeInAppStore,
                        icon: Icons.apple_rounded,
                        run: FixShortcuts.openAppStoreXcode,
                      ),
                      ErrorAction(
                        tag: 'refresh_devices',
                        label: strings.tryAgain,
                        icon: Icons.refresh_rounded,
                        run: () async => onRefresh(),
                      ),
                    ]
                  : <ErrorAction>[
                      ErrorAction(
                        primary: true,
                        tag: 'refresh_devices',
                        label: strings.retryDeviceScan,
                        icon: Icons.refresh_rounded,
                        run: () async => onRefresh(),
                      ),
                      ErrorAction(
                        tag: 'open_xcode_devices',
                        label: strings.openXcodeDevices,
                        icon: Icons.devices_other_rounded,
                        run: FixShortcuts.openXcodeDevices,
                        hint: strings.openXcodeDevicesHint,
                      ),
                      ErrorAction(
                        tag: 'open_privacy_settings',
                        label: strings.openPrivacySettings,
                        icon: Icons.settings_rounded,
                        run: FixShortcuts.openPrivacySettings,
                      ),
                      ErrorAction(
                        tag: 'full_disk_guide',
                        label: strings.fullDiskWhichRowHelp,
                        icon: Icons.help_outline_rounded,
                        run: () async => showFullDiskAccessGuideSheet(context),
                      ),
                      ErrorAction(
                        tag: 'open_full_disk_access',
                        label: strings.fullDiskAccess,
                        icon: Icons.folder_special_outlined,
                        run: FixShortcuts.openFullDiskAccessSettings,
                        hint: strings.fullDiskActionHint,
                      ),
                    ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Friendly layout for long CoreDevice / devicectl errors on the phone panel.
class _DeviceConnectionErrorPanel extends StatefulWidget {
  const _DeviceConnectionErrorPanel({required this.raw});
  final String raw;

  @override
  State<_DeviceConnectionErrorPanel> createState() =>
      _DeviceConnectionErrorPanelState();
}

class _DeviceConnectionErrorPanelState
    extends State<_DeviceConnectionErrorPanel> {
  bool _techExpanded = false;

  @override
  Widget build(BuildContext context) {
    final DeleteFixStrings s = DeleteFixStrings.current();
    final IosToolErrorPresentation p = IosToolErrorPresentation.fromRaw(
      widget.raw,
      s,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(Icons.link_off_rounded, color: Colors.red.shade800, size: 24),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                p.headline,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Colors.red.shade900,
                  height: 1.25,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        IosToolErrorPresentation.richBody(context, p.bodyLines),
        DeleteFixCollapsibleCard(
          expanded: _techExpanded,
          onToggle: () => setState(() => _techExpanded = !_techExpanded),
          leading: Icon(
            Icons.bug_report_outlined,
            size: 18,
            color: Colors.grey.shade700,
          ),
          title: Text(
            s.techDetailsExpand,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Colors.grey.shade800,
            ),
          ),
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: SelectableText(
                p.raw,
                style: TextStyle(
                  fontSize: 10,
                  height: 1.2,
                  color: Colors.grey.shade800,
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: p.raw));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(s.copiedTech),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: Text(s.copyAll),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ConnectionModeBanner extends StatelessWidget {
  const _ConnectionModeBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final bool wireless = text.contains('무선 네트워크');
    final Color bg = wireless ? Colors.amber.shade50 : Colors.teal.shade50;
    final Color bd = wireless ? Colors.amber.shade300 : Colors.teal.shade300;
    final Color fg = wireless
        ? Colors.deepOrange.shade900
        : Colors.teal.shade900;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: bd),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            wireless ? Icons.wifi_rounded : Icons.usb_rounded,
            size: 22,
            color: fg,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DropZone extends StatelessWidget {
  const _DropZone({
    super.key,
    required this.strings,
    required this.deviceConnected,
    this.wirelessHint,
    this.pulse = false,
    required this.onOpenFullDiskAccess,
  });
  final DeleteFixStrings strings;
  final bool deviceConnected;

  /// Shown when the picked CoreDevice row is **not** USB transport.
  final String? wirelessHint;
  final bool pulse;
  final VoidCallback onOpenFullDiskAccess;

  @override
  Widget build(BuildContext context) {
    if (deviceConnected && !pulse) {
      return Material(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.cloud_upload_rounded,
                size: 18,
                color: Colors.lightBlue.shade700,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  strings.dropTypesHere,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade800,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      decoration: BoxDecoration(
        color: pulse ? Colors.lightBlue.shade50 : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: pulse
              ? Colors.lightBlue.shade500
              : (deviceConnected
                    ? Colors.lightBlue.shade300
                    : Colors.grey.shade300),
          width: pulse ? 3 : 2,
        ),
        boxShadow: pulse
            ? <BoxShadow>[
                BoxShadow(
                  color: Colors.lightBlue.shade300.withValues(alpha: 0.55),
                  blurRadius: 18,
                  spreadRadius: 2,
                ),
              ]
            : const <BoxShadow>[],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: deviceConnected
                  ? Colors.lightBlue.shade100
                  : Colors.grey.shade100,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              Icons.cloud_upload_rounded,
              size: 30,
              color: deviceConnected
                  ? Colors.lightBlue.shade700
                  : Colors.grey.shade500,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  deviceConnected
                      ? strings.dropTypesHere
                      : strings.dropAfterConnectHint,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: deviceConnected
                        ? Colors.grey.shade900
                        : Colors.grey.shade600,
                  ),
                ),
                if (wirelessHint != null &&
                    wirelessHint!.trim().isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(
                        Icons.wifi_rounded,
                        size: 18,
                        color: Colors.deepOrange.shade800,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          wirelessHint!,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.35,
                            fontWeight: FontWeight.w600,
                            color: Colors.deepOrange.shade900,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                const DropKindTiles(compact: true),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: onOpenFullDiskAccess,
                    icon: Icon(
                      Icons.shield_outlined,
                      size: 18,
                      color: Colors.blueGrey.shade600,
                    ),
                    label: Text(
                      strings.dropHintFullDisk,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.blueGrey.shade800,
                      ),
                    ),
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

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.subtitle, this.trailing});
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (subtitle != null) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey.shade600,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class _AppCard extends StatelessWidget {
  const _AppCard({
    required this.app,
    required this.project,
    required this.busy,
    required this.pinned,
    required this.linkedScriptLabel,
    required this.onRunLinkedScript,
    required this.onClearLinkedScript,
    required this.manualFolderLinked,
    required this.onUnlinkManualFolder,
    required this.onReinstall,
    required this.onLaunch,
    required this.onLaunchWithLog,
    required this.onUninstall,
    required this.onForceUninstall,
    this.onCopyIosTerminalRecipe,
    this.onLaunchViaTerminal,
    this.onProjectInstallScript,
    this.onWirelessDeploy,
    required this.onMore,
    required this.onTogglePin,
    this.deviceName,
  });

  final InstalledIosApp app;
  final FlutterProject? project;
  final bool busy;
  final bool pinned;
  final String? linkedScriptLabel;
  final VoidCallback onRunLinkedScript;
  final VoidCallback onClearLinkedScript;
  final bool manualFolderLinked;
  final VoidCallback onUnlinkManualFolder;
  final VoidCallback onReinstall;
  final VoidCallback onLaunch;
  final VoidCallback onLaunchWithLog;
  final VoidCallback onUninstall;
  final VoidCallback onForceUninstall;
  final VoidCallback? onCopyIosTerminalRecipe;
  final VoidCallback? onLaunchViaTerminal;
  final VoidCallback? onProjectInstallScript;
  final VoidCallback? onWirelessDeploy;
  final VoidCallback onMore;
  final VoidCallback onTogglePin;
  final String? deviceName;

  @override
  Widget build(BuildContext context) {
    final bool hasSource = project != null;
    final bool canPrimaryUninstall =
        (app.removable || app.builtByDeveloper) && !busy;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.lightBlue.shade100),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: app.builtByDeveloper
                        ? Colors.lightBlue.shade100
                        : Colors.grey.shade200,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    app.name.isEmpty ? '?' : app.name.characters.first,
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: app.builtByDeveloper
                          ? Colors.lightBlue.shade900
                          : Colors.grey.shade700,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              app.name,
                              style: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (app.builtByDeveloper) ...<Widget>[
                            const SizedBox(width: 8),
                            _Badge(
                              label: 'DEV',
                              fg: Colors.lightBlue.shade800,
                              bg: Colors.lightBlue.shade50,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '버전 ${app.version}',
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.grey.shade700,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (manualFolderLinked)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              Chip(
                                avatar: Icon(
                                  Icons.folder_special_rounded,
                                  size: 18,
                                  color: Colors.teal.shade800,
                                ),
                                label: const Text(
                                  '내가 붙인 코드 폴더',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                backgroundColor: Colors.teal.shade50,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                              ),
                              TextButton(
                                onPressed: onUnlinkManualFolder,
                                child: const Text('폴더 끊기'),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: pinned ? '고정 해제' : '상단에 고정',
                  onPressed: onTogglePin,
                  icon: Icon(
                    pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                    color: pinned ? Colors.lightBlue.shade700 : Colors.grey,
                  ),
                ),
                IconButton(
                  tooltip: '더 보기',
                  onPressed: onMore,
                  icon: const Icon(Icons.more_horiz_rounded),
                ),
              ],
            ),
            if (linkedScriptLabel != null) ...<Widget>[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.deepOrange.shade50,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.deepOrange.shade200),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.link_rounded,
                      color: Colors.deepOrange.shade800,
                      size: 22,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '붙여 둔 실행 파일',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Colors.deepOrange.shade900,
                            ),
                          ),
                          Text(
                            linkedScriptLabel!,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade800,
                              fontFamily: 'Menlo',
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    TextButton.icon(
                      onPressed: onRunLinkedScript,
                      icon: const Icon(Icons.play_arrow_rounded, size: 20),
                      label: const Text('실행'),
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.deepOrange.shade900,
                      ),
                    ),
                    IconButton(
                      tooltip: '떼기',
                      onPressed: onClearLinkedScript,
                      icon: Icon(
                        Icons.link_off_rounded,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: <Widget>[
                Expanded(
                  flex: 3,
                  child: _BigPrimaryButton(
                    enabled: hasSource && !busy,
                    busy: busy,
                    color: Colors.lightBlue.shade600,
                    icon: Icons.refresh_rounded,
                    label: '재설치',
                    sublabel: hasSource
                        ? '여기서 빌드해서 다시 설치 + 실행'
                        : '소스 폴더 매칭이 없어요',
                    onPressed: hasSource && !busy ? onReinstall : null,
                  ),
                ),
                const SizedBox(width: 10),
                _SquareIconButton(
                  tooltip: '폰에서 실행',
                  icon: Icons.play_arrow_rounded,
                  color: Colors.green.shade600,
                  onPressed: onLaunch,
                ),
                const SizedBox(width: 6),
                _SquareIconButton(
                  tooltip: '실행하면서 라이브 로그 보기',
                  icon: Icons.terminal_rounded,
                  color: Colors.deepPurple.shade600,
                  onPressed: onLaunchWithLog,
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: _BigPrimaryButton(
                    enabled: canPrimaryUninstall,
                    busy: false,
                    color: Colors.red.shade600,
                    icon: Icons.delete_outline_rounded,
                    label: '삭제',
                    sublabel: canPrimaryUninstall
                        ? (app.builtByDeveloper && !app.removable
                              ? '폰에서 제거 (삭제 불가 플래그 무시)'
                              : '폰에서 완전히 지우기')
                        : '삭제 불가로만 표시됨',
                    onPressed: canPrimaryUninstall ? onUninstall : null,
                  ),
                ),
              ],
            ),
            if (!canPrimaryUninstall && !busy) ...<Widget>[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: onForceUninstall,
                  child: Text(
                    '그래도 삭제 시도…',
                    style: TextStyle(
                      color: Colors.red.shade800,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
            if (onWirelessDeploy != null) ...<Widget>[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : () {
                          if (!hasSource) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                behavior: SnackBarBehavior.floating,
                                content: Text(
                                  '소스 프로젝트와 짝이 맞는 앱만 무선 배포할 수 있어요.',
                                ),
                              ),
                            );
                            return;
                          }
                          onWirelessDeploy!();
                        },
                  icon: Icon(
                    Icons.wifi_rounded,
                    size: 20,
                    color: Colors.deepOrange.shade800,
                  ),
                  label: Text(
                    '무선 배포 (Wi‑Fi)',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      color: Colors.deepOrange.shade900,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: Colors.deepOrange.shade300),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
            ],
            if (onCopyIosTerminalRecipe != null) ...<Widget>[
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: busy ? null : onCopyIosTerminalRecipe,
                  icon: Icon(
                    Icons.content_copy_rounded,
                    size: 18,
                    color: Colors.indigo.shade700,
                  ),
                  label: Text(
                    '터미널용 빌드·설치 명령 복사',
                    style: TextStyle(
                      color: Colors.indigo.shade900,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
            if (onLaunchViaTerminal != null) ...<Widget>[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: busy ? null : onLaunchViaTerminal,
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: Colors.indigo.shade300),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    alignment: Alignment.centerLeft,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      Icon(
                        Icons.terminal_rounded,
                        size: 22,
                        color: Colors.indigo.shade700,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              'Terminal 빌드·설치',
                              style: TextStyle(
                                color: Colors.indigo.shade900,
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: <Widget>[
                                Icon(
                                  Icons.folder_open_rounded,
                                  size: 12,
                                  color: Colors.indigo.shade400,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    project?.folderName ?? app.name,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.indigo.shade600,
                                      fontFamily: 'Menlo',
                                      fontWeight: FontWeight.w600,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  child: Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 11,
                                    color: Colors.indigo.shade400,
                                  ),
                                ),
                                Icon(
                                  Icons.phone_iphone_rounded,
                                  size: 12,
                                  color: Colors.indigo.shade400,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    deviceName ?? 'iPhone',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.indigo.shade600,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (onProjectInstallScript != null) ...<Widget>[
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  onPressed: busy ? null : onProjectInstallScript,
                  icon: Icon(
                    Icons.phone_iphone_rounded,
                    size: 18,
                    color: Colors.teal.shade800,
                  ),
                  label: Text(
                    '프로젝트 설치 스크립트',
                    style: TextStyle(
                      color: Colors.teal.shade900,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.teal.shade50,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
            ],
            if (hasSource) ...<Widget>[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.folder_rounded,
                      size: 14,
                      color: Colors.grey.shade500,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        project!.rootPath,
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade600,
                          fontFamily: 'Menlo',
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BigPrimaryButton extends StatelessWidget {
  const _BigPrimaryButton({
    required this.enabled,
    required this.busy,
    required this.color,
    required this.icon,
    required this.label,
    required this.sublabel,
    required this.onPressed,
  });
  final bool enabled;
  final bool busy;
  final Color color;
  final IconData icon;
  final String label;
  final String sublabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final Color bg = enabled ? color : Colors.grey.shade200;
    final Color fg = enabled ? Colors.white : Colors.grey.shade500;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          child: Row(
            children: <Widget>[
              if (busy)
                SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 3, color: fg),
                )
              else
                Icon(icon, size: 28, color: fg),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: fg,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      sublabel,
                      style: TextStyle(
                        fontSize: 11,
                        color: fg.withValues(alpha: 0.85),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SquareIconButton extends StatelessWidget {
  const _SquareIconButton({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onPressed,
  });
  final String tooltip;
  final IconData icon;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: 64,
            height: 64,
            child: Icon(icon, size: 32, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.fg, required this.bg});
  final String label;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: fg),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.showingDevOnly,
    required this.onShowDropZone,
    required this.onPickFolder,
  });
  final bool showingDevOnly;
  final Future<void> Function() onShowDropZone;
  final Future<void> Function() onPickFolder;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.lightBlue.shade100),
      ),
      child: Column(
        children: <Widget>[
          Icon(
            Icons.cleaning_services_rounded,
            size: 48,
            color: Colors.lightBlue.shade200,
          ),
          const SizedBox(height: 12),
          Text(
            showingDevOnly ? '폰에 개발 앱이 없어요' : '표시할 앱이 없어요',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            showingDevOnly
                ? 'Flutter 프로젝트 폴더를 위 드롭 영역에 끌어다 놓으면 첫 빌드를 자동으로 만들어 폰에 설치합니다.'
                : '검색어와 일치하는 앱이 없습니다.',
            style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
            textAlign: TextAlign.center,
          ),
          if (showingDevOnly) ...<Widget>[
            const SizedBox(height: 14),
            ErrorActionRow(
              actions: <ErrorAction>[
                ErrorAction(
                  primary: true,
                  tag: 'show_drop_zone',
                  label: '드롭 영역으로 가기',
                  icon: Icons.cloud_upload_rounded,
                  run: onShowDropZone,
                ),
                ErrorAction(
                  tag: 'pick_folder_install',
                  label: '폴더 선택해서 설치',
                  icon: Icons.folder_open_rounded,
                  run: onPickFolder,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// iPhone tab target card when **시뮬 모드** is on (no devicectl device list).
class _SimulatorTargetCard extends StatelessWidget {
  const _SimulatorTargetCard({
    required this.name,
    required this.id,
    required this.busy,
    required this.onRefresh,
  });

  final String name;
  final String id;
  final bool busy;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      color: const Color(0xFFF8F4FF),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFD1B3FF), width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: <Widget>[
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: const Color(0xFFE8DEFF),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(
                Icons.developer_mode_rounded,
                color: Color(0xFF6A1B9A),
                size: 28,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '시뮬레이터 대상',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Colors.purple.shade700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    name,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    id,
                    style: TextStyle(
                      fontSize: 11,
                      fontFamily: 'Menlo',
                      color: Colors.grey.shade700,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: '시뮬레이터 다시 찾기',
              onPressed: busy ? null : onRefresh,
              icon: busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

class _DropOverlay extends StatelessWidget {
  const _DropOverlay();

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: Container(
          color: Colors.lightBlue.shade400.withValues(alpha: 0.18),
          alignment: Alignment.center,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 32),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(28),
              boxShadow: const <BoxShadow>[
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 30,
                  offset: Offset(0, 8),
                ),
              ],
              border: Border.all(color: Colors.lightBlue.shade400, width: 3),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.download_for_offline_rounded,
                  size: 56,
                  color: Colors.lightBlue.shade600,
                ),
                const SizedBox(height: 12),
                const Text(
                  '놓으면 바로 처리',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 16),
                const DropKindTiles(compact: false),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// --------------------------------------------------------------------------
// Models
// --------------------------------------------------------------------------

class _IosDevice {
  final String identifier;
  final String name;
  final String? platform;

  /// e.g. `iPhone`, `iPad` from devicectl hardwareProperties.
  final String? deviceType;
  final String? reality;
  final String? transportType;
  final String? tunnelState;

  const _IosDevice({
    required this.identifier,
    required this.name,
    required this.platform,
    required this.deviceType,
    required this.reality,
    required this.transportType,
    required this.tunnelState,
  });

  bool get isUsbTransport {
    final String t = (transportType ?? '').trim().toLowerCase();
    return t.contains('wired') || t.contains('usb');
  }

  /// CoreDevice must report a live tunnel, except USB rows sometimes omit it.
  bool get isTunnelConnected {
    final String s = (tunnelState ?? '').trim().toLowerCase();
    if (s == 'connected' || s == 'available') return true;
    if (s.isEmpty && isUsbTransport) return true;
    return false;
  }

  bool get isPhysicalIos {
    final String r = (reality ?? '').trim().toLowerCase();
    if (r.contains('simulat')) return false;
    final String dt = (deviceType ?? '').toLowerCase();
    if (dt.contains('iphone') || dt.contains('ipad') || dt.contains('ipod')) {
      return true;
    }
    final String p = (platform ?? '').toLowerCase();
    if (p.contains('iphone') || p.contains('ipados') || p.contains('ios')) {
      return true;
    }
    return r == 'physical';
  }

  String get transportLabelKo {
    if (isUsbTransport) return 'USB 케이블';
    final String t = (transportType ?? '').trim().toLowerCase();
    if (t.contains('local') || t.contains('network') || t == 'wireless') {
      return '무선(Network)';
    }
    if (t.isEmpty) return '방식 불명';
    return transportType ?? '?';
  }

  factory _IosDevice.fromJson(Map<String, dynamic> json) {
    final hardware = json['hardwareProperties'] as Map<String, dynamic>?;
    final device = json['deviceProperties'] as Map<String, dynamic>?;
    final connectionProperties =
        json['connectionProperties'] as Map<String, dynamic>?;
    return _IosDevice(
      identifier:
          (json['identifier'] as String?) ??
          (hardware?['udid'] as String?) ??
          '',
      name:
          (device?['name'] as String?) ??
          (hardware?['marketingName'] as String?) ??
          'iPhone',
      platform: hardware?['platform'] as String?,
      deviceType: hardware?['deviceType'] as String?,
      reality: hardware?['reality'] as String?,
      transportType: connectionProperties?['transportType'] as String?,
      tunnelState: connectionProperties?['tunnelState'] as String?,
    );
  }
}
