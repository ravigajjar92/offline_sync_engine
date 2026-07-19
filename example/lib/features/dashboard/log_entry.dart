import 'package:flutter/material.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

import '../../core/theme.dart';

enum LogLevel { info, success, warning, error }

class LogEntry {
  LogEntry({
    required this.timestamp,
    required this.message,
    required this.level,
  });

  final DateTime timestamp;
  final String message;
  final LogLevel level;

  Color get color => switch (level) {
        LogLevel.info => Colors.blueGrey,
        LogLevel.success => StatusPalette.success,
        LogLevel.warning => StatusPalette.pending,
        LogLevel.error => StatusPalette.failed,
      };

  factory LogEntry.connectivity({required bool online}) => LogEntry(
        timestamp: DateTime.now(),
        message: online ? 'Internet connected' : 'Internet disconnected',
        level: online ? LogLevel.success : LogLevel.warning,
      );

  static String _reasonLabel(FailureReason? r) =>
      r == null ? 'unknown' : r.name;

  static LogEntry? fromEvent(SyncEvent event) {
    final now = DateTime.now();
    return switch (event) {
      JobQueued(:final job) => LogEntry(
          timestamp: now,
          message: 'Queued ${job.method.wireName} ${job.endpoint}',
          level: LogLevel.info,
        ),
      JobProcessing(:final job) => LogEntry(
          timestamp: now,
          message: job.retryCount > 0
              ? 'Retry ${job.retryCount} — sending ${job.method.wireName} '
                  '${job.endpoint} (last: ${_reasonLabel(job.failureReason)})'
              : 'Sending ${job.method.wireName} ${job.endpoint}',
          level: LogLevel.info,
        ),
      JobSucceeded(:final job) => LogEntry(
          timestamp: now,
          message: '${job.method.wireName} ${job.endpoint} succeeded',
          level: LogLevel.success,
        ),
      JobFailed(:final job, :final willRetry, :final error) => LogEntry(
          timestamp: now,
          message: willRetry
              ? '${job.method.wireName} ${job.endpoint} failed '
                  '(${_reasonLabel(job.failureReason)}) — will retry: $error'
              : 'Marked failed: ${job.method.wireName} ${job.endpoint} | '
                  'Reason: ${_reasonLabel(job.failureReason)} | $error',
          level: willRetry ? LogLevel.warning : LogLevel.error,
        ),
      ConflictDetected(:final job) => LogEntry(
          timestamp: now,
          message: 'Conflict on ${job.method.wireName} ${job.endpoint}',
          level: LogLevel.warning,
        ),
      ConnectivityRestored() => null,
      ConnectivityLost() => null,
      SyncStarted(:final pendingCount) => LogEntry(
          timestamp: now,
          message: 'Sync started ($pendingCount pending)',
          level: LogLevel.info,
        ),
      SyncCompleted(:final succeeded, :final failed) => LogEntry(
          timestamp: now,
          message: failed == 0
              ? 'Sync complete — queue empty'
              : 'Sync complete (ok=$succeeded, fail=$failed)',
          level: failed == 0 ? LogLevel.success : LogLevel.warning,
        ),
      SyncPaused() => LogEntry(
          timestamp: now,
          message: 'Sync paused',
          level: LogLevel.info,
        ),
      SyncResumed() => LogEntry(
          timestamp: now,
          message: 'Sync resumed',
          level: LogLevel.info,
        ),
      FailedJobsRequeued(:final count) => LogEntry(
          timestamp: now,
          message:
              'Recoverable failure detected — moved $count job(s) failed → pending, retry counter reset',
          level: LogLevel.info,
        ),
      JobPaused(:final job) => LogEntry(
          timestamp: now,
          message: 'Job paused: ${job.method.wireName} ${job.endpoint}',
          level: LogLevel.info,
        ),
      JobResumed(:final job) => LogEntry(
          timestamp: now,
          message: 'Job resumed: ${job.method.wireName} ${job.endpoint}',
          level: LogLevel.info,
        ),
      JobCancelled(:final job) => LogEntry(
          timestamp: now,
          message: 'Job cancelled: ${job.method.wireName} ${job.endpoint}',
          level: LogLevel.warning,
        ),
    };
  }
}
