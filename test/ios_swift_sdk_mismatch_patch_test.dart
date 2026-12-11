import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/ios_swift_sdk_mismatch_patch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('detects iOS Swift SDK mismatch from CutSync-style log', () {
    const String log = '''
Swift Compiler Error: Missing argument label 'multiplier:'
AppDelegate.swift:731: error:
Swift Compiler Error: no member 'maximumDelayTime'
VoiceRecorderEngine.swift:88: error:
Swift Compiler Error: no member 'setInputVolume'
''';
    expect(failureLogLooksLikeIosSwiftSdkApiMismatch(log), isTrue);
    expect(
      extractIosSwiftErrorFileNames(log),
      containsAll(<String>['AppDelegate.swift', 'VoiceRecorderEngine.swift']),
    );
  });

  test('patchCmTimeMultiplyByFloat64 adds multiplier label', () {
    const String before = '''
let scaled = CMTimeMultiplyByFloat64(duration, 1.0 / playbackRate)
let maxSource = CMTimeMultiplyByFloat64(remaining, bgRate)
''';
    final String after =
        IosSwiftSdkMismatchPatch.patchCmTimeMultiplyByFloat64(before);
    expect(after, contains('multiplier: 1.0 / playbackRate'));
    expect(after, contains('multiplier: bgRate'));
    expect(after, isNot(contains('CMTimeMultiplyByFloat64(duration, 1.0')));
  });

  test('stripMaximumDelayTimeLines removes property assignment', () {
    const String before = '''
delay.maximumDelayTime = 2.0
delay.delayTime = 0.1
''';
    final String after =
        IosSwiftSdkMismatchPatch.stripMaximumDelayTimeLines(before);
    expect(after, isNot(contains('maximumDelayTime')));
    expect(after, contains('delayTime'));
  });

  test('patchVoiceRecorderEchoMix adds dry/wet nodes', () {
    const String broken = '''
final class VoiceRecorderEngine {
  private var monitorMixer: AVAudioMixerNode?
  func start() {
    if self.echoEnabled {
      let delay = AVAudioUnitDelay()
      delay.maximumDelayTime = 2
      eng.connect(input, to: mixer, format: format)
      applyEchoParameters()
    } else {
      eng.connect(input, to: mixer, format: format)
    }
  }
  private func applyEchoParameters() {
    monitorMixer?.setInputVolume(0.5, bus: 0)
  }
  private func stopInternal() {
    monitorMixer = nil
  }
}
''';
    final String? patched =
        IosSwiftSdkMismatchPatch.patchVoiceRecorderEchoMix(broken);
    expect(patched, isNotNull);
    expect(patched!, contains('dryGainNode'));
    expect(patched, contains('wetGainNode'));
    expect(patched, contains('outputVolume = dryGain'));
    expect(patched, isNot(contains('setInputVolume')));
    expect(patched, isNot(contains('maximumDelayTime')));
  });

  test('detects ManagedSettings webDomains .specific mismatch', () {
    const String log = '''
Swift Compiler Error (Xcode): Type 'Set<WebDomainToken>?' has no member 'specific'
ScreenTimeBridge.swift:192:33
''';
    expect(failureLogLooksLikeManagedSettingsWebDomainsSpecific(log), isTrue);
    expect(failureLogLooksLikeIosSwiftSdkApiMismatch(log), isTrue);
  });

  test('patchManagedSettingsWebDomains assigns token set directly', () {
    const String before = '''
      store.shield.webDomains = .specific(selection.webDomainTokens, except: Set())
''';
    final String after =
        IosSwiftSdkMismatchPatch.patchManagedSettingsWebDomains(before);
    expect(
      after,
      contains('store.shield.webDomains = selection.webDomainTokens'),
    );
    expect(after, isNot(contains('.specific(')));
  });
}
