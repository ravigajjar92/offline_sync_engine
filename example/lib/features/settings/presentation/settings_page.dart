import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/snack.dart';
import '../../../core/theme.dart';
import '../../../shared/providers.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  Future<void> _enqueueFormDemo(BuildContext context, WidgetRef ref) async {
    final engine = ref.read(offlineSyncEngineProvider);
    await engine.enqueue(
      method: HttpMethod.post,
      // Absolute URL — HttpSyncClient bypasses baseUrl for `http(s)://` paths.
      endpoint: 'https://postman-echo.com/post',
      format: SyncPayloadFormat.formUrlEncoded,
      payload: {
        'grant_type': 'password',
        'username': 'demo@example.com',
        'password': 'super secret / shh',
        'ts': DateTime.now().toIso8601String(),
      },
    );
    if (context.mounted) {
      Snack.info(context, 'Form-urlencoded job queued — see Dashboard');
    }
  }

  Future<void> _enqueueMultipartDemo(
      BuildContext context, WidgetRef ref) async {
    if (kIsWeb) {
      Snack.warning(context, 'Multipart demo needs filesystem (not on web)');
      return;
    }
    final engine = ref.read(offlineSyncEngineProvider);

    // Write a small text file in the app's docs dir so the engine has
    // something to stream. In a real app this would be a user-picked photo,
    // document, etc.
    final docs = await getApplicationDocumentsDirectory();
    final file = File('${docs.path}/sample_upload.txt')
      ..writeAsStringSync(
        'Hello from offline_sync_engine!\n'
        'Generated at: ${DateTime.now().toIso8601String()}\n',
      );

    await engine.enqueue(
      method: HttpMethod.post,
      // Platzi's fake API accepts real multipart uploads.
      endpoint: 'https://api.escuelajs.co/api/v1/files/upload',
      format: SyncPayloadFormat.multipart,
      payload: {
        // Platzi inspects the `file` field name specifically.
        'file': SyncFileRef(path: file.path),
      },
    );
    if (context.mounted) {
      Snack.info(context, 'Multipart upload queued — see Dashboard');
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.watch(toggleableApiClientProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Card(
            child: SwitchListTile(
              secondary: const Icon(Icons.bug_report_outlined),
              title: const Text('Inject 50% flakiness'),
              subtitle: const Text(
                'Half of all online requests fail with a fake 500. Useful for '
                'watching the exponential-backoff retries in action.',
              ),
              value: api.flakeRate > 0,
              onChanged: (v) {
                setState(() => api.flakeRate = v ? 0.5 : 0.0);
              },
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.play_arrow),
                  title: const Text('Sync now'),
                  subtitle: const Text('Process every pending job immediately.'),
                  onTap: () async {
                    await ref.read(offlineSyncEngineProvider).sync();
                    if (context.mounted) Snack.info(context, 'Sync triggered');
                  },
                ),
                const Divider(height: 0),
                ListTile(
                  leading: const Icon(Icons.pause),
                  title: const Text('Pause sync'),
                  subtitle: const Text('Suspend processing without losing the queue.'),
                  onTap: () async {
                    await ref.read(offlineSyncEngineProvider).pause();
                    if (context.mounted) Snack.info(context, 'Sync paused');
                  },
                ),
                const Divider(height: 0),
                ListTile(
                  leading: const Icon(Icons.fast_forward),
                  title: const Text('Resume sync'),
                  onTap: () async {
                    await ref.read(offlineSyncEngineProvider).resume();
                    if (context.mounted) Snack.info(context, 'Sync resumed');
                  },
                ),
                const Divider(height: 0),
                ListTile(
                  leading: const Icon(Icons.replay,
                      color: StatusPalette.processing),
                  title: const Text('Retry failed jobs'),
                  subtitle: const Text(
                      'Resets every failed job to pending and triggers sync. '
                      'Useful when an outage is resolved manually.'),
                  onTap: () async {
                    final n =
                        await ref.read(offlineSyncEngineProvider).retryFailed();
                    if (context.mounted) {
                      Snack.info(
                          context,
                          n == 0
                              ? 'No failed jobs to retry'
                              : 'Re-armed $n failed job${n == 1 ? '' : 's'}');
                    }
                  },
                ),
                const Divider(height: 0),
                ListTile(
                  leading: const Icon(Icons.delete_outline, color: Colors.red),
                  title: const Text('Clear queue',
                      style: TextStyle(color: Colors.red)),
                  subtitle: const Text(
                      'Discard every queued job. Local data is kept intact.'),
                  onTap: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: const Text('Clear queue?'),
                        content: const Text(
                            'All pending jobs will be removed without being sent.'),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.of(context).pop(false),
                              child: const Text('Cancel')),
                          FilledButton.tonal(
                              onPressed: () => Navigator.of(context).pop(true),
                              child: const Text('Clear')),
                        ],
                      ),
                    );
                    if (ok != true) return;
                    await ref.read(offlineSyncEngineProvider).clear();
                    if (context.mounted) Snack.warning(context, 'Queue cleared');
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Column(
              children: [
                const ListTile(
                  dense: true,
                  title: Text('Payload format demos',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(
                    'Enqueue jobs using the engine\'s non-JSON payload formats. '
                    'Watch them flow through the Dashboard queue.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                const Divider(height: 0),
                ListTile(
                  leading: const Icon(Icons.dynamic_form),
                  title: const Text('Send form-urlencoded request'),
                  subtitle: const Text(
                    'POST to postman-echo.com/post with '
                    'application/x-www-form-urlencoded body.',
                  ),
                  onTap: () => _enqueueFormDemo(context, ref),
                ),
                const Divider(height: 0),
                ListTile(
                  leading: const Icon(Icons.upload_file),
                  title: const Text('Upload sample file (multipart)'),
                  subtitle: const Text(
                    'Writes a small text file, then POSTs it as multipart/form-data '
                    'to api.escuelajs.co/api/v1/files/upload.',
                  ),
                  onTap: () => _enqueueMultipartDemo(context, ref),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('About',
                      style: TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 16)),
                  SizedBox(height: 8),
                  Text(
                    'Offline CRM — a reference application demonstrating the '
                    'offline_sync_engine package. Writes are kept locally and '
                    'either delivered immediately (online) or queued for '
                    'replay (offline). Backend: jsonplaceholder.typicode.com.',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
