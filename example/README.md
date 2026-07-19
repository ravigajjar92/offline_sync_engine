# Offline CRM — `offline_sync_engine` reference app

A production-style Flutter application demonstrating how to integrate
`offline_sync_engine` into a real product. The app is a small CRM that lets
you list, create, edit, and delete customer contacts — entirely offline if
needed — and replays every queued change to the server when connectivity
returns.

Backend: [jsonplaceholder.typicode.com](https://jsonplaceholder.typicode.com)
(`GET / POST / PUT / DELETE /users`). JSONPlaceholder does not persist
writes; for demo purposes the engine treats `2xx` responses as authoritative
acknowledgements.

## Screenshots

> Drop your screenshots into `docs/screens/` and update these references.

| Contacts | Sync Dashboard | Sync Logs | Offline → Online |
| --- | --- | --- | --- |
| `docs/screens/contacts.png` | `docs/screens/dashboard.png` | `docs/screens/logs.png` | `docs/screens/sync.gif` |

## Running

```bash
cd example
flutter pub get
flutter run -d <device>     # chrome, macos, an emulator, a real device, ...
```

The app works on Android, iOS, web, macOS, Windows and Linux.

## Try the offline-first flow

1. **Launch the app** — it pulls the seed user list from JSONPlaceholder
   into the local cache.
2. **Open Settings → "Simulate online"** and turn it OFF.
3. **Go back to Contacts and create a new contact.** The card appears
   immediately with a "Pending sync" chip. The Dashboard's "Pending"
   counter ticks up.
4. **Edit a contact and delete another.** Two more pending jobs queue up.
5. **Flip "Simulate online" back ON.** Watch the Dashboard:
   - Pending → Processing → Completed
   - The Logs tab streams `POST /users succeeded`, `PUT /users/5 succeeded`,
     `DELETE /users/8 succeeded`, `Sync complete — queue empty`
6. **Turn on "Inject 50% flakiness"** to see the exponential-backoff retries
   (delays of 0.8s, 1.6s, 3.2s, 6.4s) work in real time.

## Architecture

```
lib/
├── main.dart                       # bootstrap: build singletons, wire ProviderScope
├── app.dart                        # MaterialApp + theme
├── home_shell.dart                 # bottom-nav scaffold (3 tabs)
├── toggleable_api_client.dart      # demo-only wrapper around HttpSyncClient
│
├── core/
│   ├── theme.dart                  # AppTheme + StatusPalette
│   └── snack.dart                  # snackbar helper
│
├── shared/
│   ├── providers.dart              # root providers: engine, api, connectivity, queue, stats, logs
│   └── connectivity_banner.dart    # online/offline strip below the AppBar
│
└── features/
    ├── contacts/
    │   ├── domain/contact.dart                          # Contact model + sync state
    │   ├── data/contact_repository.dart                 # all CRUD via engine.enqueue / engine.apiClient
    │   ├── providers/contact_providers.dart
    │   └── presentation/
    │       ├── contacts_page.dart
    │       ├── contact_form_page.dart
    │       └── widgets/contact_card.dart
    │
    ├── dashboard/
    │   ├── log_entry.dart
    │   └── presentation/
    │       ├── dashboard_page.dart
    │       └── widgets/{stat_card, queue_tile, log_tile}.dart
    │
    └── settings/
        └── presentation/settings_page.dart
```

### Layer responsibilities

| Layer            | Responsibility                                                                     |
| ---------------- | ---------------------------------------------------------------------------------- |
| **Domain**       | `Contact` model + `ContactSyncState` enum. No Flutter / IO dependencies.           |
| **Data**         | Local store (JSON file), REST client (`http`), repository wiring.                  |
| **Presentation** | Pages, widgets, navigation.                                                        |
| **Shared**       | Cross-cutting Riverpod providers, banners, dialogs.                                |

### Package-only repository

The example deliberately uses **only the `offline_sync_engine` package** —
no separate local database, no separate HTTP client, no `package:http`
imports, no UUID library. The repository's entire contract is satisfied by
the package surface:

| Repository operation | What it actually calls in the package |
| -------------------- | ------------------------------------- |
| `bootstrap()`        | `engine.allJobs()` to rehydrate, then `refresh()` |
| `refresh()`          | `engine.apiClient.execute(GET /users)` — reuses the engine's `SyncApiClient` |
| `create / update / delete` | `engine.enqueue(...)` — every write, online or offline |
| Sync reconciliation  | Listens to `engine.events` for `JobSucceeded` / `JobFailed` / `ConnectivityRestored` |

Persistence is delegated to the engine's queue. When you create a contact
offline, kill the app, and reopen it, the contact card is still there —
because the engine persisted the pending `POST /users` job to disk, and
`bootstrap()` reads it back at startup and reconstructs the contact from
the job payload.

The trade-off: contacts that have *already synced* to the server are not
cached locally; they're refetched on the next `refresh()`. This is honest —
the package handles the offline-write side; cached reads of synced records
are a separate concern not in scope for this package.

### State management

Plain Riverpod (no annotations / codegen). The notable providers:

| Provider                       | What it surfaces                                              |
| ------------------------------ | ------------------------------------------------------------- |
| `offlineSyncEngineProvider`    | Singleton `OfflineSyncEngine`                                 |
| `toggleableApiClientProvider`  | Wrapped client used by the offline-simulation switch          |
| `connectivityProvider`         | `Stream<bool>` of online state                                |
| `queueProvider`                | Live `List<SyncJob>` (updates on every event)                 |
| `statisticsProvider`           | Roll-up counters used by stat cards                           |
| `logsProvider`                 | Ring buffer of activity log entries                           |
| `contactRepositoryProvider`    | Domain-level CRUD                                             |
| `contactsProvider`             | Live `List<Contact>`                                          |
| `isOnlineProvider`             | Convenience read of `connectivityProvider`                    |

## Platform configuration

These were added on top of the default `flutter create` scaffolding so the
app can make real HTTP calls everywhere:

- **Android** — `INTERNET` + `ACCESS_NETWORK_STATE` in `android/app/src/main/AndroidManifest.xml`.
- **macOS** — `com.apple.security.network.client` in both `DebugProfile.entitlements` and `Release.entitlements`.
- **Web** — falls back to `InMemoryStorageProvider` (no `dart:io` filesystem).

## Tests

The package-level test suite covers the engine itself (queue, retry,
sync, connectivity, conflict, persistence, events). For example-app-level
tests, the same patterns apply — every collaborator is injected via a
Riverpod override.
