import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

import '../core/theme.dart';
import 'engine_service.dart';

enum LogLevel { info, success, warning, error }

class LogEntry {
  LogEntry({
    required this.timestamp,
    required this.message,
    required this.level,
    this.jobId,
    this.isConnectivity = false,
  });

  final DateTime timestamp;
  final String message;
  final LogLevel level;
  final String? jobId;
  final bool isConnectivity;

  Color get color => switch (level) {
        LogLevel.info => Colors.blueGrey,
        LogLevel.success => StatusPalette.success,
        LogLevel.warning => StatusPalette.pending,
        LogLevel.error => StatusPalette.failed,
      };
}

/// Session-scoped observability: the activity log (ring buffer), the last
/// response per job (from `JobSucceeded.response`), and per-job retry
/// history — everything the Queue Inspector's expanded view shows.
class EventLogState {
  const EventLogState({
    this.entries = const [],
    this.responses = const {},
  });

  final List<LogEntry> entries;

  /// jobId → last completing response (session only, not persisted).
  final Map<String, SyncResponse> responses;

  List<LogEntry> historyFor(String jobId) =>
      entries.where((e) => e.jobId == jobId).toList();
}

final eventLogProvider =
    NotifierProvider<EventLogNotifier, EventLogState>(EventLogNotifier.new);

class EventLogNotifier extends Notifier<EventLogState> {
  static const _max = 500;
  StreamSubscription<SyncEvent>? _events;
  StreamSubscription<bool>? _connectivity;

  // Held on the notifier (which survives build() re-runs) so the log
  // persists across engine rebuilds from the Settings screen.
  EventLogState _log = const EventLogState();

  @override
  EventLogState build() {
    final bundle = ref.watch(engineServiceProvider).valueOrNull;
    _events?.cancel();
    _connectivity?.cancel();
    if (bundle != null) {
      _events = bundle.engine.events.listen(_onEvent);
      _connectivity = bundle.engine.connectivity.changes.listen((online) {
        _append(LogEntry(
          timestamp: DateTime.now(),
          message: online ? 'Internet connected' : 'Internet lost',
          level: online ? LogLevel.success : LogLevel.warning,
          isConnectivity: true,
        ));
      });
    }
    ref.onDispose(() {
      _events?.cancel();
      _connectivity?.cancel();
    });
    return _log;
  }

  void clear() => state = _log = const EventLogState();

  void _append(LogEntry e, {SyncResponse? response, String? responseJobId}) {
    final entries = [e, ..._log.entries];
    if (entries.length > _max) entries.removeRange(_max, entries.length);
    var responses = _log.responses;
    if (response != null && responseJobId != null) {
      responses = {...responses, responseJobId: response};
    }
    state = _log = EventLogState(entries: entries, responses: responses);
  }

  void _onEvent(SyncEvent event) {
    final now = DateTime.now();
    String label(SyncJob j) => '${j.method.wireName} ${j.endpoint}';

    switch (event) {
      case JobQueued(:final job):
        _append(LogEntry(
            timestamp: now,
            message: 'Queued ${label(job)}',
            level: LogLevel.info,
            jobId: job.id));
      case JobProcessing(:final job):
        _append(LogEntry(
            timestamp: now,
            message: job.retryCount > 0
                ? 'Attempt ${job.retryCount + 1} — ${label(job)} '
                    '(last: ${job.failureReason?.name ?? 'n/a'})'
                : 'Sending ${label(job)}',
            level: LogLevel.info,
            jobId: job.id));
      case JobSucceeded(:final job, :final response):
        _append(
          LogEntry(
              timestamp: now,
              message:
                  '${label(job)} completed (HTTP ${response.statusCode ?? '—'})',
              level: LogLevel.success,
              jobId: job.id),
          response: response,
          responseJobId: job.id,
        );
      case JobFailed(:final job, :final willRetry, :final error):
        _append(LogEntry(
            timestamp: now,
            message: willRetry
                ? '${label(job)} failed (${job.failureReason?.name}) — will retry: $error'
                : 'Marked failed: ${label(job)} | reason: '
                    '${job.failureReason?.name ?? 'unknown'} | $error',
            level: willRetry ? LogLevel.warning : LogLevel.error,
            jobId: job.id));
      case ConflictDetected(:final job):
        _append(LogEntry(
            timestamp: now,
            message: 'Conflict detected on ${label(job)}',
            level: LogLevel.warning,
            jobId: job.id));
      case SyncStarted(:final pendingCount):
        _append(LogEntry(
            timestamp: now,
            message: 'Sync started ($pendingCount queued)',
            level: LogLevel.info));
      case SyncCompleted(:final succeeded, :final failed):
        _append(LogEntry(
            timestamp: now,
            message: failed == 0
                ? 'Synchronization complete — queue empty'
                : 'Sync finished (ok=$succeeded, failed=$failed)',
            level: failed == 0 ? LogLevel.success : LogLevel.warning));
      case FailedJobsRequeued(:final count):
        _append(LogEntry(
            timestamp: now,
            message: 'Recoverable failures re-armed: $count job(s) → pending, '
                'retry counter reset',
            level: LogLevel.info));
      case JobPaused(:final job):
        _append(LogEntry(
            timestamp: now,
            message: 'Paused ${label(job)}',
            level: LogLevel.info,
            jobId: job.id));
      case JobResumed(:final job):
        _append(LogEntry(
            timestamp: now,
            message: 'Resumed ${label(job)}',
            level: LogLevel.info,
            jobId: job.id));
      case JobCancelled(:final job):
        _append(LogEntry(
            timestamp: now,
            message: 'Cancelled ${label(job)}',
            level: LogLevel.warning,
            jobId: job.id));
      case SyncPaused():
        _append(LogEntry(
            timestamp: now, message: 'Sync paused', level: LogLevel.info));
      case SyncResumed():
        _append(LogEntry(
            timestamp: now, message: 'Sync resumed', level: LogLevel.info));
      case ConnectivityRestored():
      case ConnectivityLost():
        break; // logged via the connectivity stream with isConnectivity flag
    }
  }
}
