import '../desktop/failure_patterns.dart';
import '../desktop/jobs.dart';

/// Best-effort project root from a job log line `(cwd: ...)`.
String? inferProjectRootFromJob(Job job) =>
    inferProjectRootFromJobLogLines(job.log);
