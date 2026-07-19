import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

import '../features/dashboard/log_entry.dart';
import '../toggleable_api_client.dart';

/// Set by `main()` once the engine has been initialized. Riverpod providers
/// pull these injected singletons rather than calling the static facade so
/// tests can override them.
class EngineHandles {
  EngineHandles({
    required this.api,
    required this.engine,
  });

  final ToggleableApiClient api;
  final OfflineSyncEngine engine;
}

/// Overridden in `main()` via `ProviderScope(overrides: [...])`.
final engineHandlesProvider = Provider<EngineHandles>((ref) {
  throw UnimplementedError(
    'engineHandlesProvider must be overridden in ProviderScope.',
  );
});

final offlineSyncEngineProvider = Provider<OfflineSyncEngine>(
  (ref) => ref.watch(engineHandlesProvider).engine,
);

final toggleableApiClientProvider = Provider<ToggleableApiClient>(
  (ref) => ref.watch(engineHandlesProvider).api,
);

/// Live online/offline state, derived from `ConnectivityMonitor.changes`.
final connectivityProvider = StreamProvider<bool>((ref) async* {
  final engine = ref.watch(offlineSyncEngineProvider);
  // Emit the current state first so the UI doesn't flicker through "unknown".
  yield await engine.connectivity.isOnline();
  yield* engine.connectivity.changes;
});

/// Live event stream from the engine. Multicast via a `StreamProvider`.
final syncEventsProvider = StreamProvider<SyncEvent>(
  (ref) => ref.watch(offlineSyncEngineProvider).events,
);

/// All jobs currently in the queue, refreshed on every `SyncEvent`.
final queueProvider = StreamProvider<List<SyncJob>>((ref) async* {
  final engine = ref.watch(offlineSyncEngineProvider);
  yield await engine.allJobs();
  await for (final _ in engine.events) {
    yield await engine.allJobs();
  }
});

/// Roll-up counters used by the dashboard's stat cards.
class SyncStatistics {
  const SyncStatistics({
    required this.pending,
    required this.processing,
    required this.success,
    required this.failed,
    required this.conflict,
    required this.paused,
    required this.cancelled,
    required this.totalRetries,
    required this.lastSync,
    required this.recoverableFailures,
    required this.permanentFailures,
  });

  final int pending;
  final int processing;
  final int success;
  final int failed;
  final int conflict;
  final int paused;
  final int cancelled;
  final int totalRetries;
  final DateTime? lastSync;

  /// Failed jobs whose `failureReason` is auto-retryable
  /// (the engine will rearm them on connectivity restoration).
  final int recoverableFailures;

  /// Failed jobs that require user intervention (validation, unauthorized,
  /// forbidden, etc.).
  final int permanentFailures;

  int get queueSize => pending + processing + failed + conflict + paused;

  int get total =>
      pending + processing + success + failed + conflict + paused + cancelled;

  double get averageRetries {
    if (total == 0) return 0;
    return totalRetries / total;
  }

  static const SyncStatistics empty = SyncStatistics(
    pending: 0,
    processing: 0,
    success: 0,
    failed: 0,
    conflict: 0,
    paused: 0,
    cancelled: 0,
    totalRetries: 0,
    lastSync: null,
    recoverableFailures: 0,
    permanentFailures: 0,
  );
}

const _retryableReasons = <FailureReason>{
  FailureReason.noConnection,
  FailureReason.timeout,
  FailureReason.serverError,
  FailureReason.rateLimited,
};

final statisticsProvider = Provider<SyncStatistics>((ref) {
  final jobs = ref.watch(queueProvider).valueOrNull ?? const <SyncJob>[];
  if (jobs.isEmpty) return SyncStatistics.empty;

  var pending = 0,
      processing = 0,
      success = 0,
      failed = 0,
      conflict = 0,
      paused = 0,
      cancelled = 0;
  var recoverable = 0, permanent = 0;
  var totalRetries = 0;
  DateTime? lastSync;

  for (final j in jobs) {
    totalRetries += j.retryCount;
    switch (j.status) {
      case SyncJobStatus.pending:
      case SyncJobStatus.retrying:
        pending++;
      case SyncJobStatus.processing:
        processing++;
      case SyncJobStatus.completed:
        success++;
        if (lastSync == null || j.updatedAt.isAfter(lastSync)) {
          lastSync = j.updatedAt;
        }
      case SyncJobStatus.failed:
        failed++;
        if (j.failureReason != null &&
            _retryableReasons.contains(j.failureReason)) {
          recoverable++;
        } else {
          permanent++;
        }
      case SyncJobStatus.conflict:
        conflict++;
        permanent++;
      case SyncJobStatus.paused:
        paused++;
      case SyncJobStatus.cancelled:
        cancelled++;
    }
  }
  return SyncStatistics(
    pending: pending,
    processing: processing,
    success: success,
    failed: failed,
    conflict: conflict,
    paused: paused,
    cancelled: cancelled,
    totalRetries: totalRetries,
    lastSync: lastSync,
    recoverableFailures: recoverable,
    permanentFailures: permanent,
  );
});

/// In-memory ring buffer of activity log entries. Captures every event seen
/// on the engine plus connectivity transitions; newest first.
class LogNotifier extends Notifier<List<LogEntry>> {
  static const int _maxEntries = 200;
  late final StreamSubscription<SyncEvent> _eventsSub;
  late final StreamSubscription<bool> _connectivitySub;

  @override
  List<LogEntry> build() {
    final engine = ref.watch(offlineSyncEngineProvider);
    _eventsSub = engine.events.listen(_onEvent);
    _connectivitySub = engine.connectivity.changes.listen((online) {
      _append(LogEntry.connectivity(online: online));
    });
    ref.onDispose(() {
      _eventsSub.cancel();
      _connectivitySub.cancel();
    });
    return const [];
  }

  void _onEvent(SyncEvent event) {
    final entry = LogEntry.fromEvent(event);
    if (entry != null) _append(entry);
  }

  void _append(LogEntry entry) {
    final next = [entry, ...state];
    if (next.length > _maxEntries) {
      next.removeRange(_maxEntries, next.length);
    }
    state = next;
  }

  void clear() => state = const [];
}

final logsProvider =
    NotifierProvider<LogNotifier, List<LogEntry>>(LogNotifier.new);
