import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../l10n/delete_fix_strings.dart';

/// Consumes Space Steward's local handoff at
/// ~/Library/Application Support/Delete Fix/StorageHandoff/latest.json.
class StorageReportHandoff {
  const StorageReportHandoff({
    required this.generatedAt,
    required this.sourceApp,
    required this.totalBytes,
    required this.freeBytes,
    required this.findings,
    this.evidenceRef,
  });

  final DateTime generatedAt;
  final String sourceApp;
  final int totalBytes;
  final int freeBytes;
  final List<StorageReportFinding> findings;
  final String? evidenceRef;

  static StorageReportHandoff fromJson(Object? value) {
    if (value is! Map<String, dynamic> || value['schemaVersion'] != 1) {
      throw const FormatException('Unsupported storage report.');
    }
    final Object? rawVolume = value['volume'];
    if (rawVolume is! Map<String, dynamic>) {
      throw const FormatException('Storage volume is missing.');
    }
    final int? totalBytes = rawVolume['totalBytes'] as int?;
    final int? freeBytes = rawVolume['freeBytes'] as int?;
    final DateTime? generatedAt = DateTime.tryParse(
      value['generatedAt'] as String? ?? '',
    );
    if (totalBytes == null ||
        freeBytes == null ||
        totalBytes <= 0 ||
        freeBytes < 0 ||
        freeBytes > totalBytes ||
        generatedAt == null) {
      throw const FormatException('Storage report fields are invalid.');
    }

    final Object? rawFindings = value['findings'];
    final List<StorageReportFinding> findings = rawFindings is List
        ? rawFindings
              .whereType<Map<String, dynamic>>()
              .take(20)
              .map(StorageReportFinding.fromJson)
              .where((StorageReportFinding finding) => finding.title.isNotEmpty)
              .toList(growable: false)
        : const <StorageReportFinding>[];
    final Object? rawSource = value['sourceApp'];
    if (rawSource is! String || rawSource != 'Space Steward') {
      throw const FormatException('Unexpected report source.');
    }
    return StorageReportHandoff(
      generatedAt: generatedAt,
      sourceApp: rawSource,
      totalBytes: totalBytes,
      freeBytes: freeBytes,
      findings: findings,
      evidenceRef: _bounded(value['evidenceRef'] as String?, 500),
    );
  }
}

class StorageReportFinding {
  const StorageReportFinding({
    required this.severity,
    required this.title,
    required this.detail,
    required this.nextAction,
  });

  final String severity;
  final String title;
  final String detail;
  final String nextAction;

  static StorageReportFinding fromJson(Map<String, dynamic> value) =>
      StorageReportFinding(
        severity: switch (value['severity']) {
          'critical' => 'critical',
          'warning' => 'warning',
          _ => 'info',
        },
        title: _bounded(value['title'] as String?, 160),
        detail: _bounded(value['detail'] as String?, 1200),
        nextAction: _bounded(value['nextAction'] as String?, 400),
      );
}

String _bounded(String? value, int maxLength) {
  final String text = value?.trim() ?? '';
  return text.length <= maxLength ? text : text.substring(0, maxLength);
}

class StorageReportHandoffAction extends StatefulWidget {
  const StorageReportHandoffAction({super.key});

  @override
  State<StorageReportHandoffAction> createState() =>
      _StorageReportHandoffActionState();
}

class _StorageReportHandoffActionState
    extends State<StorageReportHandoffAction> {
  late final Directory? _directory;
  StreamSubscription<FileSystemEvent>? _watch;
  StorageReportHandoff? _report;
  bool _invalidReport = false;

  File get _latestFile => File('${_directory!.path}/latest.json');

  @override
  void initState() {
    super.initState();
    final String home = Platform.environment['HOME'] ?? '';
    _directory = home.isEmpty
        ? null
        : Directory(
            '$home/Library/Application Support/Delete Fix/StorageHandoff',
          );
    unawaited(_startWatching());
  }

  Future<void> _startWatching() async {
    final Directory? directory = _directory;
    if (directory == null) {
      _invalidReport = true;
      if (mounted) setState(() {});
      return;
    }
    try {
      await directory.create(recursive: true);
      await _refresh();
      _watch = directory.watch().listen(
        (_) => unawaited(_refresh()),
        onError: (_) {
          _invalidReport = true;
          if (mounted) setState(() {});
        },
      );
    } on FileSystemException {
      _invalidReport = true;
      if (mounted) setState(() {});
    }
  }

  Future<void> _refresh() async {
    try {
      final File file = _latestFile;
      final FileSystemEntityType type = await FileSystemEntity.type(
        file.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.notFound) {
        _report = null;
        _invalidReport = false;
      } else {
        if (type != FileSystemEntityType.file) {
          throw const FormatException('Storage report is not a regular file.');
        }
        if (await file.length() > 32 * 1024) {
          throw const FormatException('Storage report is too large.');
        }
        final Object? decoded = jsonDecode(await file.readAsString());
        _report = StorageReportHandoff.fromJson(decoded);
        _invalidReport = false;
      }
    } on FileSystemException {
      _invalidReport = true;
    } on FormatException {
      _report = null;
      _invalidReport = true;
    } catch (_) {
      _report = null;
      _invalidReport = true;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    unawaited(_watch?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final DeleteFixStrings strings = DeleteFixStrings.current();
    return IconButton(
      tooltip: _report == null
          ? strings.storageReportInbox
          : strings.storageReportReceived,
      onPressed: () => _showReport(context, strings),
      icon: Badge(
        isLabelVisible: _report != null,
        child: const Icon(Icons.storage_rounded),
      ),
    );
  }

  Future<void> _showReport(
    BuildContext context,
    DeleteFixStrings strings,
  ) async {
    final StorageReportHandoff? report = _report;
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(strings.storageReportTitle),
        content: SizedBox(
          width: 460,
          child: report == null
              ? Text(
                  _invalidReport
                      ? strings.storageReportUnreadable
                      : strings.storageReportEmpty,
                )
              : SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        strings.storageReportUpdated(
                          report.sourceApp,
                          report.generatedAt.toLocal().toString(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        strings.storageReportVolume(
                          _formatGiB(report.freeBytes),
                          _formatGiB(report.totalBytes),
                        ),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 12),
                      if (report.findings.isEmpty)
                        Text(strings.storageReportNoFindings),
                      for (final StorageReportFinding finding
                          in report.findings)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Icon(
                                    finding.severity == 'critical'
                                        ? Icons.error_rounded
                                        : finding.severity == 'warning'
                                        ? Icons.warning_rounded
                                        : Icons.info_outline_rounded,
                                    size: 18,
                                    color: finding.severity == 'critical'
                                        ? Colors.red.shade700
                                        : finding.severity == 'warning'
                                        ? Colors.orange.shade800
                                        : Colors.blueGrey.shade600,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    strings.storageReportSeverity(
                                      finding.severity,
                                    ),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                              Text(finding.title),
                              if (finding.detail.isNotEmpty)
                                Text(finding.detail),
                              if (finding.nextAction.isNotEmpty)
                                Text(
                                  strings.storageReportNextAction(
                                    finding.nextAction,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      if (report.evidenceRef?.isNotEmpty ?? false) ...<Widget>[
                        const Divider(),
                        SelectableText(report.evidenceRef!),
                      ],
                    ],
                  ),
                ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(strings.storageReportClose),
          ),
        ],
      ),
    );
  }

  String _formatGiB(int bytes) =>
      (bytes / (1024 * 1024 * 1024)).toStringAsFixed(1);
}
