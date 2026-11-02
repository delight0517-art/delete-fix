import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'deploy_track_store.dart';
import 'mac_disk_space_recovery.dart';

/// StorageGuard publishes readiness; the consumer must still acquire its budget.
class StorageGuardCapacity {
  StorageGuardCapacity({Directory? directory})
    : directory =
          directory ??
          Directory(
            '${Platform.environment['HOME']}/Library/Application Support/StorageGuard',
          );

  final Directory directory;
  StreamSubscription<FileSystemEvent>? _subscription;
  String _signature = '';
  bool _closed = false;

  static String key(DeployBacklogEntry entry, String device) =>
      jsonEncode([device, entry.projectRoot, entry.bundleId]);

  static bool isCapacityDenial(Iterable<String> lines) => lines.any(
    (line) => line.contains('용량 부족:') && line.contains('requiredGiB'),
  );

  Future<void> cancelSatisfied(
    Iterable<DeployBacklogEntry> entries,
    String device,
  ) async {
    final file = File('${directory.path}/state.json');
    if (!await file.exists()) return;
    final state = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final waits = state['capacityWaits'];
    if (waits is! Map) return;
    final keys = waits.values
        .whereType<Map>()
        .where((row) => row['consumer'] == 'deletefix')
        .map((row) => row['key'])
        .toSet();
    for (final entry in entries.where(
      (entry) => entry.platform == DeployPlatform.iphone,
    )) {
      if (keys.contains(key(entry, device)) &&
          (!entry.selected || !entry.shouldAutoUpdateInstalledIphone)) {
        await updateWait(entry, device, waiting: false);
      }
    }
  }

  static Future<void> updateWait(
    DeployBacklogEntry entry,
    String device, {
    required bool waiting,
  }) async {
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) {
      throw StateError('HOME이 없어 용량 대기열을 저장할 수 없습니다.');
    }
    final result = await Process.run('$home/bin/storage-guard', [
      waiting ? 'wait-register' : 'wait-cancel',
      '--consumer',
      'deletefix',
      '--key',
      key(entry, device),
      if (waiting) ...[
        '--peak-gib',
        '${MacDiskSpaceRecovery.autoIosUpdateEstimateGb}',
        '--target',
        home,
        '--task',
        'Delete Fix · ${entry.folderName} · ${entry.localVersion}',
      ],
    ]);
    if (result.exitCode != 0) {
      throw StateError('용량 대기열 저장 실패: ${result.stdout} ${result.stderr}');
    }
  }

  static String readySignature(Map<String, dynamic> state) {
    final waits = state['capacityWaits'];
    if (waits is! Map) return '';
    final ready = <String>[];
    for (final entry in waits.entries) {
      final row = entry.value;
      if (row is Map &&
          row['consumer'] == 'deletefix' &&
          row['state'] == 'ready') {
        ready.add('${entry.key}:${row['readyAt']}');
      }
    }
    ready.sort();
    return ready.join('|');
  }

  Future<Set<String>> readyKeys() => _keysForState('ready');
  Future<Set<String>> waitingKeys() => _keysForState('waiting');

  Future<Set<String>> _keysForState(String status) async {
    final file = File('${directory.path}/state.json');
    if (!await file.exists()) return {};
    final state = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final waits = state['capacityWaits'];
    if (waits is! Map) return {};
    return waits.values
        .whereType<Map>()
        .where(
          (row) => row['consumer'] == 'deletefix' && row['state'] == status,
        )
        .map((row) => row['key'])
        .whereType<String>()
        .toSet();
  }

  Future<void> start(
    void Function() onReady, {
    required void Function(Object) onError,
  }) async {
    try {
      await directory.create(recursive: true);
      if (_closed) return;
      Future<void> refresh() async {
        try {
          final file = File('${directory.path}/state.json');
          if (!await file.exists() || _closed) return;
          final state = jsonDecode(await file.readAsString());
          if (state is! Map<String, dynamic> || _closed) return;
          final signature = readySignature(state);
          if (signature == _signature) return;
          _signature = signature;
          if (signature.isNotEmpty) onReady();
        } catch (error) {
          if (!_closed) onError(error);
        }
      }

      // Watch the directory because StorageGuard replaces state.json atomically.
      _subscription = directory.watch().listen(
        (_) => unawaited(refresh()),
        onError: onError,
      );
      await refresh();
    } catch (error) {
      if (!_closed) onError(error);
    }
  }

  void dispose() {
    _closed = true;
    unawaited(_subscription?.cancel());
  }
}
