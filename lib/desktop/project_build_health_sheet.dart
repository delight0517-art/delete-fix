import 'package:flutter/material.dart';

import 'project_build_health.dart';

/// Full-project build health scan (Mac / iPhone / Android share [ProjectStore]).
class ProjectBuildHealthSheet extends StatefulWidget {
  const ProjectBuildHealthSheet({super.key});

  static Future<void> show(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (BuildContext ctx) => const ProjectBuildHealthSheet(),
    );
  }

  @override
  State<ProjectBuildHealthSheet> createState() =>
      _ProjectBuildHealthSheetState();
}

class _ProjectBuildHealthSheetState extends State<ProjectBuildHealthSheet> {
  bool _running = false;
  ProjectBuildHealthReport? _report;
  final List<String> _log = <String>[];

  Future<void> _run({required bool applyFixes}) async {
    setState(() {
      _running = true;
      _report = null;
      _log.clear();
    });
    try {
      final ProjectBuildHealthReport r = await ProjectBuildHealth.scanAll(
        applyFixes: applyFixes,
        log: (String line) {
          if (!mounted) return;
          setState(() => _log.add(line));
        },
      );
      if (!mounted) return;
      setState(() => _report = r);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final double h = MediaQuery.sizeOf(context).height * 0.78;
    return SafeArea(
      child: SizedBox(
        height: h,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                '프로젝트 빌드 점검·자동 수리',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                '내 프로젝트 폴더에 등록된 Flutter·Xcode 프로젝트를 한 번에 봅니다.\n'
                'Android JVM 정렬은 자동 패치, VPN/Network Extension·Team 서명은 안내만.',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.grey.shade700,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  FilledButton.icon(
                    onPressed: _running
                        ? null
                        : () => _run(applyFixes: true),
                    icon: _running
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.healing_rounded, size: 18),
                    label: const Text('점검 + 자동 수리'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _running
                        ? null
                        : () => _run(applyFixes: false),
                    icon: const Icon(Icons.search_rounded, size: 18),
                    label: const Text('점검만'),
                  ),
                ],
              ),
              if (_report != null) ...<Widget>[
                const SizedBox(height: 10),
                _SummaryBanner(report: _report!),
              ],
              const SizedBox(height: 8),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: ListView(
                    padding: const EdgeInsets.all(10),
                    children: <Widget>[
                      if (_report != null && _report!.findings.isEmpty)
                        const Text(
                          '▌ 자동 수리가 필요한 패턴이 없어요.\n'
                          '▌ VPN 프로젝트는 Xcode Team·유료 Developer Program을 확인하세요.',
                          style: TextStyle(fontSize: 12, height: 1.4),
                        ),
                      for (final ProjectBuildHealthFinding f
                          in _report?.findings ?? const <ProjectBuildHealthFinding>[])
                        _FindingTile(finding: f),
                      for (final String line in _log)
                        Text(
                          line,
                          style: const TextStyle(
                            fontFamily: 'Menlo',
                            fontSize: 11,
                            height: 1.35,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryBanner extends StatelessWidget {
  const _SummaryBanner({required this.report});
  final ProjectBuildHealthReport report;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.teal.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.teal.shade200),
      ),
      child: Text(
        '${report.projectsScanned}개 스캔 · 이슈 ${report.findings.length} · '
        '자동 수리 ${report.fixedCount} · 수동 ${report.needsManualCount}',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: Colors.teal.shade900,
        ),
      ),
    );
  }
}

class _FindingTile extends StatelessWidget {
  const _FindingTile({required this.finding});
  final ProjectBuildHealthFinding finding;

  @override
  Widget build(BuildContext context) {
    final Color border = finding.fixed
        ? Colors.green.shade300
        : finding.autoFixable
            ? Colors.orange.shade300
            : Colors.red.shade200;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            finding.projectLabel,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
          ),
          Text(
            finding.koTitle,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          Text(
            finding.koDetail,
            style: TextStyle(fontSize: 11, color: Colors.grey.shade800),
          ),
          if (finding.fixed)
            Text(
              '✓ 자동 수리됨',
              style: TextStyle(
                fontSize: 11,
                color: Colors.green.shade800,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }
}
