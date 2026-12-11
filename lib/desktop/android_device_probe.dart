import 'dart:io';

import 'package:flutter/foundation.dart';

import 'silent_log.dart';

/// One row from `adb devices -l`.
class ConnectedAndroidDevice {
  const ConnectedAndroidDevice({
    required this.serial,
    required this.state,
    this.model,
    this.product,
    this.transportUsb = false,
  });

  final String serial;
  final String state;
  final String? model;
  final String? product;
  final bool transportUsb;

  bool get isReady => state == 'device';

  String get displayLabel {
    final String name = model ?? product ?? serial;
    if (transportUsb) return '$name (USB)';
    return name;
  }
}

/// Resolves `adb` and lists attached Android devices (USB debugging).
abstract final class AndroidDeviceProbe {
  AndroidDeviceProbe._();

  static Future<String?> resolveAdbBin() async {
    final ProcessResult w =
        await Process.run('which', <String>['adb'], runInShell: false);
    if (w.exitCode == 0) {
      final String p = w.stdout.toString().trim();
      if (p.isNotEmpty) return p;
    }
    final String home = Platform.environment['HOME'] ?? '';
    const List<String> candidates = <String>[
      '/opt/homebrew/bin/adb',
      '/usr/local/bin/adb',
      '/opt/homebrew/share/android-commandlinetools/platform-tools/adb',
    ];
    for (final String p in candidates) {
      if (await File(p).exists()) return p;
    }
    if (home.isNotEmpty) {
      final String sdk =
          '$home/Library/Android/sdk/platform-tools/adb';
      if (await File(sdk).exists()) return sdk;
    }
    return null;
  }

  static Future<List<ConnectedAndroidDevice>> listDevices() async {
    final String? adb = await resolveAdbBin();
    if (adb == null) return const <ConnectedAndroidDevice>[];

    try {
      final ProcessResult r = await Process.run(
        adb,
        <String>['devices', '-l'],
      ).timeout(const Duration(seconds: 8));
      if (r.exitCode != 0) return const <ConnectedAndroidDevice>[];
      return listDevicesFromOutput(r.stdout.toString());
    } catch (e) {
      await SilentLog.info('android_device_probe', 'list_failed err=$e');
      return const <ConnectedAndroidDevice>[];
    }
  }

  @visibleForTesting
  static List<ConnectedAndroidDevice> listDevicesFromOutput(String raw) {
    final List<ConnectedAndroidDevice> out = <ConnectedAndroidDevice>[];
    for (final String line in raw.split('\n')) {
      final String t = line.trim();
      if (t.isEmpty || t.startsWith('List of devices')) continue;
      final List<String> parts = t.split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final String serial = parts[0];
      final String state = parts[1];
      String? model;
      String? product;
      var usb = false;
      for (final String p in parts.skip(2)) {
        if (p.startsWith('model:')) model = p.substring(6);
        if (p.startsWith('product:')) product = p.substring(8);
        if (p.startsWith('usb:')) usb = true;
        if (p == 'transport_id:') {/* skip id */ }
      }
      if (serial.contains('emulator') && !usb) {
        // keep emulators but prefer USB later
      }
      out.add(
        ConnectedAndroidDevice(
          serial: serial,
          state: state,
          model: model,
          product: product,
          transportUsb: usb || !serial.contains('emulator'),
        ),
      );
    }
    return out;
  }

  /// First ready device — USB physical preferred over emulator.
  static Future<ConnectedAndroidDevice?> pickDefaultReadyDevice() async {
    final List<ConnectedAndroidDevice> all = await listDevices();
    final List<ConnectedAndroidDevice> ready =
        all.where((ConnectedAndroidDevice d) => d.isReady).toList();
    if (ready.isEmpty) return null;
    final List<ConnectedAndroidDevice> usb =
        ready.where((ConnectedAndroidDevice d) => d.transportUsb).toList();
    if (usb.length == 1) return usb.first;
    if (usb.isNotEmpty) return usb.first;
    if (ready.length == 1) return ready.first;
    return ready.first;
  }

  static Future<bool> adbAvailable() async =>
      (await resolveAdbBin()) != null;
}
