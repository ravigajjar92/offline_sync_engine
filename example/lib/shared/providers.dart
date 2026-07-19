import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

import '../core/theme.dart';
import 'engine_service.dart';

/// Convenience: the live engine, or null while (re)initializing.
final engineProvider = Provider<OfflineSyncEngine?>(
  (ref) => ref.watch(engineServiceProvider).valueOrNull?.engine,
);

/// Live online/offline state.
final connectivityProvider = StreamProvider<bool>((ref) async* {
  final engine = ref.watch(engineProvider);
  if (engine == null) return;
  yield await engine.connectivity.isOnline();
  yield* engine.connectivity.changes;
});

final isOnlineProvider = Provider<bool>(
  (ref) => ref.watch(connectivityProvider).valueOrNull ?? true,
);

/// Raw event stream (multicast).
final syncEventsProvider = StreamProvider<SyncEvent>((ref) {
  final engine = ref.watch(engineProvider);
  if (engine == null) return const Stream.empty();
  return engine.events;
});

/// All queued jobs, re-read after every event.
final queueProvider = StreamProvider<List<SyncJob>>((ref) async* {
  final engine = ref.watch(engineProvider);
  if (engine == null) return;
  yield await engine.allJobs();
  await for (final _ in engine.events) {
    yield await engine.allJobs();
  }
});

/// True between SyncStarted and SyncCompleted — drives the blue
/// "Synchronizing" banner state.
final isSyncingProvider =
    NotifierProvider<_SyncingNotifier, bool>(_SyncingNotifier.new);

class _SyncingNotifier extends Notifier<bool> {
  @override
  bool build() {
    ref.listen(syncEventsProvider, (_, next) {
      final e = next.valueOrNull;
      if (e is SyncStarted) state = true;
      if (e is SyncCompleted) state = false;
    });
    return false;
  }
}

class QueueStats {
  const QueueStats({
    this.pending = 0,
    this.processing = 0,
    this.retrying = 0,
    this.completed = 0,
    this.failed = 0,
    this.conflict = 0,
    this.paused = 0,
    this.cancelled = 0,
    this.recoverable = 0,
    this.permanent = 0,
    this.totalRetries = 0,
    this.lastSync,
  });

  final int pending, processing, retrying, completed, failed;
  final int conflict, paused, cancelled;
  final int recoverable, permanent;
  final int totalRetries;
  final DateTime? lastSync;

  int get queueSize =>
      pending + processing + retrying + failed + conflict + paused;
  int get total => queueSize + completed + cancelled;
  double get avgRetries => total == 0 ? 0 : totalRetries / total;
  bool get anyRetrying => retrying > 0;
}

final queueStatsProvider = Provider<QueueStats>((ref) {
  final jobs = ref.watch(queueProvider).valueOrNull ?? const <SyncJob>[];
  var pending = 0,
      processing = 0,
      retrying = 0,
      completed = 0,
      failed = 0,
      conflict = 0,
      paused = 0,
      cancelled = 0,
      recoverable = 0,
      permanent = 0,
      totalRetries = 0;
  DateTime? lastSync;

  for (final j in jobs) {
    totalRetries += j.retryCount;
    switch (j.status) {
      case SyncJobStatus.pending:
        pending++;
      case SyncJobStatus.processing:
        processing++;
      case SyncJobStatus.retrying:
        retrying++;
      case SyncJobStatus.completed:
        completed++;
        if (lastSync == null || j.updatedAt.isAfter(lastSync)) {
          lastSync = j.updatedAt;
        }
      case SyncJobStatus.failed:
        failed++;
        if (j.failureReason != null &&
            StatusPalette.retryableReasons.contains(j.failureReason)) {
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
  return QueueStats(
    pending: pending,
    processing: processing,
    retrying: retrying,
    completed: completed,
    failed: failed,
    conflict: conflict,
    paused: paused,
    cancelled: cancelled,
    recoverable: recoverable,
    permanent: permanent,
    totalRetries: totalRetries,
    lastSync: lastSync,
  );
});
