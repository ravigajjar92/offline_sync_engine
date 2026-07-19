import 'dart:async';

import '../conflict/conflict_resolver.dart';
import '../core/offline_sync_config.dart';
import '../events/event_bus.dart';
import '../events/sync_event.dart';
import '../models/failure_reason.dart';
import '../models/sync_job.dart';
import '../models/sync_job_status.dart';
import '../models/sync_response.dart';
import '../network/connectivity_monitor.dart';
import '../network/sync_api_client.dart';
import '../repository/queue_repository.dart';
import '../utils/logger.dart';
import '../utils/mutex.dart';
import 'auth_refresher.dart';
import 'retry_classifier.dart';
import 'retry_policy.dart';

enum _JobOutcome { success, failed, conflictManual, aborted }

/// Orchestrates queue processing: FIFO ordering, single-job-at-a-time
/// execution, exponential-backoff retries gated by a [RetryClassifier],
/// conflict resolution, event emission, and pause / resume / stop control.
class SyncManager {
  final QueueRepository _repo;
  final SyncApiClient _apiClient;
  final ConnectivityMonitor _connectivity;
  final EventBus _bus;
  final OfflineSyncConfig _config;
  final ConflictResolver _resolver;
  final RetryClassifier _retryClassifier;
  final RetryPolicy _retryPolicy;
  final AuthRefresher? _authRefresher;
  final SyncLogger _logger;
  final DateTime Function() _clock;

  final Mutex _syncMutex = Mutex();
  StreamSubscription<bool>? _connectivitySub;

  bool _syncing = false;
  bool _paused = false;
  bool _stopRequested = false;
  bool _disposed = false;

  /// Completed when something asks the loop to wake up early (pause / stop /
  /// resume). Replaced after each consumption.
  Completer<void> _wake = Completer<void>();

  SyncManager({
    required QueueRepository repository,
    required SyncApiClient apiClient,
    required ConnectivityMonitor connectivity,
    required EventBus bus,
    required OfflineSyncConfig config,
    SyncLogger? logger,
    DateTime Function()? clock,
  })  : _repo = repository,
        _apiClient = apiClient,
        _connectivity = connectivity,
        _bus = bus,
        _config = config,
        _resolver = config.conflictResolver ??
            ConflictResolver.fromStrategy(config.strategy),
        _retryClassifier = config.retryClassifier,
        _retryPolicy = RetryPolicy(
          baseDelay: config.retryDelay,
          maxRetries: config.maxRetries,
        ),
        _authRefresher = config.authRefresher,
        _logger = logger ?? const NoopLogger(),
        _clock = clock ?? DateTime.now;

  /// Begin listening for connectivity transitions. Idempotent.
  void start() {
    if (_connectivitySub != null || _disposed) return;
    _connectivitySub = _connectivity.changes.listen(_onConnectivityChange);
  }

  bool get isSyncing => _syncing;
  bool get isPaused => _paused;
  bool get isStopped => _stopRequested;

  /// Process the queue.
  ///
  /// Concurrent calls serialize on an internal mutex: a call made while a
  /// run is in flight waits and then performs its own (usually empty, hence
  /// free) pass. This guarantees an `enqueue` that lands in the teardown
  /// window of a finishing run is never silently dropped — important for
  /// chained-job patterns where a JobSucceeded listener enqueues the next
  /// job.
  ///
  /// Calling `sync()` clears a previous [stop] request: `stop()` aborts the
  /// in-flight run, and the next `sync()` (manual or automatic) starts a
  /// fresh one. Use [pause] / [resume] for a persistent gate instead.
  Future<void> sync() async {
    if (_disposed) return;
    if (_paused) return;
    _stopRequested = false;

    await _syncMutex.synchronized(() async {
      if (_paused || _stopRequested || _disposed) return;
      _syncing = true;
      try {
        await _runLoop();
      } finally {
        _syncing = false;
      }
    });
  }

  /// Re-arm failed jobs and process them.
  ///
  /// By default every job in `failed` status is reset to `pending`, its
  /// retry counter is zeroed, and a sync is triggered. Filter the candidates
  /// with [onlyReasons] (e.g. `{FailureReason.noConnection}` after a network
  /// transition) — jobs whose recorded reason is not in the set are left
  /// untouched.
  ///
  /// Returns the number of jobs that were re-armed.
  Future<int> retryFailed({
    bool resetRetryCount = true,
    Set<FailureReason>? onlyReasons,
  }) async {
    if (_disposed) return 0;
    final failed = await _repo.findFailed();
    if (failed.isEmpty) return 0;

    var rearmed = 0;
    for (final job in failed) {
      if (onlyReasons != null &&
          (job.failureReason == null ||
              !onlyReasons.contains(job.failureReason))) {
        continue;
      }
      await _repo.update(job.copyWith(
        status: SyncJobStatus.pending,
        retryCount: resetRetryCount ? 0 : job.retryCount,
        updatedAt: _clock(),
        clearError: true,
        clearFailureReason: true,
      ));
      rearmed++;
    }
    if (rearmed > 0) {
      _logger.info('Re-armed $rearmed failed job(s)');
      _bus.emit(FailedJobsRequeued(rearmed));
      unawaited(sync());
    }
    return rearmed;
  }

  Future<SyncJob?> _findJob(String id) async {
    final jobs = await _repo.findAll();
    for (final j in jobs) {
      if (j.id == id) return j;
    }
    return null;
  }

  /// Suspend a single job. It stays in the queue but is skipped by the sync
  /// loop until [resumeJob] is called. No-op if the job is already paused or
  /// in a terminal state.
  Future<void> pauseJob(String jobId) async {
    if (_disposed) return;
    final job = await _findJob(jobId);
    if (job == null || job.status == SyncJobStatus.paused) return;
    if (job.status.isTerminal) return;
    final mutated = job.copyWith(
      status: SyncJobStatus.paused,
      updatedAt: _clock(),
    );
    await _repo.update(mutated);
    _bus.emit(JobPaused(mutated));
    _logger.info('Job ${job.id} paused');
  }

  /// Re-arm a previously-paused job. Triggers a sync if not already running.
  Future<void> resumeJob(String jobId) async {
    if (_disposed) return;
    final job = await _findJob(jobId);
    if (job == null || job.status != SyncJobStatus.paused) return;
    final mutated = job.copyWith(
      status:
          job.retryCount > 0 ? SyncJobStatus.retrying : SyncJobStatus.pending,
      updatedAt: _clock(),
    );
    await _repo.update(mutated);
    _bus.emit(JobResumed(mutated));
    _logger.info('Job ${job.id} resumed');
    unawaited(sync());
  }

  /// Mark a job as cancelled. Cancelled jobs stay in the queue (for
  /// auditability) but never run. Use [QueueRepository.remove] if you want
  /// to delete them entirely.
  Future<void> cancelJob(String jobId) async {
    if (_disposed) return;
    final job = await _findJob(jobId);
    if (job == null || job.status == SyncJobStatus.cancelled) return;
    if (job.status == SyncJobStatus.completed) return;
    final mutated = job.copyWith(
      status: SyncJobStatus.cancelled,
      updatedAt: _clock(),
    );
    await _repo.update(mutated);
    _bus.emit(JobCancelled(mutated));
    _logger.info('Job ${job.id} cancelled');
  }

  Future<void> _runLoop() async {
    final initialQueued = await _queuedJobs();
    if (initialQueued.isEmpty) {
      // Nothing to do — no SyncStarted/SyncCompleted pair. This also keeps
      // a redundant concurrent sync() call (both callers passed the
      // `_syncing` check before the mutex serialized them) from emitting a
      // spurious zero-work completion event.
      return;
    }

    _bus.emit(SyncStarted(initialQueued.length));
    _logger.info('Sync started with ${initialQueued.length} queued job(s)');

    var processed = 0, succeeded = 0, failed = 0;
    var aborted = false;

    while (true) {
      if (_paused || _stopRequested || _disposed) break;
      final queued = await _queuedJobs();
      if (queued.isEmpty) break;
      final job = queued.first;

      final outcome = await _processJob(job);
      processed++;
      switch (outcome) {
        case _JobOutcome.success:
          succeeded++;
        case _JobOutcome.failed:
        case _JobOutcome.conflictManual:
          failed++;
        case _JobOutcome.aborted:
          aborted = true;
      }
      if (outcome == _JobOutcome.aborted) break;
    }

    _bus.emit(SyncCompleted(
      processed: processed,
      succeeded: succeeded,
      failed: failed,
    ));
    _logger.info(
      'Sync completed: processed=$processed, succeeded=$succeeded, '
      'failed=$failed${aborted ? ', aborted' : ''}',
    );
  }

  /// Jobs eligible for the loop in FIFO order — `pending` and `retrying`.
  /// `conflict` is excluded; those need manual resolution before re-entering.
  Future<List<SyncJob>> _queuedJobs() async {
    final all = await _repo.findAll();
    final live = all.where((j) => j.status.isActive).toList();
    live.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return live;
  }

  /// Execute a single job with retry + backoff + conflict resolution.
  Future<_JobOutcome> _processJob(SyncJob initialJob) async {
    var job = initialJob;
    var failedCount = initialJob.retryCount;
    // At most one auth-refresh attempt per run. Without this, a server that
    // keeps returning 401 while `refresh()` keeps returning true would loop
    // forever (refresh → retry → 401 → refresh → …).
    var authRefreshAttempted = false;

    while (true) {
      if (_paused || _stopRequested || _disposed) {
        if (job.status == SyncJobStatus.processing) {
          await _repo.update(job.copyWith(
            status: failedCount > 0
                ? SyncJobStatus.retrying
                : SyncJobStatus.pending,
            updatedAt: _clock(),
          ));
        }
        return _JobOutcome.aborted;
      }

      if (failedCount > 0) {
        final delay = _retryPolicy.nextDelay(failedCount - 1);
        final interrupted = await _interruptibleWait(delay);
        if (interrupted) {
          await _repo.update(job.copyWith(
            status: SyncJobStatus.retrying,
            updatedAt: _clock(),
          ));
          return _JobOutcome.aborted;
        }
      }

      job = job.copyWith(
        status: SyncJobStatus.processing,
        updatedAt: _clock(),
      );
      await _repo.update(job);
      _bus.emit(JobProcessing(job));
      _logger.info('Processing ${job.id} (attempt ${failedCount + 1})');

      final response = await _safeExecute(job);

      if (response.isSuccess) {
        job = job.copyWith(
          status: SyncJobStatus.completed,
          retryCount: failedCount,
          updatedAt: _clock(),
          clearError: true,
          clearFailureReason: true,
        );
        await _repo.update(job);
        _bus.emit(JobSucceeded(job, response));
        _logger.info('Job ${job.id} succeeded');
        return _JobOutcome.success;
      }

      if (response.isConflict) {
        _bus.emit(ConflictDetected(job, response.serverState));
        _logger.warning('Conflict on ${job.id}');
        final outcome = await _handleConflict(
          job: job,
          response: response,
          failedCount: failedCount,
        );
        if (outcome != null) return outcome;
        failedCount++;
        if (failedCount > _config.maxRetries) {
          job = job.copyWith(
            status: SyncJobStatus.failed,
            retryCount: failedCount,
            failureReason: FailureReason.conflict,
            lastError:
                response.error ?? 'Conflict persisted past max retries',
            updatedAt: _clock(),
          );
          await _repo.update(job);
          _bus.emit(JobFailed(job, response.error ?? 'Conflict',
              willRetry: false));
          return _JobOutcome.failed;
        }
        job = job.copyWith(
          status: SyncJobStatus.retrying,
          retryCount: failedCount,
          failureReason: FailureReason.conflict,
          lastError: response.error,
          updatedAt: _clock(),
        );
        await _repo.update(job);
        continue;
      }

      // Plain failure path — first classify, then decide.
      final reason = response.failureReason ??
          (response.statusCode != null
              ? FailureReason.fromStatusCode(response.statusCode!)
              : FailureReason.unknown);

      // Auth refresh hook: try once per run to renew credentials. On success
      // the engine retries the same request without burning the retry budget.
      // A second 401 in the same run falls through to the classifier
      // (unauthorized → non-retryable → failed) instead of refreshing again.
      if (reason == FailureReason.unauthorized &&
          _authRefresher != null &&
          !authRefreshAttempted) {
        authRefreshAttempted = true;
        _logger.info('Job ${job.id}: 401 — attempting auth refresh');
        bool refreshed = false;
        try {
          refreshed = await _authRefresher.refresh();
        } catch (e, st) {
          _logger.error('AuthRefresher threw',
              error: e, stackTrace: st);
        }
        if (refreshed) {
          _logger.info('Auth refresh succeeded — retrying ${job.id}');
          // Loop back without incrementing failedCount.
          continue;
        }
        _logger.warning('Auth refresh failed for ${job.id}');
      }

      final classifierAllows = _retryClassifier.canAutoRetry(reason);
      final retriesLeft = failedCount + 1 <= _config.maxRetries;
      final willRetry = classifierAllows && retriesLeft;

      failedCount++;
      job = job.copyWith(
        status: willRetry ? SyncJobStatus.retrying : SyncJobStatus.failed,
        retryCount: failedCount,
        failureReason: reason,
        lastError: response.error,
        updatedAt: _clock(),
      );
      await _repo.update(job);
      _bus.emit(JobFailed(job, response.error ?? 'Failed', willRetry: willRetry));

      if (!willRetry) {
        _logger.error(
          'Job ${job.id} marked failed (${reason.name}, '
          'attempts=$failedCount, classifierAllows=$classifierAllows, '
          'retriesLeft=$retriesLeft): ${response.error}',
        );
        return _JobOutcome.failed;
      }
      _logger.warning(
        'Job ${job.id} will retry (${reason.name}, attempt $failedCount/'
        '${_config.maxRetries}): ${response.error}',
      );
    }
  }

  /// Conflict-decision handler. Returns a final outcome when the conflict
  /// resolves the job (keepServer → success, manual → failed-with-conflict)
  /// or `null` when the engine should fall through to the regular retry path
  /// (keepClient).
  Future<_JobOutcome?> _handleConflict({
    required SyncJob job,
    required SyncResponse response,
    required int failedCount,
  }) async {
    final decision = _resolver.resolve(
      localJob: job,
      serverState: response.serverState,
    );
    switch (decision) {
      case ConflictDecision.keepServer:
        final mutated = job.copyWith(
          status: SyncJobStatus.completed,
          retryCount: failedCount,
          updatedAt: _clock(),
          clearError: true,
          clearFailureReason: true,
        );
        await _repo.update(mutated);
        _bus.emit(JobSucceeded(mutated, response));
        _logger.info('Conflict on ${job.id}: server wins → job closed');
        return _JobOutcome.success;

      case ConflictDecision.keepClient:
        return null; // caller does the retry bookkeeping

      case ConflictDecision.manual:
        final mutated = job.copyWith(
          status: SyncJobStatus.conflict,
          retryCount: failedCount,
          failureReason: FailureReason.conflict,
          lastError: response.error ?? 'Manual resolution required',
          updatedAt: _clock(),
        );
        await _repo.update(mutated);
        _bus.emit(JobFailed(mutated, response.error ?? 'Conflict',
            willRetry: false));
        return _JobOutcome.conflictManual;
    }
  }

  Future<SyncResponse> _safeExecute(SyncJob job) async {
    try {
      return await _apiClient.execute(job);
    } on TimeoutException catch (e, st) {
      _logger.error('Transport timed out for ${job.id}',
          error: e, stackTrace: st);
      return SyncResponse.failure(
        error: 'Request timed out: $e',
        failureReason: FailureReason.timeout,
      );
    } catch (e, st) {
      _logger.error('Transport threw for ${job.id}',
          error: e, stackTrace: st);
      return SyncResponse.failure(
        error: 'Transport error: $e',
        failureReason: FailureReason.noConnection,
      );
    }
  }

  Future<bool> _interruptibleWait(Duration duration) async {
    if (duration <= Duration.zero) return _paused || _stopRequested;
    final timerFuture = Future<void>.delayed(duration);
    await Future.any<void>([timerFuture, _wake.future]);
    return _paused || _stopRequested || _disposed;
  }

  void _signalWake() {
    if (!_wake.isCompleted) _wake.complete();
    _wake = Completer<void>();
  }

  Future<void> pause() async {
    if (_paused || _disposed) return;
    _paused = true;
    _signalWake();
    _bus.emit(SyncPaused());
    _logger.info('Sync paused');
  }

  Future<void> resume() async {
    if (!_paused || _disposed) return;
    _paused = false;
    _signalWake();
    _bus.emit(SyncResumed());
    _logger.info('Sync resumed');
    if (_config.autoSync) {
      unawaited(sync());
    }
  }

  /// Abort the in-flight sync run. The current job's attempt is allowed to
  /// finish; the loop then exits and the job is restored to a queued status.
  ///
  /// This is NOT a persistent gate: the next [sync] call — manual or
  /// triggered by enqueue / connectivity — starts a fresh run. Use [pause] /
  /// [resume] to suspend processing durably.
  Future<void> stop() async {
    if (_stopRequested || _disposed) return;
    _stopRequested = true;
    _signalWake();
    _logger.info('Sync stop requested');
  }

  /// Clears a pending [stop] request without starting a sync. Rarely needed
  /// now that [sync] clears the flag itself; kept for callers that want to
  /// un-stop without triggering processing.
  void reset() {
    _stopRequested = false;
  }

  Future<void> _onConnectivityChange(bool online) async {
    if (_disposed) return;
    if (online) {
      _bus.emit(ConnectivityRestored());
      _logger.info('Connectivity restored');
      if (_config.retryFailedOnReconnect) {
        // Re-arm only the jobs whose failure was network-related; bad-payload
        // / auth failures stay failed because reconnecting changes nothing.
        unawaited(retryFailed(
          resetRetryCount: true,
          onlyReasons: const {
            FailureReason.noConnection,
            FailureReason.timeout,
          },
        ));
      }
      if (_config.autoSync && _config.syncOnConnectivity && !_paused) {
        // Also drain any plain `pending` work the loop hasn't picked up yet.
        // The mutex serializes this with any retryFailed-triggered sync above.
        unawaited(sync());
      }
    } else {
      _bus.emit(ConnectivityLost());
      _logger.info('Connectivity lost');
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _stopRequested = true;
    _signalWake();
    await _connectivitySub?.cancel();
    _connectivitySub = null;
  }
}
