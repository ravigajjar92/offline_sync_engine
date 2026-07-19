## Unreleased

* **Fix:** `HttpSyncClient` now joins `baseUrl` + endpoint by concatenation
  (Dio-style). Previously it used `Uri.resolve`, whose RFC semantics made a
  leading-slash endpoint silently REPLACE the base's path — a base of
  `https://host/api/v1` plus `/users` produced `https://host/users` (404).
* **Fix:** `sync()` calls now serialize on the internal mutex instead of
  returning early while a run is in flight. An `enqueue` landing in the
  teardown window of a finishing run could previously lose its auto-sync
  trigger, stalling chained-job patterns until the next external trigger.
* **Fix:** `AuthRefresher` is now invoked at most once per job run. Previously
  a server that kept returning 401 while `refresh()` kept returning `true`
  put the job into an infinite refresh → retry loop. A second 401 in the same
  run now falls through to the classifier (`unauthorized` → failed).
* **Breaking (minor):** `JobSucceeded` now carries the completing
  `SyncResponse` (`JobSucceeded(job, response)`), so apps can read
  server-assigned data (ids, upload URLs) directly from the event — the
  building block for chaining dependent jobs. Pattern-matching listeners
  are unaffected.
* New `OfflineSyncConfig.conflictResolver` — inject a custom
  `ConflictResolver` (takes precedence over `strategy`; parity with
  `retryClassifier`).
* **Breaking (minor):** removed `SyncJobStatus.isQueued` — it disagreed with
  the sync loop by including `conflict`. Use `isActive` (pending / retrying:
  exactly what the loop picks up).
* `SyncJob.retryCount` semantics documented precisely: it counts **failed
  delivery attempts** (initial attempt included); a job gives up after
  `maxRetries + 1` total attempts. Field name kept for storage compat.
* `SyncStarted` / `SyncCompleted` are no longer emitted for zero-work sync
  passes (empty queue or a redundant concurrent `sync()` call).
* Web conditional export now keys on `dart.library.js_interop` instead of
  the legacy `dart.library.html`, so Wasm web builds also get the Isar stub
  instead of leaking a `dart:ffi` import.
* `IsarStorageProvider.updateJob` runs its existence check and put in a
  single transaction.
* `connectivity_plus` constraint widened to `>=6.0.5 <8.0.0`; verified
  against 7.3.0.
* **Fix:** `FileStorageProvider`'s serialized write chain no longer poisons
  itself after a transient disk failure — the failing caller still receives
  the `StorageException`, but subsequent writes succeed once the disk
  recovers.
* **Fix:** `stop()` is no longer a one-way trap. `sync()` (manual or
  automatic) now clears a pending stop request and starts a fresh run, as
  the facade docs always promised. `stop()` = abort the in-flight run;
  `pause()`/`resume()` remain the persistent gate.
* **Fix:** `OfflineSync.initialize` docs corrected (subsequent calls are
  no-ops that ignore their arguments — call `dispose()` to re-initialize)
  and concurrent calls during startup now share one initialization instead
  of racing to create two engines.
* **Form-data and multipart support**. New `SyncPayloadFormat` enum
  (`json` / `formUrlEncoded` / `multipart`) on `SyncJob`. New `SyncFileRef`
  value type for marking multipart file parts in the payload — only the
  filesystem path is persisted; the file is streamed from disk at execute
  time (no whole-file-in-RAM). Optional SHA-256 integrity check via
  `SyncFileRef.sha256`. `HttpSyncClient` encodes bodies according to the
  job's format. Missing files / hash mismatches surface as
  `FailureReason.validation` (non-retryable by the default classifier).
* **`IsarStorageProvider`** — production-ready Isar-backed `StorageProvider`,
  bundled with the package. The Isar collection schema is hand-written and
  its generated counterpart is committed, so consumers do NOT need to run
  `build_runner`. Native binaries supplied by `isar_flutter_libs` (Android,
  iOS, macOS, Windows, Linux). Web is unsupported — fall back to
  `InMemoryStorageProvider`.
* Added `SyncJobStatus.paused` and `SyncJobStatus.cancelled` plus
  `OfflineSync.pauseJob(id)` / `resumeJob(id)` / `cancelJob(id)`.
* Added `AuthRefresher` hook in `OfflineSyncConfig`: on `unauthorized`
  failures the engine calls `refresh()` and, on success, retries the same
  request without burning the retry budget.
* New `FailedJobsRequeued` event emitted whenever `retryFailed()` actually
  re-arms one or more jobs.
* New `JobPaused` / `JobResumed` / `JobCancelled` events for per-job
  lifecycle transitions.
* `SyncJobStatus.isActive` helper.

## 1.0.0

Initial release.

* Clean Architecture across `core`, `models`, `storage`, `repository`, `sync`,
  `conflict`, `network`, `events`, `exceptions`, `utils`.
* `OfflineSync` static facade + `OfflineSyncEngine` instance API.
* Persistent FIFO queue via `StorageProvider` abstraction.
  * `InMemoryStorageProvider` for tests and ephemeral state.
  * `FileStorageProvider` (JSON-file-backed, mobile / desktop persistence).
* `SyncManager` with single-job-at-a-time mutex, FIFO processing, exponential
  backoff retries, pause / resume / stop control, conflict resolution.
* `RetryPolicy` implementing `delay = baseDelay * 2^retryCount`.
* `ConflictResolver` strategies: `lastWriteWins`, `serverWins`, `clientWins`.
* `ConnectivityMonitor` abstraction + `ConnectivityPlusMonitor` default +
  `FakeConnectivityMonitor` test double.
* `SyncApiClient` abstraction + `HttpSyncClient` reference implementation.
* Sealed `SyncEvent` hierarchy + broadcast `EventBus`.
* Typed `SyncException` hierarchy (`StorageException`, `NetworkException`,
  `ConflictException`, `SyncStateException`).
* Comprehensive unit test suite (44+ tests) covering queue, retry, sync,
  connectivity, conflict, persistence, and event ordering.
* Example app demonstrating offline queueing and auto-flush on reconnect.
