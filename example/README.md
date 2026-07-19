# SyncStore — offline_sync_engine reference app

A production-style **inventory management** app demonstrating every
capability of the `offline_sync_engine` package against real public APIs.
Create products with photos, go offline, watch the queue persist, reconnect,
and watch everything synchronize — with full visibility into every job,
retry, and failure.

**Backends (all real, nothing mocked):**

- [Platzi Fake Store API](https://fakeapi.platzi.com) — products CRUD,
  multipart file upload, and a real auth flow (login / refresh / protected
  profile). Note: it's a shared fake store that resets periodically.
- [postman-echo.com](https://postman-echo.com) — exact-status-code simulator
  for the failure lab (400/401/403/404/409/429/500).

## Run it

```bash
cd example
flutter pub get
flutter run -d <device>    # macos, chrome, android emulator, iphone…
```

Web note: images and Isar persistence are unavailable on web (`dart:io`) —
the app falls back to in-memory storage with image features hidden.

## Tabs

| Tab | What it demonstrates |
| --- | --- |
| **Products** | GET list, search & status filters, pull-to-refresh with an error banner, per-product sync badges, product details, add/edit with camera/gallery image, PATCH rename, DELETE with confirm |
| **Dashboard** | All 8 job statuses as live counters, recoverable vs permanent failure taxonomy, queue size / avg attempts / last sync, retry-failed action |
| **Queue** | Queue Inspector: per-job method, endpoint, status, failure reason, `Attempt N/M`, expandable payload/headers/response/retry-history, per-job pause / resume / cancel / remove |
| **Settings** | Login + AuthRefresher demos, live engine re-configuration (dispose → re-initialize), Sync Lab (classifier / conflict strategy / SHA-256 / flakiness), failure simulator, maintenance |

Plus the **Sync Timeline** (Dashboard → timeline icon): a chronological
feed of every engine event, including connectivity transitions.

## Demo scenarios

### 1 — Online CRUD
Create, edit, rename (PATCH), and delete products while online. Each action
appears in the queue momentarily and completes.

### 2 — Offline creation with image (chained jobs)
1. Turn off Wi-Fi. The banner goes red.
2. Add a product with a photo. The card shows **Uploading image**.
3. Open Queue: only the **upload** job waits — the create job *cannot exist
   yet* because it needs the URL from the upload's response.
4. Turn Wi-Fi on. Watch the Timeline: upload completes → the create job is
   enqueued automatically with the returned URL (`JobSucceeded.response`) →
   product flips to **Synced** with a server id.

### 3 — Offline edit / 4 — Offline delete
Same flow with PUT and DELETE. Deleting a never-synced product purges its
queued jobs instead (nothing to tell the server).

### 5 — Retry exhaustion and automatic recovery
1. Offline, add a product. With auto-sync on, the engine retries with
   exponential backoff until the budget is exhausted → **Failed
   (noConnection)** — visible in Queue with attempt counts.
2. Reconnect. The engine re-arms recoverable failures automatically
   (`retryFailedOnReconnect`), resets the counter, and syncs. No user
   action.

### 6 — Mixed queue
Queue several creates/edits/deletes offline; reconnect and watch strict
FIFO execution in the Timeline.

### Auth: 401 → refresh → free retry
1. Settings → Login (`john@mail.com` / `changeme` — Platzi's public demo
   account).
2. Tap **Force token expiry**, then **Fetch protected profile**.
3. Timeline shows: 401 → AuthRefresher exchanges the refresh token → the
   request retries once *without* consuming its retry budget → succeeds.

Tokens are injected at **execute time** by a custom `SyncApiClient` wrapper
(`AuthedApiClient`) — queued jobs on disk never contain credentials (see
the package README's Security section).

### Conflicts (409)
Settings → Sync Lab: pick a strategy, then **Simulate conflict**:
- `serverWins` → job closes as completed
- `clientWins` → retries until the budget is exhausted
- `lastWriteWins` → compares `updatedAt` timestamps
- **Manual** (a custom `ConflictResolver`) → job parks in **CONFLICT**
  status — visible in the Queue Inspector

### Failure classification
Settings → Failure simulator: one button per status code. Permanent reasons
(400/403/404) fail on attempt 1; retryable ones (429/500) back off and
retry. Flip **Aggressive retry classifier** to watch a custom
`RetryClassifier` retry everything.

## Architecture

```
lib/
├── main.dart                  # bootstrap: cache + token store + lab settings
├── app.dart / router.dart / shell.dart
├── core/                      # theme, snackbars
├── shared/
│   ├── engine_service.dart    # engine lifecycle: init + live rebuild
│   ├── lab_settings.dart      # delegating RetryClassifier/ConflictResolver
│   ├── event_log.dart         # timeline + per-job response/retry history
│   ├── providers.dart         # queue, stats, connectivity, syncing state
│   └── widgets/               # 4-state connectivity banner
└── features/
    ├── auth/                  # TokenStore, PlatziAuthService,
    │                          # AuthedApiClient, PlatziAuthRefresher, login
    ├── product/               # domain model, JSON cache, chaining repository,
    │                          # list / details / form screens
    ├── dashboard/  queue/  timeline/  settings/
```

Key design points:

- **Everything flows through the engine.** Writes are `engine.enqueue(...)`;
  reads reuse `engine.apiClient`. No second HTTP stack.
- **Chained dependent jobs** are app-level: the repository listens for the
  upload's `JobSucceeded`, takes `response.body['location']`, and enqueues
  the dependent create/update. While offline, only the first link of the
  chain sits in the queue.
- **Products survive restarts** in a JSON-file cache; *pending states* are
  re-derived from the persisted queue on cold start.
- **Engine config changes** (retries, delays, autoSync…) dispose and
  re-initialize the engine live — the on-disk queue survives.

### Instance API vs static facade

This app uses the **instance API** (`OfflineSyncEngine.initialize`) because
Riverpod DI and live engine rebuilds need an object to hold. Simpler apps
can use the static facade one-to-one:

| This app | Facade equivalent |
| --- | --- |
| `OfflineSyncEngine.initialize(...)` | `OfflineSync.initialize(...)` |
| `engine.enqueue(...)` | `OfflineSync.enqueue(...)` |
| `engine.events` | `OfflineSync.events` |
| `engine.retryFailed()` | `OfflineSync.retryFailed()` |
| `engine.pauseJob(id)` … | `OfflineSync.pauseJob(id)` … |

## Tests

```bash
flutter test
```

- `product_repository_test.dart` — chained upload→create (URL + server-id
  capture), offline chain deferral, failure marking, job purge on delete,
  PATCH rename, cold-start rehydration
- `platzi_auth_test.dart` — real login/refresh round-trip (network-gated)
- `app_smoke_test.dart` — app boots, tabs navigate

Engine-driven tests use a scripted `SyncApiClient` double; tests that
exercise HTTP hit the real APIs (project convention — no mocks).

## Screenshots

> _Placeholders — capture on your device:_ Products list · offline queue ·
> Queue Inspector expanded · Timeline during scenario 2 · Settings lab.
