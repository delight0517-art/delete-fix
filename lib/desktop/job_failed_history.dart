import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'job_retry.dart';

@immutable
class JobFailedHistoryEntry {
  const JobFailedHistoryEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.failedAt,
    required this.retrySpec,
  });

  final String id;
  final String title;
  final String subtitle;
  final DateTime failedAt;
  final JobRetrySpec retrySpec;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'title': title,
    'subtitle': subtitle,
    'failedAt': failedAt.toIso8601String(),
    'retrySpec': retrySpec.toJson(),
  };

  static JobFailedHistoryEntry? fromJson(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final Object? rawId = value['id'];
    final Object? rawTitle = value['title'];
    final Object? rawSubtitle = value['subtitle'];
    final Object? rawFailedAt = value['failedAt'];
    if (rawId is! String ||
        rawTitle is! String ||
        rawSubtitle is! String ||
        rawFailedAt is! String) {
      return null;
    }
    final String id = rawId;
    final String title = rawTitle;
    final String subtitle = rawSubtitle;
    final DateTime? failedAt = DateTime.tryParse(rawFailedAt);
    final JobRetrySpec? retrySpec = JobRetrySpec.fromJson(value['retrySpec']);
    if (failedAt == null || retrySpec == null) return null;
    return JobFailedHistoryEntry(
      id: id,
      title: title,
      subtitle: subtitle,
      failedAt: failedAt,
      retrySpec: retrySpec,
    );
  }
}

class JobFailedHistoryStore {
  JobFailedHistoryStore({File? file}) : _file = file ?? _defaultFile();

  static const int maxEntries = 20;
  static final JobFailedHistoryStore instance = JobFailedHistoryStore();

  final File _file;
  Future<void> _writes = Future<void>.value();

  static File _defaultFile() {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return File(
      '$home/Library/Application Support/Delete Fix/retryable_failed_jobs.json',
    );
  }

  Future<List<JobFailedHistoryEntry>> load() async {
    try {
      if (!await _file.exists()) return const <JobFailedHistoryEntry>[];
      final Object? decoded = jsonDecode(await _file.readAsString());
      if (decoded is! Map<String, dynamic> || decoded['schema'] != 1) {
        return const <JobFailedHistoryEntry>[];
      }
      final Object? rawEntries = decoded['entries'];
      if (rawEntries is! List<dynamic>) return const <JobFailedHistoryEntry>[];
      return rawEntries
          .map(JobFailedHistoryEntry.fromJson)
          .whereType<JobFailedHistoryEntry>()
          .take(maxEntries)
          .toList();
    } catch (error, stack) {
      debugPrint('JobFailedHistoryStore.load: $error\n$stack');
      return const <JobFailedHistoryEntry>[];
    }
  }

  Future<void> record({
    required String id,
    required String title,
    required String subtitle,
    required DateTime failedAt,
    required JobRetrySpec retrySpec,
  }) => _serialize(() async {
    final List<JobFailedHistoryEntry> entries =
        List<JobFailedHistoryEntry>.from(await load());
    entries.removeWhere((JobFailedHistoryEntry entry) => entry.id == id);
    entries.insert(
      0,
      JobFailedHistoryEntry(
        id: id,
        title: title,
        subtitle: subtitle,
        failedAt: failedAt,
        retrySpec: retrySpec,
      ),
    );
    await _save(entries.take(maxEntries).toList(growable: false));
  });

  Future<void> removeMany(Iterable<String> ids) => _serialize(() async {
    final Set<String> removed = ids.toSet();
    final List<JobFailedHistoryEntry> entries =
        List<JobFailedHistoryEntry>.from(await load());
    entries.removeWhere(
      (JobFailedHistoryEntry entry) => removed.contains(entry.id),
    );
    await _save(entries);
  });

  Future<void> _save(List<JobFailedHistoryEntry> entries) async {
    try {
      await _file.parent.create(recursive: true);
      final File temp = File('${_file.path}.tmp');
      await temp.writeAsString(
        const JsonEncoder.withIndent('  ').convert(<String, Object?>{
          'schema': 1,
          'entries': entries
              .map((JobFailedHistoryEntry e) => e.toJson())
              .toList(),
        }),
        flush: true,
      );
      await temp.rename(_file.path);
    } catch (error, stack) {
      debugPrint('JobFailedHistoryStore.save: $error\n$stack');
    }
  }

  Future<void> _serialize(Future<void> Function() action) {
    final Future<void> current = _writes.then((_) => action());
    _writes = current.catchError((Object error, StackTrace stack) {
      debugPrint('JobFailedHistoryStore.write: $error\n$stack');
    });
    return current;
  }
}
