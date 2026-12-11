import 'dart:async';

import 'package:flutter/material.dart';

import 'app_navigator.dart';
import 'sibling_install_prefs.dart';
import 'sibling_install_safety_probe.dart';

/// Decision returned by [SiblingInstallSafetySheet.confirmIfNeeded].
enum SiblingSafetyDecision {
  /// No risky backends detected — proceed silently.
  noRiskProceed,

  /// User already acknowledged this exact risk set for this project.
  alreadyAcknowledgedProceed,

  /// User just confirmed and the ack was recorded.
  userConfirmedProceed,

  /// User cancelled — caller must abort the install.
  userCancelled,
}

/// Confirm-or-cancel sheet shown **before** any "install as separate app"
/// (sibling-bundle) build. Explains in plain Korean which shared backends the
/// app touches and asks the user to acknowledge the risk of data overwrite.
class SiblingInstallSafetySheet {
  SiblingInstallSafetySheet._();

  static bool _sheetBusy = false;
  static final List<Completer<void>> _sheetWaitQueue = <Completer<void>>[];

  static Future<void> _acquireSheetSlot() async {
    if (!_sheetBusy) {
      _sheetBusy = true;
      return;
    }
    final Completer<void> c = Completer<void>();
    _sheetWaitQueue.add(c);
    await c.future;
    _sheetBusy = true;
  }

  static void _releaseSheetSlot() {
    _sheetBusy = false;
    if (_sheetWaitQueue.isNotEmpty) {
      _sheetWaitQueue.removeAt(0).complete();
    }
  }

  /// Probe + (if needed) show the sheet. Returns the user's decision.
  static Future<SiblingSafetyDecision> confirmIfNeeded({
    required BuildContext context,
    required String projectRoot,
  }) async {
    if (!context.mounted) return SiblingSafetyDecision.userCancelled;
    await _acquireSheetSlot();
    try {
      final BuildContext? dlg = DeleteFixNavigator.rootKey.currentContext;
      if (dlg == null || !dlg.mounted) {
        return SiblingSafetyDecision.userCancelled;
      }
      return await _confirmIfNeededImpl(
        dialogContext: dlg,
        projectRoot: projectRoot,
      );
    } finally {
      _releaseSheetSlot();
    }
  }

  static Future<SiblingSafetyDecision> _confirmIfNeededImpl({
    required BuildContext dialogContext,
    required String projectRoot,
  }) async {
    final SiblingInstallSafetyReport report =
        await SiblingInstallSafetyProbe.probe(projectRoot: projectRoot);
    if (!report.hasRisk) {
      return SiblingSafetyDecision.noRiskProceed;
    }
    final bool alreadyAcked = await SiblingInstallPrefs.isSafetyAcknowledged(
      projectRoot: projectRoot,
      riskFingerprint: report.fingerprint,
    );
    if (alreadyAcked) {
      return SiblingSafetyDecision.alreadyAcknowledgedProceed;
    }
    final BuildContext dlgCtx = dialogContext;
    if (!dlgCtx.mounted) return SiblingSafetyDecision.userCancelled;
    final bool? choice = await showDialog<bool>(
      context: dlgCtx,
      useRootNavigator: true,
      barrierDismissible: false,
      barrierColor: Colors.black54,
      builder: (BuildContext ctx) =>
          _SafetySheetDialog(report: report),
    );
    if (choice == true) {
      await SiblingInstallPrefs.acknowledgeSafety(
        projectRoot: projectRoot,
        riskFingerprint: report.fingerprint,
      );
      return SiblingSafetyDecision.userConfirmedProceed;
    }
    return SiblingSafetyDecision.userCancelled;
  }
}

class _SafetySheetDialog extends StatelessWidget {
  const _SafetySheetDialog({required this.report});
  final SiblingInstallSafetyReport report;

  @override
  Widget build(BuildContext context) {
    final Color accent = report.severity == SiblingInstallRiskSeverity.high
        ? Colors.red.shade700
        : Colors.orange.shade700;
    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      icon: Icon(Icons.warning_amber_rounded, color: accent, size: 36),
      title: const Text(
        '별도 앱 설치 — 데이터 덮어쓰기 위험',
        textAlign: TextAlign.center,
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Delete Fix는 「별도 앱」 모드에서 번들 id 만 바꿉니다 '
                '(예: `com.x.y` → `com.x.y` + **프로젝트별 자동 접미사**). '
                '아래 백엔드는 **그대로 공유**되기 때문에, 별도 앱의 첫 실행이 '
                '원본 앱의 데이터를 **덮어쓰거나 지울** 수 있어요.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  color: Colors.grey.shade900,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '감지된 공유 백엔드',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: accent,
                ),
              ),
              const SizedBox(height: 8),
              for (final SiblingInstallRiskFinding f in report.findings)
                _RiskTile(finding: f),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.blueGrey.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.blueGrey.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '안전하게 별도 앱을 쓰려면',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Colors.blueGrey.shade900,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '• Firebase: 별도 Firebase 프로젝트 + 별도 GoogleService-Info.plist '
                      '를 만든 뒤 빌드해야 데이터가 완전히 분리됩니다.\n'
                      '• App Group / iCloud: 엔타이틀먼트의 group/container id 를 '
                      '직접 별도 값으로 바꾸고 Apple Developer Portal 에 등록하세요.\n'
                      '• Keychain Sharing: 그룹 id 를 별도 값으로 바꾸세요.\n'
                      '• 단순 테스트라면, 별도 앱에서는 **이전 사용자로 로그인하지 마세요**.',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.4,
                        color: Colors.blueGrey.shade900,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '확인 후 다시 묻지 않습니다 (이 프로젝트의 이 위험 조합에 한해).',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.grey.shade700,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('취소 — 별도 앱 설치 안 함'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: accent),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('이해함 · 그래도 설치'),
        ),
      ],
    );
  }
}

class _RiskTile extends StatelessWidget {
  const _RiskTile({required this.finding});
  final SiblingInstallRiskFinding finding;

  Color _color() {
    switch (finding.severity) {
      case SiblingInstallRiskSeverity.high:
        return Colors.red.shade700;
      case SiblingInstallRiskSeverity.medium:
        return Colors.orange.shade700;
      case SiblingInstallRiskSeverity.low:
      case SiblingInstallRiskSeverity.none:
        return Colors.blueGrey.shade600;
    }
  }

  @override
  Widget build(BuildContext context) {
    final Color c = _color();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.06),
        border: Border.all(color: c.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(_kindIcon(finding.kind), size: 16, color: c),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  finding.koTitle,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: c,
                    fontSize: 13,
                  ),
                ),
              ),
              Text(
                finding.severity.name,
                style: TextStyle(
                  fontFamily: 'Menlo',
                  fontSize: 10,
                  color: Colors.grey.shade700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            finding.koExplanation,
            style: const TextStyle(fontSize: 12, height: 1.4),
          ),
          if (finding.identifiers.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              finding.identifiers.join(' · '),
              style: TextStyle(
                fontFamily: 'Menlo',
                fontSize: 10.5,
                color: Colors.grey.shade700,
              ),
            ),
          ],
          Text(
            '— ${finding.source}',
            style: TextStyle(
              fontSize: 10,
              color: Colors.grey.shade600,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ),
    );
  }

  IconData _kindIcon(SiblingInstallRiskKind k) {
    switch (k) {
      case SiblingInstallRiskKind.appGroups:
        return Icons.folder_shared_rounded;
      case SiblingInstallRiskKind.iCloud:
      case SiblingInstallRiskKind.iCloudKeyValue:
      case SiblingInstallRiskKind.cloudKit:
        return Icons.cloud_rounded;
      case SiblingInstallRiskKind.firebase:
        return Icons.local_fire_department_rounded;
      case SiblingInstallRiskKind.keychainSharing:
        return Icons.vpn_key_rounded;
    }
  }
}
