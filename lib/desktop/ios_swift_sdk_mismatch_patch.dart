import 'dart:io';

import 'package:flutter/foundation.dart';

import 'failure_patterns.dart';

/// Result of scanning/patching Swift sources for newer iOS SDK API rules.
class IosSwiftSdkMismatchPatchResult {
  const IosSwiftSdkMismatchPatchResult({
    required this.changed,
    this.filesTouched = const <String>[],
    this.fixesApplied = const <String>[],
  });

  final bool changed;
  final List<String> filesTouched;
  final List<String> fixesApplied;
}

/// Patches common **iOS SDK vs older Swift** mismatches after Xcode upgrades.
///
/// CutSync-class fixes: `CMTimeMultiplyByFloat64(multiplier:)`, remove
/// `maximumDelayTime`, echo mix via `dryGainNode` / `wetGainNode`.
abstract final class IosSwiftSdkMismatchPatch {
  IosSwiftSdkMismatchPatch._();

  static const String _patchMarker = '// DeleteFix: iOS SDK API alignment';

  static bool isEligible(String logText) =>
      failureLogLooksLikeIosSwiftSdkApiMismatch(logText);

  static Future<bool> attemptRecovery({
    required String projectRoot,
    required String logText,
    required void Function(String line) log,
  }) async {
    if (!isEligible(logText)) return false;

    final IosSwiftSdkMismatchPatchResult r = await applyUnderIosTree(
      projectRoot: projectRoot,
      logText: logText,
    );

    if (!r.changed) {
      log(
        '▌ 자동 파일럿: iOS Swift SDK 패치할 소스 변경이 없었어요 '
        '(이미 고쳤거나 수동 수정 필요).',
      );
      return false;
    }

    for (final String fix in r.fixesApplied) {
      log('▌   · $fix');
    }
    for (final String f in r.filesTouched.take(6)) {
      log('▌   · $f');
    }
    log(
      '▌ 자동 파일럿: Swift 소스 ${r.filesTouched.length}개 파일 패치 — '
      '**빌드를 한 번 더** 시도합니다.',
    );
    return true;
  }

  static Future<IosSwiftSdkMismatchPatchResult> applyUnderIosTree({
    required String projectRoot,
    required String logText,
  }) async {
    final Directory iosDir = Directory('$projectRoot/ios');
    if (!await iosDir.exists()) {
      return const IosSwiftSdkMismatchPatchResult(changed: false);
    }

    final List<String> files = await _listSwiftFiles(iosDir);
    final List<String> touched = <String>[];
    final List<String> fixes = <String>[];

    for (final String path in files) {
      final File f = File(path);
      var content = await f.readAsString();
      if (content.contains(_patchMarker)) continue;

      final String before = content;

      if (failureLogLooksLikeCmTimeMultiplyMissingLabel(logText) ||
          content.contains('CMTimeMultiplyByFloat64(')) {
        final String next = patchCmTimeMultiplyByFloat64(content);
        if (next != content) {
          content = next;
          fixes.add('CMTimeMultiplyByFloat64 → multiplier: ($path)');
        }
      }

      if (failureLogLooksLikeAvAudioMaximumDelayTime(logText) ||
          content.contains('maximumDelayTime')) {
        final String next = stripMaximumDelayTimeLines(content);
        if (next != content) {
          content = next;
          fixes.add('maximumDelayTime 제거 ($path)');
        }
      }

      if (failureLogLooksLikeManagedSettingsWebDomainsSpecific(logText) ||
          content.contains('.webDomains = .specific(')) {
        final String next = patchManagedSettingsWebDomains(content);
        if (next != content) {
          content = next;
          fixes.add('webDomains → Set 직접 할당 ($path)');
        }
      }

      if ((failureLogLooksLikeAvAudioSetInputVolume(logText) ||
              content.contains('setInputVolume')) &&
          path.endsWith('VoiceRecorderEngine.swift')) {
        final String? next = patchVoiceRecorderEchoMix(content);
        if (next != null && next != content) {
          content = next;
          fixes.add('VoiceRecorder echo → dry/wet mixers ($path)');
        }
      } else if (content.contains('setInputVolume')) {
        final String next = stripSetInputVolumeLines(content);
        if (next != content) {
          content = next;
          fixes.add(
            'setInputVolume 호출 제거 ($path) — echo 라우팅은 수동 확인',
          );
        }
      }

      if (content != before) {
        if (!content.contains(_patchMarker)) {
          content = '$_patchMarker\n$content';
        }
        await f.writeAsString(content);
        touched.add(path);
      }
    }

    return IosSwiftSdkMismatchPatchResult(
      changed: touched.isNotEmpty,
      filesTouched: touched,
      fixesApplied: fixes,
    );
  }

  /// `shield.webDomains = .specific(tokens, except:)` → `shield.webDomains = tokens`.
  @visibleForTesting
  static String patchManagedSettingsWebDomains(String content) {
    final RegExp re = RegExp(
      r'(\.webDomains\s*=\s*)\.specific\(\s*([^,]+)\.webDomainTokens\s*,\s*except:\s*Set\(\)\s*\)',
    );
    return content.replaceAllMapped(
      re,
      (Match m) => '${m.group(1)}${m.group(2)!.trim()}.webDomainTokens',
    );
  }

  /// `CMTimeMultiplyByFloat64(a, b)` → `CMTimeMultiplyByFloat64(a, multiplier: b)`.
  @visibleForTesting
  static String patchCmTimeMultiplyByFloat64(String content) {
    final RegExp re = RegExp(
      r'CMTimeMultiplyByFloat64\(\s*([^,()]+?)\s*,\s*(?!multiplier:)([^)]+?)\s*\)',
    );
    return content.replaceAllMapped(re, (Match m) {
      final String a = m.group(1)!.trim();
      final String b = m.group(2)!.trim();
      return 'CMTimeMultiplyByFloat64($a, multiplier: $b)';
    });
  }

  @visibleForTesting
  static String stripMaximumDelayTimeLines(String content) {
    return content
        .split('\n')
        .where(
          (String line) =>
              !line.contains('.maximumDelayTime') &&
              !line.contains('maximumDelayTime ='),
        )
        .join('\n');
  }

  @visibleForTesting
  static String stripSetInputVolumeLines(String content) {
    return content
        .split('\n')
        .where((String line) => !line.contains('setInputVolume'))
        .join('\n');
  }

  /// Migrates macOS-style echo routing to iOS-safe dry/wet mixer nodes.
  @visibleForTesting
  static String? patchVoiceRecorderEchoMix(String content) {
    if (content.contains('dryGainNode') &&
        content.contains('wetGainNode') &&
        !content.contains('setInputVolume')) {
      return null;
    }
    if (!content.contains('setInputVolume') &&
        !content.contains('maximumDelayTime') &&
        !content.contains('AVAudioUnitDelay')) {
      return null;
    }

    var out = content;

    if (!out.contains('dryGainNode')) {
      out = out.replaceFirst(
        RegExp(r'(private var monitorMixer: AVAudioMixerNode\?\s*\n)'),
        r'$1  private var dryGainNode: AVAudioMixerNode?\n'
        r'  private var wetGainNode: AVAudioMixerNode?\n',
      );
    }

    const String echoBlock = '''    if self.echoEnabled {
      let delay = AVAudioUnitDelay()
      eng.attach(delay)
      delayUnit = delay

      let dryMix = AVAudioMixerNode()
      let wetMix = AVAudioMixerNode()
      eng.attach(dryMix)
      eng.attach(wetMix)
      dryGainNode = dryMix
      wetGainNode = wetMix

      eng.connect(input, to: dryMix, format: format)
      eng.connect(dryMix, to: mixer, fromBus: 0, toBus: 0, format: format)
      eng.connect(input, to: delay, format: format)
      eng.connect(delay, to: wetMix, format: format)
      eng.connect(wetMix, to: mixer, fromBus: 0, toBus: 1, format: format)
      applyEchoParameters()
    } else {
      delayUnit = nil
      dryGainNode = nil
      wetGainNode = nil
      eng.connect(input, to: mixer, format: format)
    }''';

    final RegExp echoRe = RegExp(
      r'    if self\.echoEnabled \{[\s\S]*?\n    \} else \{',
    );
    if (echoRe.hasMatch(out)) {
      out = out.replaceFirst(echoRe, echoBlock);
    }

    final RegExp applyRe = RegExp(
      r'  private func applyEchoParameters\(\) \{[\s\S]*?\n  \}',
    );
    const String applyBody = '''  private func applyEchoParameters() {
    guard let delay = delayUnit else { return }
    let wet = echoEnabled ? echoAmount : 0
    let delaySeconds = 0.11 + Double(wet) * 0.17
    delay.delayTime = TimeInterval(delaySeconds)
    delay.feedback = 12 + wet * 38
    delay.lowPassCutoff = 12_000 - wet * 4_000
    delay.wetDryMix = echoEnabled ? (22 + wet * 58) : 0

    let dryGain = echoEnabled ? max(0.12, 1.0 - wet * 0.72) : 1.0
    let wetGain = echoEnabled ? (0.35 + wet * 0.85) : 0
    dryGainNode?.outputVolume = dryGain
    wetGainNode?.outputVolume = wetGain
  }''';
    if (applyRe.hasMatch(out)) {
      out = out.replaceFirst(applyRe, applyBody);
    }

    out = stripMaximumDelayTimeLines(out);
    out = stripSetInputVolumeLines(out);

    if (!out.contains('dryGainNode = nil') &&
        out.contains('monitorMixer = nil')) {
      out = out.replaceFirst(
        'monitorMixer = nil',
        'monitorMixer = nil\n    dryGainNode = nil\n    wetGainNode = nil',
      );
    }

    return out == content ? null : out;
  }

  static Future<List<String>> _listSwiftFiles(Directory root) async {
    final List<String> out = <String>[];
    await for (final FileSystemEntity e in root.list(
      recursive: true,
      followLinks: false,
    )) {
      if (e is! File) continue;
      if (e.path.endsWith('.swift')) out.add(e.path);
    }
    return out;
  }
}
