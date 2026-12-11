import 'dart:async';

/// What the developer must do vs what Delete Fix already handled.
enum DeveloperProblemKind {
  xcodeNoAccount,
  profileCertificateMismatch,
  entitlementAlarmKit,
  entitlementPla,
  entitlementPortal,
  entitlementAppGroups,
  signingGeneral,
  buildSucceededInstallFailed,
  unknown,
}

enum DeveloperProblemStepKind { autoHealed, mustDo, optionalLater }

class DeveloperProblemManualStep {
  const DeveloperProblemManualStep({
    required this.kind,
    required this.titleKo,
    required this.bodyKo,
    this.actionLabel,
    this.actionTag,
    this.actionRun,
  });

  final DeveloperProblemStepKind kind;
  final String titleKo;
  final String bodyKo;
  final String? actionLabel;
  final String? actionTag;
  final Future<void> Function()? actionRun;
}

/// Structured problem report for the in-app guidance panel.
class DeveloperProblemReport {
  const DeveloperProblemReport({
    required this.kind,
    required this.headlineKo,
    required this.summaryKo,
    required this.isCodeBug,
    required this.steps,
    this.noteAfterKo,
  });

  final DeveloperProblemKind kind;
  final String headlineKo;
  final String summaryKo;
  final bool isCodeBug;
  final List<DeveloperProblemManualStep> steps;
  final String? noteAfterKo;

  List<DeveloperProblemManualStep> get autoHealSteps => steps
      .where(
        (DeveloperProblemManualStep s) =>
            s.kind == DeveloperProblemStepKind.autoHealed,
      )
      .toList();

  List<DeveloperProblemManualStep> get manualSteps => steps
      .where(
        (DeveloperProblemManualStep s) =>
            s.kind == DeveloperProblemStepKind.mustDo,
      )
      .toList();
}
