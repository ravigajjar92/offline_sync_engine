import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

import '../../core/snack.dart';
import '../../core/theme.dart';
import '../../shared/engine_service.dart';
import '../../shared/event_log.dart';
import '../product/product_providers.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  @override
  Widget build(BuildContext context) {
    final engineAsync = ref.watch(engineServiceProvider);
    final rebuilding = engineAsync.isLoading;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings & Sync Lab')),
      body: AbsorbPointer(
        absorbing: rebuilding,
        child: Opacity(
          opacity: rebuilding ? 0.5 : 1,
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: const [
              _AuthCard(),
              SizedBox(height: 12),
              _EngineConfigCard(),
              SizedBox(height: 12),
              _LabCard(),
              SizedBox(height: 12),
              _FailureSimulatorCard(),
              SizedBox(height: 12),
              _MaintenanceCard(),
              SizedBox(height: 12),
              _AboutCard(),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Auth ────────────────────────────────────────────────────────────────

class _AuthCard extends ConsumerWidget {
  const _AuthCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = ref.watch(tokenStoreProvider);
    final bundle = ref.watch(engineServiceProvider).valueOrNull;

    return ListenableBuilder(
      listenable: tokens,
      builder: (context, _) => Card(
        child: Column(
          children: [
            ListTile(
              dense: true,
              leading: Icon(
                tokens.isLoggedIn
                    ? (tokens.isCorrupted
                        ? Icons.gpp_bad_outlined
                        : Icons.verified_user_outlined)
                    : Icons.person_off_outlined,
                color: tokens.isLoggedIn
                    ? (tokens.isCorrupted
                        ? StatusPalette.pending
                        : StatusPalette.success)
                    : Colors.grey,
              ),
              title: Text(tokens.isLoggedIn
                  ? 'Logged in as ${tokens.email ?? '—'}'
                  : 'Not logged in'),
              subtitle: Text(
                tokens.isLoggedIn
                    ? (tokens.isCorrupted
                        ? 'Access token EXPIRED (forced) — next request '
                            'will 401 and trigger the AuthRefresher'
                        : 'Access token valid — injected at execute time')
                    : 'Login to demo the 401 → refresh → retry flow',
                style: const TextStyle(fontSize: 11.5),
              ),
              trailing: tokens.isLoggedIn
                  ? TextButton(
                      onPressed: tokens.clear, child: const Text('Logout'))
                  : TextButton(
                      onPressed: () => context.push('/login'),
                      child: const Text('Login')),
            ),
            if (tokens.isLoggedIn) ...[
              const Divider(height: 0),
              ListTile(
                dense: true,
                leading: const Icon(Icons.timer_off_outlined),
                title: const Text('Force token expiry'),
                subtitle: const Text(
                    'Corrupts the access token so the next authenticated '
                    'request returns 401',
                    style: TextStyle(fontSize: 11.5)),
                onTap: () {
                  tokens.corruptAccessToken();
                  Snack.warning(context, 'Access token corrupted');
                },
              ),
              const Divider(height: 0),
              ListTile(
                dense: true,
                leading: const Icon(Icons.badge_outlined),
                title: const Text('Fetch protected profile (queued GET)'),
                subtitle: const Text(
                    'Enqueues GET /auth/profile. With an expired token: '
                    '401 → AuthRefresher refreshes → free retry succeeds. '
                    'Watch it in the Timeline.',
                    style: TextStyle(fontSize: 11.5)),
                onTap: bundle == null
                    ? null
                    : () async {
                        await bundle.engine.enqueue(
                          method: HttpMethod.get,
                          endpoint: '/auth/profile',
                        );
                        if (context.mounted) {
                          Snack.info(
                              context, 'Profile fetch queued — see Timeline');
                        }
                      },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ─── Engine config (live reinit) ─────────────────────────────────────────

class _EngineConfigCard extends ConsumerStatefulWidget {
  const _EngineConfigCard();

  @override
  ConsumerState<_EngineConfigCard> createState() => _EngineConfigCardState();
}

class _EngineConfigCardState extends ConsumerState<_EngineConfigCard> {
  late EngineSettings _draft = ref.read(engineSettingsProvider);
  bool _dirty = false;

  void _edit(EngineSettings next) => setState(() {
        _draft = next;
        _dirty = true;
      });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text('Engine configuration',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 2, 16, 4),
              child: Text(
                'Config is bound at initialize time — applying changes '
                'disposes the engine and re-initializes it. The persisted '
                'queue survives (it lives on disk).',
                style: TextStyle(fontSize: 11.5, color: Colors.black54),
              ),
            ),
            ListTile(
              dense: true,
              title: Text('Max retries: ${_draft.maxRetries}'),
              subtitle: Slider(
                value: _draft.maxRetries.toDouble(),
                min: 0,
                max: 10,
                divisions: 10,
                label: '${_draft.maxRetries}',
                onChanged: (v) =>
                    _edit(_draft.copyWith(maxRetries: v.round())),
              ),
            ),
            ListTile(
              dense: true,
              title: Text(
                  'Base retry delay: ${_draft.retryDelay.inMilliseconds} ms'),
              subtitle: Slider(
                value: _draft.retryDelay.inMilliseconds.toDouble(),
                min: 100,
                max: 5000,
                divisions: 49,
                label: '${_draft.retryDelay.inMilliseconds} ms',
                onChanged: (v) => _edit(_draft.copyWith(
                    retryDelay: Duration(milliseconds: v.round()))),
              ),
            ),
            SwitchListTile(
              dense: true,
              title: const Text('Auto sync'),
              subtitle: const Text(
                  'Sync after enqueue / resume / reconnect automatically',
                  style: TextStyle(fontSize: 11.5)),
              value: _draft.autoSync,
              onChanged: (v) => _edit(_draft.copyWith(autoSync: v)),
            ),
            SwitchListTile(
              dense: true,
              title: const Text('Sync on connectivity'),
              value: _draft.syncOnConnectivity,
              onChanged: (v) =>
                  _edit(_draft.copyWith(syncOnConnectivity: v)),
            ),
            SwitchListTile(
              dense: true,
              title: const Text('Re-arm failed jobs on reconnect'),
              subtitle: const Text(
                  'noConnection / timeout failures → pending when back online',
                  style: TextStyle(fontSize: 11.5)),
              value: _draft.retryFailedOnReconnect,
              onChanged: (v) =>
                  _edit(_draft.copyWith(retryFailedOnReconnect: v)),
            ),
            SwitchListTile(
              dense: true,
              title: const Text('Engine console logging'),
              value: _draft.loggingEnabled,
              onChanged: (v) => _edit(_draft.copyWith(loggingEnabled: v)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: FilledButton.icon(
                onPressed: !_dirty
                    ? null
                    : () async {
                        await ref
                            .read(engineSettingsProvider.notifier)
                            .apply(_draft);
                        setState(() => _dirty = false);
                        if (context.mounted) {
                          Snack.success(context,
                              'Engine re-initialized with new config');
                        }
                      },
                icon: const Icon(Icons.restart_alt),
                label: const Text('Apply (dispose + re-initialize engine)'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Lab: classifier / conflicts / sha256 / flakiness ────────────────────

class _LabCard extends ConsumerWidget {
  const _LabCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lab = ref.watch(labSettingsProvider);
    final bundle = ref.watch(engineServiceProvider).valueOrNull;

    return ListenableBuilder(
      listenable: lab,
      builder: (context, _) => Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text('Sync Lab',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 2, 16, 4),
              child: Text(
                'These knobs feed delegating RetryClassifier / '
                'ConflictResolver instances — behavior changes instantly, '
                'no engine rebuild.',
                style: TextStyle(fontSize: 11.5, color: Colors.black54),
              ),
            ),
            SwitchListTile(
              dense: true,
              title: const Text('Aggressive retry classifier'),
              subtitle: const Text(
                  'Custom RetryClassifier: retry EVERY failure reason, even '
                  'validation and unauthorized',
                  style: TextStyle(fontSize: 11.5)),
              value: lab.aggressiveRetries,
              onChanged: (v) => lab.aggressiveRetries = v,
            ),
            SwitchListTile(
              dense: true,
              title: const Text('SHA-256 file integrity'),
              subtitle: const Text(
                  'Attach a hash to image uploads; a modified file fails '
                  'with validation',
                  style: TextStyle(fontSize: 11.5)),
              value: lab.sha256Enabled,
              onChanged: (v) => lab.sha256Enabled = v,
            ),
            SwitchListTile(
              dense: true,
              title: const Text('Inject 50% flakiness'),
              subtitle: const Text(
                  'Half of outbound requests fail with a simulated 500 — '
                  'watch retries/backoff live',
                  style: TextStyle(fontSize: 11.5)),
              value: lab.flakeRate > 0,
              onChanged: (v) => lab.flakeRate = v ? 0.5 : 0.0,
            ),
            const Divider(height: 8),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text('Conflict resolution (409)',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: SegmentedButton<ConflictStrategy>(
                segments: const [
                  ButtonSegment(
                      value: ConflictStrategy.lastWriteWins,
                      label: Text('lastWrite', style: TextStyle(fontSize: 11))),
                  ButtonSegment(
                      value: ConflictStrategy.serverWins,
                      label: Text('server', style: TextStyle(fontSize: 11))),
                  ButtonSegment(
                      value: ConflictStrategy.clientWins,
                      label: Text('client', style: TextStyle(fontSize: 11))),
                ],
                selected:
                    lab.manualConflicts ? {} : {lab.conflictStrategy},
                emptySelectionAllowed: true,
                onSelectionChanged: (s) {
                  if (s.isNotEmpty) lab.conflictStrategy = s.first;
                },
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 2, 16, 0),
              child: Text(
                'serverWins closes the job as completed · clientWins retries '
                'until the budget is exhausted · lastWriteWins compares '
                'updatedAt timestamps',
                style: TextStyle(fontSize: 10.5, color: Colors.black54),
              ),
            ),
            SwitchListTile(
              dense: true,
              title: const Text('Manual resolution (custom resolver)'),
              subtitle: const Text(
                  'Resolver returns ConflictDecision.manual — job parks in '
                  'CONFLICT status for the app to handle',
                  style: TextStyle(fontSize: 11.5)),
              value: lab.manualConflicts,
              onChanged: (v) => lab.manualConflicts = v,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: OutlinedButton.icon(
                onPressed: bundle == null
                    ? null
                    : () async {
                        await bundle.engine.enqueue(
                          method: HttpMethod.post,
                          endpoint: 'https://postman-echo.com/status/409',
                          payload: {'demo': 'conflict'},
                        );
                        if (context.mounted) {
                          Snack.info(context,
                              'Conflict job queued — watch Queue + Timeline');
                        }
                      },
                icon: const Icon(Icons.call_split),
                label: const Text('Simulate conflict (POST → 409)'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Failure simulator ───────────────────────────────────────────────────

class _FailureSimulatorCard extends ConsumerWidget {
  const _FailureSimulatorCard();

  static const _codes = <(int, String, String)>[
    (400, 'validation', 'no retries'),
    (401, 'unauthorized', 'refresh or fail'),
    (403, 'forbidden', 'no retries'),
    (404, 'notFound', 'no retries'),
    (429, 'rateLimited', 'retries'),
    (500, 'serverError', 'retries'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bundle = ref.watch(engineServiceProvider).valueOrNull;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Failure simulator',
                style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            const Text(
              'Each button queues one POST to postman-echo.com/status/{code}. '
              'Watch how the classifier treats each FailureReason — '
              'retryable ones back off, permanent ones fail on attempt 1. '
              'For noConnection: turn off Wi-Fi and tap any button.',
              style: TextStyle(fontSize: 11.5, color: Colors.black54),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (code, reason, note) in _codes)
                  ActionChip(
                    avatar: Text('$code',
                        style: const TextStyle(
                            fontSize: 10, fontWeight: FontWeight.bold)),
                    label: Text('$reason ($note)',
                        style: const TextStyle(fontSize: 11)),
                    onPressed: bundle == null
                        ? null
                        : () async {
                            await bundle.engine.enqueue(
                              method: HttpMethod.post,
                              endpoint:
                                  'https://postman-echo.com/status/$code',
                              payload: {'demo': reason},
                            );
                            if (context.mounted) {
                              Snack.info(context, 'HTTP $code job queued');
                            }
                          },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Maintenance ─────────────────────────────────────────────────────────

class _MaintenanceCard extends ConsumerWidget {
  const _MaintenanceCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bundle = ref.watch(engineServiceProvider).valueOrNull;

    return Card(
      child: Column(
        children: [
          ListTile(
            dense: true,
            leading: const Icon(Icons.delete_outline, color: Colors.red),
            title: const Text('Clear queue'),
            onTap: bundle == null
                ? null
                : () async {
                    await bundle.engine.clear();
                    if (context.mounted) {
                      Snack.warning(context, 'Queue cleared');
                    }
                  },
          ),
          const Divider(height: 0),
          ListTile(
            dense: true,
            leading: const Icon(Icons.playlist_remove),
            title: const Text('Clear logs & timeline'),
            onTap: () {
              ref.read(eventLogProvider.notifier).clear();
              Snack.info(context, 'Logs cleared');
            },
          ),
          const Divider(height: 0),
          ListTile(
            dense: true,
            leading: const Icon(Icons.restore, color: Colors.red),
            title: const Text('Reset demo'),
            subtitle: const Text(
                'Clear queue + logs + local product cache, then refetch',
                style: TextStyle(fontSize: 11.5)),
            onTap: bundle == null
                ? null
                : () async {
                    await bundle.engine.clear();
                    ref.read(eventLogProvider.notifier).clear();
                    await ref.read(productCacheProvider).clear();
                    await ref.read(productRepositoryProvider)?.refresh();
                    if (context.mounted) Snack.success(context, 'Demo reset');
                  },
          ),
        ],
      ),
    );
  }
}

class _AboutCard extends StatelessWidget {
  const _AboutCard();

  @override
  Widget build(BuildContext context) {
    return const Card(
      child: Padding(
        padding: EdgeInsets.all(14),
        child: Text(
          'SyncStore — reference app for the offline_sync_engine package.\n\n'
          'Backends: api.escuelajs.co (Platzi Fake Store: products, auth, '
          'file upload) and postman-echo.com (status-code simulator). '
          'All requests are real; nothing is mocked.',
          style: TextStyle(fontSize: 12, height: 1.45),
        ),
      ),
    );
  }
}
