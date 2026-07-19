## Unreleased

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
