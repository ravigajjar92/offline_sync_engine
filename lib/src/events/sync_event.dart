import 'package:meta/meta.dart';

import '../models/sync_job.dart';
import '../models/sync_response.dart';

/// Sealed hierarchy of events emitted by `OfflineSync.events`.
///
/// Use a switch / pattern match for exhaustive handling:
/// ```dart
/// OfflineSync.events.listen((event) => switch (event) {
///   JobSucceeded(:final job) => ...,
///   JobFailed(:final job, :final error) => ...,
///   _ => null,
/// });
/// ```
@immutable
sealed class SyncEvent {
  final DateTime timestamp;
  SyncEvent() : timestamp = DateTime.now();

  @override
  String toString() => '$runtimeType@${timestamp.toIso8601String()}';
}

final class SyncStarted extends SyncEvent {
  final int pendingCount;
  SyncStarted(this.pendingCount);
}

final class SyncCompleted extends SyncEvent {
  final int processed;
  final int succeeded;
  final int failed;
  SyncCompleted({
    required this.processed,
    required this.succeeded,
    required this.failed,
  });
}

final class SyncPaused extends SyncEvent {}

final class SyncResumed extends SyncEvent {}

final class JobQueued extends SyncEvent {
  final SyncJob job;
  JobQueued(this.job);
}

final class JobProcessing extends SyncEvent {
  final SyncJob job;
  JobProcessing(this.job);
}

final class JobSucceeded extends SyncEvent {
  final SyncJob job;

  /// The transport response that completed the job. Gives apps access to
  /// server-assigned data (ids, upload URLs, …) without a follow-up read —
  /// essential for chaining dependent jobs (e.g. upload image → create
  /// record referencing the returned URL).
  final SyncResponse response;

  JobSucceeded(this.job, this.response);
}

final class JobFailed extends SyncEvent {
  final SyncJob job;
  final Object error;
  final bool willRetry;
  JobFailed(this.job, this.error, {this.willRetry = false});
}

final class ConflictDetected extends SyncEvent {
  final SyncJob job;
  final Map<String, dynamic>? serverState;
  ConflictDetected(this.job, this.serverState);
}

final class ConnectivityRestored extends SyncEvent {}

final class ConnectivityLost extends SyncEvent {}

/// Emitted when `retryFailed(...)` re-arms one or more failed jobs.
/// Useful for activity-log surfaces ("Recoverable failure detected — moved 5
/// jobs back to pending").
final class FailedJobsRequeued extends SyncEvent {
  final int count;
  FailedJobsRequeued(this.count);
}

/// A job whose status was changed to [SyncJobStatus.paused] /
/// [SyncJobStatus.cancelled] via the per-job APIs.
final class JobPaused extends SyncEvent {
  final SyncJob job;
  JobPaused(this.job);
}

final class JobResumed extends SyncEvent {
  final SyncJob job;
  JobResumed(this.job);
}

final class JobCancelled extends SyncEvent {
  final SyncJob job;
  JobCancelled(this.job);
}
