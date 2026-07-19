/// Lifecycle state of a [SyncJob] inside the queue.
enum SyncJobStatus {
  /// Waiting to be processed for the first time.
  pending,

  /// Currently being executed by the [SyncManager].
  processing,

  /// Failed at least once; queued for another attempt.
  retrying,

  /// Successfully delivered to the server.
  completed,

  /// Exhausted all retries (or hit a non-retryable failure reason).
  failed,

  /// Suspended by `OfflineSync.pauseJob(id)`. Won't be picked up by the
  /// sync loop until `OfflineSync.resumeJob(id)` is called.
  paused,

  /// Server reported a conflict; awaits resolution.
  conflict,

  /// Explicitly cancelled by the application. Kept in the queue for
  /// auditability but never executed.
  cancelled;

  bool get isTerminal =>
      this == completed || this == failed || this == cancelled;

  /// Whether the sync loop will pick this job up on its next pass.
  /// `conflict` and `paused` jobs are NOT active — they wait for the
  /// application to resolve / resume them.
  bool get isActive => this == pending || this == retrying;

  static SyncJobStatus fromName(String value) {
    // Backwards-compat: older persisted queues may still hold `success`.
    if (value == 'success') return SyncJobStatus.completed;
    return SyncJobStatus.values.firstWhere(
      (s) => s.name == value,
      orElse: () => throw ArgumentError('Unknown SyncJobStatus: $value'),
    );
  }
}
