import 'dart:io';

import 'package:flutter/services.dart';

import 'failure_patterns.dart';
import 'jobs.dart';

class SigningFailureNotice {
  const SigningFailureNotice({required this.title, required this.body});

  final String title;
  final String body;
}

/// Sends one actionable macOS notification for a recognized signing failure.
/// The ordinary job log remains the fallback when notification permission is
/// unavailable or the platform channel cannot be reached.
abstract final class SigningFailureNotification {
  SigningFailureNotification._();

  static const MethodChannel _channel = MethodChannel(
    'dev.rogan.deletefix/signing_failure_notification',
  );
  static final Set<String> _attemptedJobs = <String>{};

  static SigningFailureNotice? classify(String logText) {
    if (failureLogLooksLikePlaUpdateRequired(logText)) {
      return const SigningFailureNotice(
        title: 'Delete Fix: Apple 개발자 약관 확인 필요',
        body:
            'developer.apple.com/account의 Membership에서 최신 Apple Developer Program License Agreement를 확인하세요. 조직 계정이면 Account Holder가 검토하고 동의해야 합니다. 동의한 뒤 Delete Fix에서 다시 시도하세요.',
      );
    }
    if (failureLogLooksLikeIosNoXcodeAccount(logText)) {
      return const SigningFailureNotice(
        title: 'Delete Fix: Xcode 로그인 필요',
        body:
            'Xcode를 열고 Xcode → Settings → Accounts에서 Apple ID에 로그인한 뒤 Team을 확인하세요. 완료 후 Delete Fix로 돌아와 실패 작업을 다시 시작하세요.',
      );
    }
    if (failureLogLooksLikeXcodeDevelopmentTeamMissing(logText)) {
      return const SigningFailureNotice(
        title: 'Delete Fix: Xcode Team 선택 필요',
        body:
            'Xcode → Settings → Accounts에서 Apple ID와 Team을 확인한 뒤, 프로젝트 → App/Extension 타깃 → Signing & Capabilities에서 해당 Team을 선택하세요.',
      );
    }
    if (failureLogLooksLikeMissingDevelopmentCertificatePrivateKey(logText)) {
      return const SigningFailureNotice(
        title: 'Delete Fix: 서명 인증서 확인 필요',
        body:
            'Xcode → Settings → Accounts → Team → Manage Certificates에서 Apple Development 인증서와 개인 키를 확인하세요. 다른 Mac의 인증서를 폐기하기 전에는 영향부터 확인하세요.',
      );
    }
    if (failureLogLooksLikeIosEntitlementProvisioningMismatch(logText) ||
        failureLogLooksLikeProvisioningProfileMissing(logText) ||
        failureLogLooksLikeIosProfileCertificateMismatch(logText)) {
      return const SigningFailureNotice(
        title: 'Delete Fix: 프로비저닝 설정 확인 필요',
        body:
            'Xcode → 프로젝트 → 각 App/Extension 타깃 → Signing & Capabilities에서 Team과 Automatically manage signing을 확인하세요. 권한(capability) 불일치는 Apple Developer 설정도 확인해야 합니다.',
      );
    }
    if (failureLogLooksLikeIosDeviceInstallCodeSignature(logText)) {
      return const SigningFailureNotice(
        title: 'Delete Fix: 앱 서명 확인 필요',
        body:
            'Xcode → 프로젝트 → App 타깃 → Signing & Capabilities에서 Team과 서명 설정을 확인한 뒤 다시 빌드·설치하세요. 계정 로그인 문제인지 프로파일 문제인지 작업 로그도 확인하세요.',
      );
    }
    return null;
  }

  static Future<void> notifyIfNeeded(Job job) async {
    if (!Platform.isMacOS || _attemptedJobs.contains(job.id)) return;
    final SigningFailureNotice? notice = classify(job.log.join('\n'));
    if (notice == null) return;
    _attemptedJobs.add(job.id);
    await _send(job.id, notice.title, notice.body, job.appendLine);
  }

  /// Notify the user when Only Chat cannot continue until its selected AI
  /// provider is authenticated. Credentials stay in Only Chat's own sign-in UI.
  static Future<void> notifyProviderLoginRequired({
    required String jobId,
    required void Function(String line) appendLine,
  }) async {
    if (!Platform.isMacOS || !_attemptedJobs.add('onlychat-auth:$jobId')) {
      return;
    }
    await _send(
      'onlychat-auth:$jobId',
      'Delete Fix: Only Chat 로그인 필요',
      'Only Chat에서 선택된 AI Router 계정에 로그인한 뒤, 이 수리 창에서 다시 시도하세요. 비밀번호나 인증 코드는 채팅에 보내지 마세요.',
      appendLine,
    );
  }

  static Future<void> notifyAppleDeveloperLoginRequired({
    required String jobId,
    required void Function(String line) appendLine,
  }) async {
    if (!Platform.isMacOS || !_attemptedJobs.add('apple-auth:$jobId')) {
      return;
    }
    await _send(
      'apple-auth:$jobId',
      'Delete Fix: Apple 개발자 계정 로그인 필요',
      'Xcode → Settings → Accounts에서 Apple ID에 로그인한 뒤 Delete Fix 수리 창으로 돌아와 다시 시도하세요. 비밀번호나 인증 코드는 채팅에 보내지 마세요.',
      appendLine,
    );
  }

  static Future<void> _send(
    String jobId,
    String title,
    String body,
    void Function(String line) appendLine,
  ) async {
    try {
      final String? result = await _channel.invokeMethod<String>(
        'notify',
        <String, String>{'jobId': jobId, 'title': title, 'body': body},
      );
      if (result != 'scheduled') {
        appendLine(
          '▌ macOS 알림을 표시할 수 없습니다. System Settings → Notifications → Delete Fix → Allow Notifications를 켜세요. 해결 경로: $body',
        );
      }
    } on PlatformException catch (error) {
      appendLine(
        '▌ macOS 알림을 보내지 못했습니다 (${error.code}). 작업 로그에 해결 경로를 남겼습니다: $body',
      );
    } on MissingPluginException {
      appendLine('▌ macOS 알림 연결을 찾지 못했습니다. 작업 로그의 안내를 확인하세요: $body');
    }
  }
}
