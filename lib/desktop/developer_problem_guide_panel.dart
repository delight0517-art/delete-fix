import 'package:flutter/material.dart';

import 'developer_problem_report.dart';

/// In-job drawer panel: auto-heal vs manual steps for signing / entitlement issues.
class DeveloperProblemGuidePanel extends StatelessWidget {
  const DeveloperProblemGuidePanel({super.key, required this.report});

  final DeveloperProblemReport report;

  @override
  Widget build(BuildContext context) {
    final Color accent = _accentFor(report.kind);
    final List<DeveloperProblemManualStep> laterSteps = report.steps
        .where(
          (DeveloperProblemManualStep s) =>
              s.kind == DeveloperProblemStepKind.optionalLater,
        )
        .toList();
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.06),
        border: Border(
          top: BorderSide(color: accent.withValues(alpha: 0.35)),
          bottom: BorderSide(color: accent.withValues(alpha: 0.35)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _Header(report: report, accent: accent),
          if (!report.isCodeBug)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: Row(
                children: <Widget>[
                  Icon(Icons.info_outline, size: 16, color: accent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '코드 버그가 아니라 Apple 서명·권한 설정 문제예요',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: accent.withValues(alpha: 0.9),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (report.autoHealSteps.isNotEmpty)
            _Section(
              title: 'Delete Fix가 자동으로 한 일',
              icon: Icons.healing_outlined,
              color: Colors.green.shade700,
              steps: report.autoHealSteps,
            ),
          if (report.manualSteps.isNotEmpty)
            _Section(
              title: '개발자가 직접 해야 할 일',
              icon: Icons.person_outline,
              color: Colors.deepOrange.shade800,
              steps: report.manualSteps,
            ),
          if (laterSteps.isNotEmpty)
            _Section(
              title: '나중에 (기능 다시 켜기)',
              icon: Icons.schedule,
              color: Colors.blueGrey.shade700,
              steps: laterSteps,
            ),
          if (report.noteAfterKo != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Text(
                report.noteAfterKo!,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: Colors.grey.shade800,
                ),
              ),
            ),
        ],
      ),
    );
  }

  static Color _accentFor(DeveloperProblemKind kind) {
    return switch (kind) {
      DeveloperProblemKind.xcodeNoAccount => Colors.indigo,
      DeveloperProblemKind.profileCertificateMismatch => Colors.indigo,
      DeveloperProblemKind.entitlementAlarmKit => Colors.deepPurple,
      DeveloperProblemKind.entitlementPla => Colors.orange,
      DeveloperProblemKind.entitlementPortal => Colors.brown,
      DeveloperProblemKind.entitlementAppGroups => Colors.teal,
      DeveloperProblemKind.signingGeneral => Colors.blueGrey,
      DeveloperProblemKind.buildSucceededInstallFailed => Colors.cyan,
      DeveloperProblemKind.unknown => Colors.grey,
    };
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.report, required this.accent});

  final DeveloperProblemReport report;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        border: Border(
          bottom: BorderSide(color: accent.withValues(alpha: 0.2)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '문제 안내',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: accent.withValues(alpha: 0.85),
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            report.headlineKo,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: accent.withValues(alpha: 0.95),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            report.summaryKo,
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              color: Colors.grey.shade900,
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.icon,
    required this.color,
    required this.steps,
  });

  final String title;
  final IconData icon;
  final Color color;
  final List<DeveloperProblemManualStep> steps;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final DeveloperProblemManualStep step in steps)
            _StepTile(step: step, color: color),
        ],
      ),
    );
  }
}

class _StepTile extends StatelessWidget {
  const _StepTile({required this.step, required this.color});

  final DeveloperProblemManualStep step;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            step.kind == DeveloperProblemStepKind.autoHealed
                ? Icons.check_circle_outline
                : Icons.arrow_forward_ios_rounded,
            size: 14,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  step.titleKo,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  step.bodyKo,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: Colors.grey.shade800,
                  ),
                ),
                if (step.actionLabel != null && step.actionRun != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: TextButton(
                      onPressed: () => step.actionRun!(),
                      child: Text(step.actionLabel!),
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
