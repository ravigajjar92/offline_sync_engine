# offline_sync_engine

A production-ready, framework-agnostic **offline-first synchronization engine**
for Flutter. Drop it into any app — Riverpod, Bloc, Provider, GetX, vanilla —
and your write-side operations keep working while offline, flushing
automatically as soon as connectivity returns.

- Persistent FIFO queue
- Automatic retries with exponential backoff (`base * 2^retryCount`)
- Connectivity-driven auto-sync (`connectivity_plus`)
- Pluggable conflict resolution (lastWriteWins / serverWins / clientWins)
- Typed `Stream<SyncEvent>` for UI integration
- Pluggable storage, network and connectivity layers — no opinions imposed
- Clean Architecture, fully unit-tested

---

## Supported transports

- [x] **HTTP / REST** — built-in (`HttpSyncClient`)
- [ ] **GraphQL** — not supported (planned)
- [ ] **WebSocket** — not supported (planned)

---

## Architecture

```
┌────────────────────────────┐
│       Application UI       │
└──────────────┬─────────────┘
               ▼
┌────────────────────────────┐
│      OfflineSync (facade)  │
└──────────────┬─────────────┘
               ▼
┌────────────────────────────┐
│      OfflineSyncEngine     │  ← composition root
└──────────────┬─────────────┘
               ▼
┌────────────────────────────┐
│        SyncManager         │  ← the heart: FIFO, retries, conflicts
└──────────────┬─────────────┘
               ▼
┌────────────────────────────┐
│      QueueRepository       │  ← domain operations on the queue
└──────────────┬─────────────┘
               ▼
┌────────────────────────────┐
│      StorageProvider       │  ← abstraction
└──────────────┬─────────────┘
               ▼
┌────────────────────────────┐
│  In-memory / File / Hive / │
│   Isar / Drift / sqflite   │
└────────────────────────────┘
```

Every layer depends only on the abstraction below it. The package never reaches
across boundaries to touch storage or transport directly.

### Source layout

```
lib/
└── src/
    ├── core/         # OfflineSync facade, engine, config
    ├── models/       # SyncJob, status, method, response
    ├── storage/      # StorageProvider + in-memory / file implementations
    ├── repository/   # QueueRepository + impl
    ├── sync/         # SyncManager, RetryPolicy
    ├── conflict/     # ConflictResolver + strategies
    ├── network/      # SyncApiClient + http impl, ConnectivityMonitor
    ├── events/       # SyncEvent sealed hierarchy + EventBus
    ├── exceptions/   # SyncException + subclasses
    └── utils/        # Logger, IdGenerator, Mutex
```

---

## Installation

```yaml
dependencies:
  offline_sync_engine: ^1.0.0
```

---

## Quick start

```dart
import 'package:offline_sync_engine/offline_sync_engine.dart';
import 'package:path_provider/path_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final docs = await getApplicationDocumentsDirectory();

  await OfflineSync.initialize(
    config: const OfflineSyncConfig(
      maxRetries: 5,
      retryDelay: Duration(seconds: 2),
      autoSync: true,
      syncOnConnectivity: true,
      loggingEnabled: false,
      strategy: ConflictStrategy.lastWriteWins,
    ),
    storage: FileStorageProvider(path: '${docs.path}/offline_sync_queue.json'),
    apiClient: HttpSyncClient(
      baseUrl: Uri.parse('https://api.example.com'),
      defaultHeaders: {'authorization': 'Bearer $token'},
    ),
  );

  runApp(const MyApp());
}
```

### Queue a job

```dart
await OfflineSync.enqueue(
  method: HttpMethod.post,
  endpoint: '/orders',
  payload: order.toJson(),
);
```

If `autoSync` is on (default), the engine attempts to send it immediately when
online and persists it for retry when offline.

### Manual sync

```dart
await OfflineSync.sync();
```

### Observe events

```dart
OfflineSync.events.listen((event) {
  switch (event) {
    JobQueued(:final job)     => debugPrint('queued ${job.id}'),
    // JobSucceeded carries the completing response — server-assigned ids /
    // URLs are right there, no follow-up read needed.
    JobSucceeded(:final job, :final response) =>
      debugPrint('ok ${job.id} → ${response.body}'),
    JobFailed(:final job, :final willRetry) =>
      debugPrint('fail ${job.id} (${job.failureReason?.name}) retry=$willRetry'),
    ConflictDetected(:final job) =>
      debugPrint('conflict ${job.id}'),
    FailedJobsRequeued(:final count) =>
      debugPrint('re-armed $count failed jobs'),
    ConnectivityRestored()    => debugPrint('online'),
    ConnectivityLost()        => debugPrint('offline'),
    _ => null, // SyncStarted/Completed/Paused/Resumed, JobPaused/Resumed/Cancelled…
  }
});
```

The `SyncEvent` hierarchy is sealed — a `switch` is exhaustive over every
event type the engine emits.

`JobSucceeded.response` is the building block for **chained dependent
jobs**: listen for an upload's success, read the hosted URL from
`response.body`, then enqueue the record-create that references it. The
SyncStore example implements exactly this flow.

### Inspect & manage the queue

```dart
final pending = await OfflineSync.pendingJobs();
final failed  = await OfflineSync.failedJobs();
final all     = await OfflineSync.allJobs();

await OfflineSync.remove(jobId);       // delete one job
await OfflineSync.clear();             // drop the whole queue
await OfflineSync.retryFailed();       // re-arm failed jobs + sync
```

### Pause / resume / stop — global and per-job

```dart
await OfflineSync.pause();             // persistent gate…
await OfflineSync.resume();            // …until resumed
await OfflineSync.stop();              // abort the in-flight run only;
                                       // the next sync() starts fresh

await OfflineSync.pauseJob(jobId);     // skip one job until resumed
await OfflineSync.resumeJob(jobId);
await OfflineSync.cancelJob(jobId);    // never runs; kept for auditability
```

---

## Configuration

| Field                    | Default               | Description                                                        |
| ------------------------ | --------------------- | ------------------------------------------------------------------ |
| `maxRetries`             | `5`                   | Max retries after the initial attempt.                             |
| `retryDelay`             | `Duration(seconds:2)` | Base for exponential backoff.                                      |
| `autoSync`               | `true`                | Trigger sync after `enqueue` / resume / reconnect.                 |
| `syncOnConnectivity`     | `true`                | Trigger sync when network is restored.                             |
| `loggingEnabled`         | `false`               | Print sync activity to stdout (`ConsoleLogger`).                   |
| `strategy`               | `lastWriteWins`       | Built-in conflict strategy (ignored if `conflictResolver` is set). |
| `conflictResolver`       | `null`                | Custom `ConflictResolver` — takes precedence over `strategy`.      |
| `retryClassifier`        | `DefaultRetryClassifier()` | Decides which `FailureReason`s auto-retry (see below).        |
| `retryFailedOnReconnect` | `true`                | Re-arm network-failed jobs when connectivity returns.              |
| `authRefresher`          | `null`                | Token-refresh hook for 401s (see below).                           |

### Retry schedule

`delay = retryDelay * 2^retryCount`. With defaults:

| Retry | Delay |
| ----- | ----- |
| 1     | 2s    |
| 2     | 4s    |
| 3     | 8s    |
| 4     | 16s   |
| 5     | 32s   |

After exhausting `maxRetries`, the job's status becomes `SyncJobStatus.failed`
and a `JobFailed(willRetry: false)` event is emitted.

---

## Failure classification & recovery

Every failure is classified into a `FailureReason`, stored on the job, and
run through the `RetryClassifier` — retrying a 400 forever is pointless;
retrying a 503 is exactly right. The default policy:

| Reason                       | Auto-retry?                          |
| ---------------------------- | ------------------------------------ |
| `noConnection`, `timeout`    | ✅ + re-armed automatically on reconnect |
| `serverError` (5xx), `rateLimited` (429) | ✅                       |
| `unauthorized` (401)         | ❌ — unless an `AuthRefresher` is configured |
| `forbidden`, `notFound`, `validation`, `conflict`, `unknown` | ❌ — needs intervention |

Swap the policy with `retryClassifier:` (e.g.
`CallbackRetryClassifier((reason) => ...)`).

**Reconnect recovery**: when the device comes back online, jobs that failed
with `noConnection`/`timeout` are reset to pending with a zeroed retry
counter and synced — the failure's cause is gone, so the budget restarts.
Everything else stays failed until you call:

```dart
await OfflineSync.retryFailed();                       // re-arm everything
await OfflineSync.retryFailed(onlyReasons: {FailureReason.serverError});
```

**401s and token refresh**: configure an `AuthRefresher` and the engine
calls `refresh()` on any `unauthorized` failure. If it returns `true`, the
same request retries once *without* consuming its retry budget (at most one
refresh attempt per run — a persistently-401ing server fails cleanly).

```dart
class MyRefresher implements AuthRefresher {
  @override
  Future<bool> refresh() async => await myAuth.renewTokens();
}
```

---

## Payload formats: JSON, form, multipart

`enqueue` takes an optional `format`:

```dart
// application/x-www-form-urlencoded
await OfflineSync.enqueue(
  method: HttpMethod.post,
  endpoint: '/token',
  format: SyncPayloadFormat.formUrlEncoded,
  payload: {'grant_type': 'password', 'username': u, 'password': p},
);

// multipart/form-data with a file part
await OfflineSync.enqueue(
  method: HttpMethod.post,
  endpoint: '/files/upload',
  format: SyncPayloadFormat.multipart,
  payload: {
    'caption': 'Q3 report',                    // text field
    'file': SyncFileRef(                       // file part
      path: '/…/report.pdf',
      sha256: digest,                          // optional integrity check
    ),
  },
);
```

`SyncFileRef` persists only the **path** — bytes are streamed from disk at
send time (no whole-file-in-RAM, no queue bloat). A missing file or SHA-256
mismatch fails the job with `FailureReason.validation` (non-retryable).

---

## Storage providers

### Bundled

| Provider                  | Persistent | Web  | Use case                                              |
| ------------------------- | ---------- | ---- | ----------------------------------------------------- |
| `IsarStorageProvider`     | yes (DB)   | no   | **Recommended production default.** Real DB, indexed `getJobsByStatus`. |
| `FileStorageProvider`     | yes (JSON) | no   | Zero-dep alternative when you can't ship Isar.        |
| `InMemoryStorageProvider` | no         | yes  | Tests, web fallback, ephemeral demos.                 |

#### IsarStorageProvider

```dart
import 'package:path_provider/path_provider.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

final docs = await getApplicationDocumentsDirectory();
await OfflineSync.initialize(
  storage: IsarStorageProvider(directory: docs.path),
  apiClient: ...,
  config: ...,
);
```

Notes:

* **No codegen required from consumers.** The package ships the generated
  collection schema; you don't run `build_runner`.
* Adds `isar_flutter_libs` to your app — that brings native Isar binaries
  for Android, iOS, macOS, Windows, and Linux. Bundle-size impact is
  comparable to any local database (sqflite, Hive).
* Web is unsupported — guard with `kIsWeb` and fall back to
  `InMemoryStorageProvider`:

  ```dart
  storage: kIsWeb
    ? InMemoryStorageProvider()
    : IsarStorageProvider(directory: docs.path),
  ```

* **Android note (AGP 8+):** `isar_flutter_libs 3.1.0+1` predates AGP 8's
  required `namespace` field. If your Android build fails with
  *"Namespace not specified... in `isar_flutter_libs/android/build.gradle`"*,
  add this to your app's `android/build.gradle.kts`:

  ```kotlin
  subprojects {
      pluginManager.withPlugin("com.android.library") {
          if (project.name == "isar_flutter_libs") {
              extensions.configure<com.android.build.gradle.LibraryExtension>("android") {
                  if (namespace == null) {
                      namespace = "dev.isar.isar_flutter_libs"
                  }
              }
          }
      }
  }
  ```

  (Or the Groovy equivalent in `build.gradle`.) The example app in this repo
  already includes this snippet.

### Swap in another database

Implement `StorageProvider` against your preferred store. Sketches:

<details>
<summary>Hive</summary>

```dart
class HiveStorageProvider implements StorageProvider {
  late final Box<Map> _box;
  @override
  Future<void> initialize() async {
    await Hive.initFlutter();
    _box = await Hive.openBox<Map>('offline_sync_queue');
  }
  @override
  Future<void> saveJob(SyncJob job) => _box.put(job.id, job.toJson());
  @override
  Future<SyncJob?> getJob(String id) async {
    final raw = _box.get(id);
    return raw == null ? null : SyncJob.fromJson(Map<String, dynamic>.from(raw));
  }
  // ... etc
}
```
</details>

<details>
<summary>Isar</summary>

```dart
@collection
class SyncJobModel { /* mirror of SyncJob, plus @Id() id */ }

class IsarStorageProvider implements StorageProvider {
  late final Isar _isar;
  @override
  Future<void> initialize() async {
    _isar = await Isar.open([SyncJobModelSchema]);
  }
  // ... map SyncJob ↔ SyncJobModel and implement the contract
}
```
</details>

<details>
<summary>sqflite / Drift</summary>

Same pattern: define a `sync_jobs` table, map rows ↔ `SyncJob`, implement the
nine `StorageProvider` methods, pass the instance to `OfflineSync.initialize`.
</details>

---

## Network providers

The package ships `HttpSyncClient` (built on `package:http`) as a sensible
default. Plug in your own transport by implementing `SyncApiClient`:

```dart
class DioSyncClient implements SyncApiClient {
  final Dio dio;
  DioSyncClient(this.dio);
  @override
  Future<SyncResponse> execute(SyncJob job) async {
    try {
      final res = await dio.request(
        job.endpoint,
        data: job.payload,
        options: Options(
          method: job.method.wireName,
          headers: job.headers,
          validateStatus: (_) => true,
        ),
      );
      if (res.statusCode! >= 200 && res.statusCode! < 300) {
        return SyncResponse.success(statusCode: res.statusCode, body: res.data);
      }
      if (res.statusCode == 409) {
        return SyncResponse.conflict(
          statusCode: 409,
          serverState: res.data is Map<String, dynamic>
              ? res.data as Map<String, dynamic>
              : null,
        );
      }
      return SyncResponse.failure(
        error: 'HTTP ${res.statusCode}',
        statusCode: res.statusCode,
      );
    } catch (e) {
      return SyncResponse.failure(error: e.toString());
    }
  }
}
```

Same pattern works for Chopper, GraphQL clients, gRPC, REST-over-WebSocket, etc.

---

## Conflict resolution

When `SyncApiClient` returns a `SyncResponse.conflict(serverState: ...)`, the
configured strategy decides:

| Strategy          | Decision                                                              |
| ----------------- | --------------------------------------------------------------------- |
| `lastWriteWins`   | Compares `serverState['updatedAt']` vs `job.updatedAt`; newer wins.   |
| `serverWins`      | Drop the local job; mark as success (no longer needed).               |
| `clientWins`      | Retry the job (counts against the retry budget).                      |

Implement `ConflictResolver` for custom rules.

---

## Exception hierarchy

All package exceptions extend the sealed `SyncException`:

- `StorageException`  — persistence failure
- `NetworkException`  — transport failure
- `ConflictException` — unresolvable conflict
- `SyncStateException`— misuse (e.g. enqueue before initialize)

```dart
try {
  await OfflineSync.enqueue(...);
} on SyncException catch (e) {
  // uniform handling
}
```

---

## Threading & re-entrancy

`SyncManager.sync()` is guarded by a mutex — concurrent calls return
immediately while one loop is in flight. Jobs are processed strictly
one-at-a-time in FIFO order.

---

## Security considerations

### Queued data is stored in plaintext

Everything you pass to `enqueue` — the `payload` **and** the `headers` — is
persisted verbatim to disk (Isar database or JSON file) until the job
completes. A queued job can sit on disk for hours or days while the device
is offline. Neither bundled storage provider encrypts at rest.

Two consequences:

**1. Don't bake auth tokens into jobs.** Avoid this:

```dart
// ❌ Token is written to disk and is probably expired by replay time anyway.
await OfflineSync.enqueue(
  method: HttpMethod.post,
  endpoint: '/orders',
  headers: {'authorization': 'Bearer $accessToken'},
  payload: order.toJson(),
);
```

Instead, inject credentials at **execute time**, when the request actually
goes out:

```dart
// ✅ Token is read fresh on every attempt — never persisted, never stale.
await OfflineSync.initialize(
  apiClient: HttpSyncClient(
    baseUrl: Uri.parse('https://api.example.com'),
    defaultHeaders: {}, // static headers only
  ),
  ...
);
```

For dynamic tokens, wrap the client:

```dart
class AuthedClient implements SyncApiClient {
  AuthedClient(this._inner, this._tokenStore);
  final SyncApiClient _inner;
  final TokenStore _tokenStore;

  @override
  Future<SyncResponse> execute(SyncJob job) {
    final token = _tokenStore.currentAccessToken;
    return _inner.execute(job.copyWith(
      headers: {...?job.headers, 'authorization': 'Bearer $token'},
    ));
  }
}
```

Pair this with an `AuthRefresher` in `OfflineSyncConfig` so a 401 triggers
a token refresh and a free retry.

**2. Sensitive payloads need an encrypting provider.** If queued payloads
contain regulated data (health, financial, PII under GDPR/HIPAA), implement
`StorageProvider` over an encrypted store (e.g. SQLCipher via `sqflite_sqlcipher`,
or encrypt the JSON blob with a key from `flutter_secure_storage` before
handing it to `FileStorageProvider`-style persistence). The engine only
sees the `StorageProvider` interface — encryption is invisible to it.

### File uploads reference paths, not bytes

`SyncFileRef` persists only the file *path*. The bytes are read at send
time, which means the file must remain readable (and unchanged, if you use
`sha256`) until the job completes. Don't queue uploads from temp
directories the OS may purge.

---

## Web support

`IsarStorageProvider` and `FileStorageProvider` use `dart:io` and are not
available on web (`IsarStorageProvider` resolves to a throwing stub via
conditional export). Multipart file uploads also need the filesystem. For
web, use `InMemoryStorageProvider` or implement `StorageProvider` against
IndexedDB.

Everything else (`HttpSyncClient` JSON/form, `ConnectivityPlusMonitor`, the
engine itself) works on web.

### Base-URL semantics

`HttpSyncClient` joins `baseUrl` and endpoint by **concatenation**
(Dio-style): base `https://host/api/v1` + endpoint `/users` →
`https://host/api/v1/users`. Path prefixes in the base are always kept.
Endpoints starting with `http(s)://` bypass the base entirely — handy for
one-off requests to other hosts.

---

## Example app — SyncStore

`example/` contains **SyncStore**, a production-style inventory management
app that demonstrates every engine capability against real public APIs
(Platzi Fake Store + postman-echo): offline CRUD with chained image
uploads, a queue inspector with per-job controls, a live sync timeline,
real login with `AuthRefresher` recovery, conflict-strategy and
retry-classifier labs, and live engine re-configuration.

```bash
cd example
flutter pub get
flutter run -d <device>
```

See `example/README.md` for guided demo scenarios (offline creation,
retry exhaustion → automatic recovery, 401 → token refresh, conflicts…).

---

## Testing your integration

The package ships test doubles:

- `FakeConnectivityMonitor` — push online/offline transitions from your test.
- `InMemoryStorageProvider` — ephemeral storage.

Combined with a hand-rolled `FakeApiClient` (see `test/support/fake_api_client.dart`)
you can drive the full engine in pure-Dart unit tests with no platform
dependencies.

```dart
test('queues while offline, flushes when online', () async {
  final api = FakeApiClient()..respondWith((_) => const SyncResponse.success());
  final monitor = FakeConnectivityMonitor(initiallyOnline: false);

  await OfflineSync.initialize(
    config: const OfflineSyncConfig(retryDelay: Duration.zero),
    storage: InMemoryStorageProvider(),
    connectivity: monitor,
    apiClient: api,
  );

  await OfflineSync.enqueue(
    method: HttpMethod.post, endpoint: '/x', payload: {});
  expect((await OfflineSync.pendingJobs()).length, 1);

  monitor.setOnline(true);
  await Future.delayed(const Duration(milliseconds: 50));
  expect((await OfflineSync.pendingJobs()).length, 0);
});
```

---

## License

MIT — see [`LICENSE`](LICENSE). Copyright (c) 2026 Ravi Gajjar.
