import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'devicectl_cli.dart';
import 'device_tunnel_json.dart';
import 'jobs.dart';
import 'silent_log.dart';

String? deviceConnectionEvent(String line) {
  final List<String> fields = line.trim().split(RegExp(r'\s+'));
  if (fields.length < 2 ||
      !const <String>{'Add', 'Rmv'}.contains(fields[1]) ||
      !line.contains('_remotepairing._tcp.')) {
    return null;
  }
  return fields[1];
}

/// Live USB/CoreDevice link for the iPhone selected on the home screen.
enum DeviceLinkStatus {
  /// No device picked, or not probed yet.
  unknown,

  /// `devicectl list` in flight.
  checking,

  /// Selected id is listed with a usable tunnel.
  connected,

  /// Was connected (or listed) but probe no longer sees it.
  disconnected,

  /// [DeviceLinkSelfHealCoordinator] is probing/healing a false disconnect.
  recovering,
}

/// Refreshes connection state after Apple reports a paired-device change.
class DeviceConnectionMonitor extends ChangeNotifier {
  DeviceConnectionMonitor._({
    bool? isMacOS,
    Future<Process> Function()? processStarter,
  }) : _isMacOS = isMacOS ?? Platform.isMacOS,
       _processStarter =
           processStarter ??
           (() => Process.start('/usr/bin/dns-sd', const <String>[
             '-B',
             '_remotepairing._tcp',
             'local.',
           ]));

  @visibleForTesting
  DeviceConnectionMonitor.forTest({
    required Future<Process> Function() processStarter,
  }) : this._(isMacOS: true, processStarter: processStarter);

  static final DeviceConnectionMonitor instance = DeviceConnectionMonitor._();

  static const Duration _eventQuietPeriod = Duration(seconds: 4);

  final bool _isMacOS;
  final Future<Process> Function() _processStarter;

  String? _deviceId;
  String? _deviceName;
  DeviceLinkStatus _status = DeviceLinkStatus.unknown;
  bool _paused = false;
  Process? _deviceBrowser;
  StreamSubscription<String>? _deviceBrowserOutput;
  Timer? _eventDebounce;
  int _browserLifecycle = 0;
  int? _browserStartingLifecycle;
  final StreamController<void> _discoveryEvents =
      StreamController<void>.broadcast();
  bool _probeBusy = false;
  bool _selfHealActive = false;
  DateTime? _lastConnectedAt;
  DateTime? _disconnectedSince;

  String? get deviceId => _deviceId;
  String? get deviceName => _deviceName;
  DeviceLinkStatus get status => _status;
  DateTime? get lastConnectedAt => _lastConnectedAt;
  DateTime? get disconnectedSince => _disconnectedSince;

  bool get isConnected => _status == DeviceLinkStatus.connected;

  bool get isRecovering => _status == DeviceLinkStatus.recovering;

  Stream<void> get discoveryEvents => _discoveryEvents.stream;

  void startDiscovery() => unawaited(_startDeviceBrowser());

  void setPaused(bool paused) {
    if (_paused == paused) return;
    _paused = paused;
    if (paused) {
      return;
    }
    if (_deviceId != null) unawaited(_probeOnce());
    notifyListeners();
  }

  void configure({required String? deviceId, String? deviceName}) {
    final String? id = deviceId?.trim();
    if (id == null || id.isEmpty) {
      _deviceId = null;
      _deviceName = null;
      _status = DeviceLinkStatus.unknown;
      _disconnectedSince = null;
      notifyListeners();
      return;
    }
    final bool idChanged = _deviceId != id;
    _deviceId = id;
    _deviceName = deviceName?.trim().isNotEmpty == true
        ? deviceName!.trim()
        : null;
    if (idChanged) {
      _status = DeviceLinkStatus.checking;
      _disconnectedSince = null;
    }
    startDiscovery();
    notifyListeners();
    if (idChanged) {
      unawaited(_probeOnce());
    }
  }

  /// Call after a full device refresh so UI matches devicectl immediately.
  void reportFromDeviceList({
    required Iterable<({String id, bool tunnelReady})> devices,
    required String? selectedId,
    String? selectedName,
  }) {
    if (selectedId == null || selectedId.trim().isEmpty) {
      configure(deviceId: null);
      return;
    }
    final String id = selectedId.trim();
    _deviceId = id;
    if (selectedName != null && selectedName.trim().isNotEmpty) {
      _deviceName = selectedName.trim();
    }
    final bool tunnelOk = devices.any(
      (({String id, bool tunnelReady}) d) => d.id == id && d.tunnelReady,
    );
    _applyStatus(
      tunnelOk ? DeviceLinkStatus.connected : DeviceLinkStatus.disconnected,
    );
    startDiscovery();
    notifyListeners();
  }

  void markConnected({String? name}) {
    if (name != null && name.trim().isNotEmpty) {
      _deviceName = name.trim();
    }
    _applyStatus(DeviceLinkStatus.connected);
    notifyListeners();
  }

  void beginSelfHeal() {
    if (_deviceId == null) return;
    _selfHealActive = true;
    _status = DeviceLinkStatus.recovering;
    notifyListeners();
  }

  void endSelfHeal() {
    _selfHealActive = false;
    if (_status == DeviceLinkStatus.recovering) {
      _status = DeviceLinkStatus.disconnected;
      notifyListeners();
    }
  }

  void markDisconnected() {
    _applyStatus(DeviceLinkStatus.disconnected);
    notifyListeners();
  }

  void disposeMonitor() {
    _browserLifecycle++;
    _browserStartingLifecycle = null;
    _eventDebounce?.cancel();
    _eventDebounce = null;
    _deviceBrowserOutput?.cancel();
    _deviceBrowserOutput = null;
    final Process? browser = _deviceBrowser;
    _deviceBrowser = null;
    browser?.kill();
    _deviceId = null;
    _deviceName = null;
    _status = DeviceLinkStatus.unknown;
    _paused = false;
    _probeBusy = false;
  }

  Future<void> _startDeviceBrowser() async {
    if (!_isMacOS || _deviceBrowser != null) return;
    final int lifecycle = _browserLifecycle;
    if (_browserStartingLifecycle == lifecycle) return;
    _browserStartingLifecycle = lifecycle;
    try {
      final Process process = await _processStarter();
      if (lifecycle != _browserLifecycle) {
        process.kill();
        await process.exitCode;
        return;
      }
      _deviceBrowser = process;
      _deviceBrowserOutput = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_onDeviceBrowserLine, onError: (_) {});
      unawaited(process.stderr.drain<void>());
      unawaited(
        process.exitCode.then((_) {
          if (identical(_deviceBrowser, process)) _deviceBrowser = null;
        }),
      );
    } catch (_) {
      // Device list refresh still works from the toolbar if Bonjour is unavailable.
    } finally {
      if (_browserStartingLifecycle == lifecycle) {
        _browserStartingLifecycle = null;
      }
    }
  }

  void _onDeviceBrowserLine(String line) {
    if (deviceConnectionEvent(line) == null) return;
    _eventDebounce?.cancel();
    _eventDebounce = Timer(_eventQuietPeriod, () {
      _eventDebounce = null;
      _discoveryEvents.add(null);
    });
  }

  Future<void> _probeOnce() async {
    final String? id = _deviceId;
    if (id == null || id.isEmpty || _paused || _probeBusy) return;
    if (JobController.instance.suspendBackgroundDevicectl ||
        JobController.instance.hasRunningIosHeavyContention) {
      return;
    }

    _probeBusy = true;
    if (_status != DeviceLinkStatus.connected) {
      _status = DeviceLinkStatus.checking;
      notifyListeners();
    }
    try {
      final result = await DevicectlCli.run(const <String>[
        'list',
        'devices',
        '--json-output',
        '-',
      ], timeout: const Duration(seconds: 18));
      if (id != _deviceId) return;
      if (result.exitCode != 0) return;

      final bool tunnelOk = DeviceTunnelJson.selectedIdTunnelReady(
        id,
        result.stdout.toString(),
      );
      if (_selfHealActive) return;
      _applyStatus(
        tunnelOk ? DeviceLinkStatus.connected : DeviceLinkStatus.disconnected,
      );
      notifyListeners();
    } catch (_) {
      // Transient devicectl flake — keep last status.
    } finally {
      _probeBusy = false;
    }
  }

  void _applyStatus(DeviceLinkStatus next) {
    final DeviceLinkStatus prev = _status;
    if (next == DeviceLinkStatus.connected) {
      _lastConnectedAt = DateTime.now();
      _disconnectedSince = null;
    } else if (next == DeviceLinkStatus.disconnected &&
        prev == DeviceLinkStatus.connected) {
      _disconnectedSince = DateTime.now();
      unawaited(
        SilentLog.info(
          'device_link_lost',
          'device=$_deviceId name=${_deviceName ?? "?"}',
        ),
      );
    } else if (next == DeviceLinkStatus.disconnected &&
        _disconnectedSince == null) {
      _disconnectedSince = DateTime.now();
    }
    _status = next;
  }
}
