import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../shared/event_log.dart';

/// Chronological visualization of the whole sync lifecycle — the spec's
/// "09:00 Internet lost → … → 09:10 Synchronization completed" storyboard,
/// live.
class TimelinePage extends ConsumerWidget {
  const TimelinePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = ref.watch(eventLogProvider);
    final entries = log.entries; // newest first
    final df = DateFormat('HH:mm:ss');

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sync Timeline'),
        actions: [
          IconButton(
            tooltip: 'Clear',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: () => ref.read(eventLogProvider.notifier).clear(),
          ),
        ],
      ),
      body: entries.isEmpty
          ? const Center(
              child: Text('No events yet.\nCreate a product to see the flow.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.black54)))
          : ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 12),
              itemCount: entries.length,
              itemBuilder: (_, i) {
                final e = entries[i];
                final isLast = i == entries.length - 1;
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 76,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 2, left: 12),
                          child: Text(df.format(e.timestamp),
                              style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                  color: Colors.black54)),
                        ),
                      ),
                      Column(
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            margin: const EdgeInsets.only(top: 3),
                            decoration: BoxDecoration(
                              color: e.color,
                              shape: BoxShape.circle,
                              border: e.isConnectivity
                                  ? Border.all(color: Colors.black26, width: 2)
                                  : null,
                            ),
                          ),
                          if (!isLast)
                            Expanded(
                              child: Container(
                                  width: 2, color: Colors.grey.shade300),
                            ),
                        ],
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(
                              right: 14, bottom: 14),
                          child: Text(
                            e.message,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.35,
                              fontWeight: e.isConnectivity
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}