# offline_sync_engine — Development Session History

Reference document for how the package got to its current state. Organized by
work area rather than strict chronology so a future reader (human or AI) can
find the rationale behind a specific decision without reading top-to-bottom.

---

## 1. Package foundation

**Goal:** production-ready, framework-agnostic offline-first synchronization
engine for Flutter that works with any state management library (Riverpod,
Bloc, Provider, GetX, vanilla) and any backend.

### Architecture

Layered Clean Architecture with strict downward dependencies:

```
Application → OfflineSync (facade) → OfflineSyncEngine (composition root)
    → SyncManager → QueueRepository → StorageProvider → concrete storage
```

Every layer depends only on the abstraction below it. `SyncManager` never
talks to a concrete storage or transport; it goes through `QueueRepository`
and `SyncApiClient`.

### Public API surface

- `OfflineSync.initialize(...)` — singleton facade for typical apps
- `OfflineSyncEngine.initialize(...)` — instance-based for multi-tenant / testing
- `OfflineSync.enqueue({method, endpoint, payload, headers, format})`
- `OfflineSync.sync()` — manual trigger
- `OfflineSync.retryFailed({resetRetryCount, onlyReasons})` — re-arm failed jobs
- `OfflineSync.pauseJob(id) / resumeJob(id) / cancelJob(id)` — per-job control
- `OfflineSync.remove(id) / clear()` — queue mutation
- `OfflineSync.pendingJobs() / failedJobs() / allJobs()` — introspection
- `OfflineSync.events` — sealed `Stream<SyncEvent>`

---

## 2. Data model decisions

### `SyncJob` (public value type)

Immutable, equality by `id`. Fields:

- `id`, `endpoint`, `method`, `payload`, `headers`
- `retryCount` — number of failures so far
- `createdAt`, `updatedAt`
- `status` — `SyncJobStatus`
- `lastError` — free-form error text
- `failureReason` — classified `FailureReason` enum
- `format` — `SyncPayloadFormat` (json/formUrlEncoded/multipart)

**Decision:** `SyncJob` stays Isar-annotation-free. The Isar-specific mirror
(`IsarSyncJob`) lives inside the package and maps back and forth. This keeps
consumers from being forced to import Isar just to reference `SyncJob`.

### `SyncJobStatus`

Full lifecycle: `pending → processing → (retrying → …) → completed | failed
| conflict`. Also `paused` and `cancelled` for per-job user control.

**Design note:** originally named `success` (matched spec). Renamed to
`completed` mid-session when the full status taxonomy was fleshed out.
Backwards-compat kept in `SyncJobStatus.fromName("success") → completed`
so old persisted queues still deserialize.

### `FailureReason`

Classification enum: `noConnection, timeout, serverError, rateLimited,
unauthorized, forbidden, notFound, validation, conflict, unknown`.

Populated by:
- `HttpSyncClient` via `FailureReason.fromStatusCode(code)` for HTTP responses
- The engine's own transport-exception catch (`TimeoutException` → `timeout`,
  everything else → `noConnection`)
- Optional override on `SyncResponse.failure(failureReason: ...)`

### `SyncPayloadFormat`

`json` (default), `formUrlEncoded`, `multipart`. Added in the final session
segment. Backwards-compat: persisted jobs without a `format` field default
to `json` on deserialization.

### `SyncFileRef`

Value type used inside multipart payloads. Only the filesystem `path` is
persisted (bytes are NOT copied into the queue). Optional `filename`,
`contentType`, `sha256` (for integrity check at execute time).

**Serialization:** `SyncJob.toJson` walks the payload, converts `SyncFileRef`
values to marker maps (`{_type: 'fileRef', path: ...}`). `HttpSyncClient`
recognizes both `SyncFileRef` instances and marker maps when building
multipart requests.

---

## 3. Retry & recovery model

### Retry policy

`delay = baseDelay * 2^retryCount` — pure exponential backoff, capped by
`maxDelay` (default 5 minutes) to keep long waits bounded.

Default config: `maxRetries=5, retryDelay=2s` → schedule `2, 4, 8, 16, 32s`
matches the spec example exactly.

### RetryClassifier

Not every failure deserves retries. Default classifier:

| Reason | Auto-retry? |
| ------ | ----------- |
| noConnection | ✅ |
| timeout | ✅ |
| serverError (5xx) | ✅ |
| rateLimited (429) | ✅ |
| unauthorized (401) | ❌ (needs token refresh — see AuthRefresher) |
| forbidden (403) | ❌ |
| notFound (404) | ❌ |
| validation (400/422) | ❌ |
| conflict (409) | ❌ (goes through ConflictResolver instead) |
| unknown | ❌ (opt-in via custom classifier) |

Pluggable: `OfflineSyncConfig.retryClassifier` accepts any `RetryClassifier`.
`CallbackRetryClassifier((r) => ...)` for one-off overrides in tests.

### Reconnect auto-retry

When `ConnectivityRestored` fires, the engine calls
`retryFailed(onlyReasons: {noConnection, timeout})` — re-arms only the jobs
whose failure was network-related. Bad-payload / auth failures stay failed
because reconnecting changes nothing.

Configurable via `retryFailedOnReconnect` (default true).

### Manual retry

`OfflineSync.retryFailed({resetRetryCount, onlyReasons})` — re-arms failed
jobs regardless of reason (or filtered), zeros the retry counter, triggers
sync. Emits `FailedJobsRequeued(count)` when it actually rearms ≥1 job.

Used for:
- Server outages that outlasted the retry budget
- User re-logged in manually after a 401
- Validation errors the server now accepts after a deploy
- The general "try again" UX

### AuthRefresher

Optional hook on `OfflineSyncConfig.authRefresher`. When a job fails with
`FailureReason.unauthorized`, the engine calls `refresh()`. If it returns
`true`, the engine retries the same request once **without** counting
against the retry budget. If `false`, the job is marked failed.

---

## 4. Storage layer

### Contract

`abstract class StorageProvider` with 9 methods (initialize, dispose,
saveJob, getJob, getAllJobs, getJobsByStatus, updateJob, deleteJob, clear).
Consumers can implement against any backend.

### Bundled implementations

| Provider | Persistent | Web | Notes |
| -------- | ---------- | --- | ----- |
| `InMemoryStorageProvider` | no | yes | Tests, web fallback |
| `FileStorageProvider` | yes (JSON file) | no | Zero-dep alternative |
| `IsarStorageProvider` | yes (real DB) | no | Production default |

### Isar decision

**Original spec asked for Isar.** Initial implementation used a JSON file
provider because Isar requires `build_runner` codegen. The user later
pushed back — the correct observation was:

> "In `lib/src/models/sync_job.dart` the model is holding data in payload,
> so only the package requires codegen. Right?"

That was correct. Only the package needs codegen (for its single
`IsarSyncJob` collection). Consumers do zero codegen.

Implementation:
1. `IsarSyncJob` hand-written in `lib/src/storage/isar_sync_job.dart`
2. `dart run build_runner build` in the package produces `isar_sync_job.g.dart`
3. That file is **committed** to the repo
4. `build.yaml` scopes codegen to just `lib/src/storage/isar_sync_job.dart`
   to avoid the generator wandering into example/ symlinks
5. FNV-1a 64-bit hash used to derive Isar's `Id` (int) from `SyncJob.id`
   (String UUID) since `Isar.fastHash` wasn't available in Isar 3.1.0+1
6. Web unsupported (Isar's generated code contains 64-bit int literals JS
   can't represent). Conditional export in `lib/offline_sync_engine.dart`:
   ```dart
   export 'src/storage/isar_storage_provider.dart'
       if (dart.library.html) 'src/storage/isar_storage_provider_stub.dart';
   ```

### Known Isar issues (documented in README)

**Android AGP 8:** `isar_flutter_libs 3.1.0+1` doesn't declare a namespace.
Solution injected via `pluginManager.withPlugin("com.android.library")`
hook in the example's `android/build.gradle.kts`. Documented in the
package README so consumers know to add the same snippet.

**16 KB page-size warning:** `libisar.so` is not 16 KB ELF-aligned (Isar
maintainer inactive since 2023). Not a build failure — Android runs the
app in page-size-compatible mode. Future risk if 16 KB-only devices arrive
before Isar publishes a new binary. Documented as a known trade-off.

---

## 5. Transport layer

### Contract

`abstract class SyncApiClient` with one method: `Future<SyncResponse>
execute(SyncJob)`. Consumers can implement against Dio, Chopper, GraphQL,
gRPC, or a custom protocol.

### Bundled `HttpSyncClient`

Real implementation using `package:http`. Handles all three payload
formats:

- **JSON**: `application/json; charset=utf-8` + `jsonEncode(payload)`
- **Form-urlencoded**: `application/x-www-form-urlencoded` + percent-encoded pairs
- **Multipart**: `http.MultipartRequest`; text fields + `SyncFileRef` file
  parts streamed from disk (no whole-file-in-RAM). Optional SHA-256
  verification. Missing files → `FailureReason.validation` (non-retryable).

HTTP status → `SyncResponse` mapping:
- 2xx → `success`
- 409 → `conflict`
- everything else → `failure` with `FailureReason.fromStatusCode(code)`
- transport exceptions → `failure` with `noConnection` / `timeout`

---

## 6. Connectivity layer

### Contract

`abstract class ConnectivityMonitor` — stream of `bool` (online/offline).

### Bundled implementations

- `ConnectivityPlusMonitor` — real OS-level connectivity via `connectivity_plus`
- `FakeConnectivityMonitor` — test double the app can drive manually

**Design evolution:** the example initially used `FakeConnectivityMonitor`
so a "Simulate online" toggle in Settings could flip both the API client
and the connectivity state together. When the toggle was removed (user
said "hide simulate online feature"), the example switched to
`ConnectivityPlusMonitor` so the banner reflects real OS state at cold
start.

---

## 7. Events

Sealed hierarchy on `SyncEvent`:

- `SyncStarted`, `SyncCompleted`, `SyncPaused`, `SyncResumed`
- `JobQueued`, `JobProcessing`, `JobSucceeded`, `JobFailed(willRetry)`
- `JobPaused`, `JobResumed`, `JobCancelled`
- `ConflictDetected`
- `ConnectivityRestored`, `ConnectivityLost`
- `FailedJobsRequeued(count)` — added for the manual/auto retry-failed flow

Emitted via a broadcast `EventBus`. Consumers subscribe via
`OfflineSync.events`. Sealed → exhaustive `switch` in Dart 3.

---

## 8. Conflict resolution

`ConflictResolver` with three built-in strategies:

- `lastWriteWins` — compares `serverState['updatedAt']` vs `job.updatedAt`
- `serverWins` — always drop the local change
- `clientWins` — always retry (counts against retry budget)

Custom strategies via `ConflictResolver` subclass. Selected on the job's
outcome by comparing `SyncResponse.conflict` shape.

---

## 9. Configuration

```dart
OfflineSyncConfig(
  maxRetries: 5,
  retryDelay: Duration(seconds: 2),
  autoSync: true,
  syncOnConnectivity: true,
  loggingEnabled: false,
  strategy: ConflictStrategy.lastWriteWins,
  retryClassifier: DefaultRetryClassifier(),
  retryFailedOnReconnect: true,
  authRefresher: null,
)
```

`autoSync: false` disables the three automatic triggers (after enqueue,
after resume, on reconnect). Manual `sync()` / `retryFailed()` still work.

---

## 10. Example app — Offline CRM

Full-featured demo app, not a toy. Uses **only** the offline_sync_engine
package for writes — no separate HTTP client, no separate persistence.
The design evolved substantially through the session:

### Storage design (user-directed)

Original spec had the example use its own `ContactLocalStore` (JSON file)
+ its own `ContactApi` (direct `package:http` REST client). User pushed
back: "This example is to represent offline sync engine package, we should
use that."

Refactored to use only the package:
- **Writes**: `engine.enqueue(...)` for create/update/delete — no direct
  API calls even when online (the engine handles that path natively)
- **Reads**: `engine.apiClient.execute(...)` with a transient GET job —
  reuses the same `SyncApiClient` the engine uses for queued writes
- **Persistence**: the engine's queue IS the persistence layer. On cold
  start, `ContactRepository.bootstrap()` reads the queue and reconstructs
  pending contacts from queued POST/PUT/DELETE payloads

Trade-off documented in `example/README.md`: contacts that have already
synced are not cached locally; they're refetched via `refresh()`. Honest
about what the package does and doesn't do.

### UI

- **Contacts tab**: card list with animated sync-state chips
  (Synced / Pending sync / Pending update / Pending delete / Failed).
  FAB for "New contact". Contact form page for add/edit.
- **Dashboard tab**:
  - Connectivity banner (real OS state)
  - Primary stats row (4 mini cards: Pending / Processing / Completed / Failed)
  - Secondary metrics line (queue size · avg retries · last sync)
  - Failure taxonomy strip (Recoverable vs Permanent, with reason lists)
  - Tabs: Queue (per-job actions: Pause / Resume / Cancel / Remove)
  and Logs (colored dot per entry, retry count + failure reason inline)
- **Settings tab**:
  - Inject 50% flakiness toggle (drives ToggleableApiClient.flakeRate)
  - Sync now / Pause / Resume / Retry failed / Clear queue
  - Payload format demos: form-urlencoded (postman-echo) and multipart
    upload (Platzi fake API)

### Layout bugs fixed during session

- **TabBar over-wrapped in `PreferredSize(Size.fromHeight(48))`** — a Tab
  with icon+text needs ~72px. Broke Scaffold body layout, cascaded into
  a NEEDS-LAYOUT hit-test error on ContactsPage's FAB (hidden by
  IndexedStack but still laid out). Fix: pass `TabBar` directly to
  `AppBar.bottom` — it already implements `PreferredSizeWidget`.
- **`Row(crossAxisAlignment: stretch)` inside a `Column` with unbounded
  vertical constraints** in the failure taxonomy strip. Circular
  dependency: Row asked "how tall am I?" → Column offered infinity →
  children failed to lay out. Fix: wrap in `IntrinsicHeight`.
- **Dashboard content overflowed the body** after the failure taxonomy
  strip was added — original 3-row stats grid took 358px, taxonomy took
  150px, leaving only ~92px for the tab content on a 635px body.
  Fix: compact redesign — 1 row of 4 mini stat cards + small text line
  for secondary metrics + more compact taxonomy strip. ~245px total
  header vs original 543.

### Platform support

Ran `flutter create --platforms=android,ios,web,macos,windows,linux` on
the example after the initial minimal skeleton. Added platform-specific
permissions:

- **Android**: `INTERNET` + `ACCESS_NETWORK_STATE` in main AndroidManifest.xml
- **macOS**: `com.apple.security.network.client` in both Debug and Release
  entitlements
- **Android AGP 8**: namespace patch in `android/build.gradle.kts` for
  `isar_flutter_libs` (see Isar section above)

---

## 11. Testing philosophy

**No mocks for HTTP tests.** Explicit user preference: "Do not mock, use
real API". Tests hit real public services:

- **JSON happy path** → `jsonplaceholder.typicode.com/posts`
- **Form-urlencoded** → `postman-echo.com/post` (echoes parsed form fields)
- **Multipart upload** → `api.escuelajs.co/api/v1/files/upload` (Platzi
  fake API — returns hosted `location` URL)

Suite gated by `setUpAll` reachability check → `markTestSkipped(...)` per
test if offline. Failure-path tests (missing file, SHA-256 mismatch)
don't touch the network and pass unconditionally.

Non-HTTP tests are pure unit tests with no external dependencies:
- `retry_policy_test.dart` — backoff schedule
- `sync_job_test.dart` — serialization round-trip
- `queue_repository_test.dart` — CRUD contract
- `conflict_resolver_test.dart` — all three strategies
- `file_storage_provider_test.dart` — JSON file persistence
- `isar_storage_provider_test.dart` — Isar round-trip, uses
  `Directory.systemTemp` and `Isar.initializeIsarCore(download: true)` in
  `setUpAll`
- `sync_manager_test.dart` — full engine behavior with `FakeApiClient`
  test double (not a mock — it's a scripted response provider). Covers:
  success path, failure classification, retryFailed, per-job pause/cancel,
  AuthRefresher, FailedJobsRequeued event, conflict resolution, pause/
  resume, thread safety, event ordering, connectivity, and Scenario 1
  end-to-end (5 jobs fail offline → reconnect → auto-rearm → sync).

**74 tests total, all passing.**

---

## 12. Documentation

- `README.md` — installation, architecture diagram, quick start, config
  reference, retry schedule, storage/network integration examples, and a
  Supported transports checklist (HTTP ✓; GraphQL/WebSocket "not
  supported, planned"). Firebase intentionally not listed (Firestore /
  RTDB ship their own offline stores; documented as out of scope).
- `CHANGELOG.md` — Unreleased section tracks all post-1.0 additions
- `example/README.md` — end-to-end walkthrough of the CRM demo,
  screenshots placeholder, offline-first flow instructions
- `docs/SESSION_HISTORY.md` — this document

---

## 13. Preferences captured in project memory

Saved for future sessions:

- **`feedback_honest_support_status.md`** — When listing supported features/
  transports, mark unsupported items as "not supported (planned)" rather
  than offering custom-adapter DIY snippets. Rationale: user rejected a
  matrix that had "✅ custom adapter" entries.
- **`feedback_real_apis_over_mocks.md`** — For HTTP/network tests, hit
  real public endpoints (jsonplaceholder, postman-echo, Platzi's
  api.escuelajs.co) instead of `MockClient`. Rationale: user directive
  "Do not mock, use real API". Includes reliability notes: httpbin.org
  has been intermittently 503-ing; prefer postman-echo.

---

## 14. Deferred / planned

Not implemented; user aware:

- **Token refresh integration in Example** — `AuthRefresher` interface
  exists and is tested; the example doesn't demonstrate a full 401→refresh
  flow because JSONPlaceholder never returns 401.
- **`Retry-After` header parsing** for 429 responses — currently retries
  use exponential backoff; honoring the server's suggested delay is TODO.
- **Companion `offline_sync_engine_isar` package** — Isar is in core
  today (per user's specific request). Could be extracted to a
  companion pub package later if consumers want a core without native
  Isar dependencies.
- **Isar 4 migration** — Isar 3 chosen for stability. Isar 4 is still
  beta.
- **Web-native storage provider** — currently web falls back to
  `InMemoryStorageProvider` (no persistence). An IndexedDB-backed
  provider using `package:web` would fix this.
- **Screenshots/GIF** for `example/README.md` — placeholders exist.
- **Multi-part response streaming** — the transport reads full response
  into memory. Large downloads would need a streamed variant.

---

## 15. Source tree

```
offline_sync_engine/
├── lib/
│   ├── offline_sync_engine.dart              — barrel export
│   └── src/
│       ├── core/
│       │   ├── offline_sync.dart              — static facade
│       │   ├── offline_sync_config.dart
│       │   └── offline_sync_engine.dart       — composition root
│       ├── models/
│       │   ├── conflict_strategy.dart
│       │   ├── failure_reason.dart
│       │   ├── http_method.dart
│       │   ├── sync_file_ref.dart
│       │   ├── sync_job.dart                  — public value type
│       │   ├── sync_job_status.dart
│       │   ├── sync_payload_format.dart
│       │   └── sync_response.dart
│       ├── storage/
│       │   ├── storage_provider.dart          — abstract
│       │   ├── in_memory_storage_provider.dart
│       │   ├── file_storage_provider.dart
│       │   ├── isar_storage_provider.dart     — main impl
│       │   ├── isar_storage_provider_stub.dart — web stub
│       │   ├── isar_sync_job.dart             — @collection model
│       │   └── isar_sync_job.g.dart           — generated, committed
│       ├── repository/
│       │   ├── queue_repository.dart          — abstract
│       │   └── queue_repository_impl.dart
│       ├── sync/
│       │   ├── auth_refresher.dart
│       │   ├── retry_classifier.dart
│       │   ├── retry_policy.dart
│       │   └── sync_manager.dart              — the heart
│       ├── network/
│       │   ├── connectivity_monitor.dart      — abstract + plus + fake
│       │   ├── sync_api_client.dart           — abstract
│       │   └── http_sync_client.dart          — main impl
│       ├── events/
│       │   ├── event_bus.dart
│       │   └── sync_event.dart                — sealed hierarchy
│       ├── conflict/
│       │   └── conflict_resolver.dart         — abstract + 3 strategies
│       ├── exceptions/
│       │   └── sync_exception.dart            — sealed
│       └── utils/
│           ├── id_generator.dart              — UUID v4
│           ├── logger.dart                    — abstract + Console + Noop
│           └── mutex.dart                     — single-slot
├── test/
│   ├── conflict_resolver_test.dart
│   ├── file_storage_provider_test.dart
│   ├── http_sync_client_test.dart             — real APIs
│   ├── isar_storage_provider_test.dart
│   ├── offline_sync_engine_test.dart          — smoke
│   ├── offline_sync_facade_test.dart
│   ├── queue_repository_test.dart
│   ├── retry_policy_test.dart
│   ├── sync_job_test.dart
│   ├── sync_manager_test.dart                 — heaviest suite
│   └── support/
│       └── fake_api_client.dart               — scripted-response helper
├── example/
│   └── lib/
│       ├── main.dart                          — bootstrap
│       ├── app.dart                           — MaterialApp + theme
│       ├── home_shell.dart                    — bottom nav
│       ├── toggleable_api_client.dart         — flakiness wrapper
│       ├── core/
│       │   ├── snack.dart
│       │   └── theme.dart                     — AppTheme + StatusPalette
│       ├── shared/
│       │   ├── connectivity_banner.dart
│       │   └── providers.dart                 — Riverpod roots
│       └── features/
│           ├── contacts/
│           │   ├── domain/contact.dart
│           │   ├── data/contact_repository.dart
│           │   ├── providers/contact_providers.dart
│           │   └── presentation/
│           │       ├── contact_form_page.dart
│           │       ├── contacts_page.dart
│           │       └── widgets/contact_card.dart
│           ├── dashboard/
│           │   ├── log_entry.dart
│           │   └── presentation/
│           │       ├── dashboard_page.dart
│           │       └── widgets/
│           │           ├── log_tile.dart
│           │           └── queue_tile.dart
│           └── settings/
│               └── presentation/settings_page.dart
├── docs/
│   └── SESSION_HISTORY.md                     — this file
├── build.yaml                                 — scopes Isar codegen
├── pubspec.yaml
├── CHANGELOG.md
└── README.md
```

---

## 16. Verified state at session close

- ✅ `flutter analyze` — clean across package + example
- ✅ `flutter test` — 74/74 pass (67 pure + 7 real-API HTTP transport tests)
- ✅ `flutter build web --release` — succeeds (Isar substituted with stub)
- ✅ `flutter build macos --debug` — succeeds (Isar native binary loads)
- ✅ `flutter build apk --debug` — succeeds (with namespace patch applied)
- ✅ End-to-end flow verified from UI: create contact offline → status
  chip shows "Pending sync" → connectivity restored → auto-sync → chip
  flips to "Synced"

---

_Generated as a self-referential document at the close of the session. If
you're a future maintainer or another Claude session picking up work on
this package, this file should give you enough context to make the next
change coherently._
