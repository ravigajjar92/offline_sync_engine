import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

import '../../../core/snack.dart';
import '../../../core/theme.dart';
import '../../../shared/connectivity_banner.dart';
import '../../../shared/providers.dart';
import 'widgets/log_tile.dart';
import 'widgets/queue_tile.dart';

class DashboardPage extends ConsumerStatefulWidget {
  const DashboardPage({super.key});

  @override
  ConsumerState<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends ConsumerState<DashboardPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stats = ref.watch(statisticsProvider);
    final queueAsync = ref.watch(queueProvider);
    final logs = ref.watch(logsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sync Dashboard'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Engine controls',
            icon: const Icon(Icons.tune),
            onSelected: (action) async {
              final engine = ref.read(offlineSyncEngineProvider);
              switch (action) {
                case 'sync':
                  await engine.sync();
                  if (context.mounted) Snack.info(context, 'Sync triggered');
                case 'pause':
                  await engine.pause();
                  if (context.mounted) Snack.info(context, 'Sync paused');
                case 'resume':
                  await engine.resume();
                  if (context.mounted) Snack.info(context, 'Sync resumed');
                case 'clear':
                  await engine.clear();
                  if (context.mounted) Snack.warning(context, 'Queue cleared');
                case 'clear-logs':
                  ref.read(logsProvider.notifier).clear();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'sync', child: Text('Sync now')),
              PopupMenuItem(value: 'pause', child: Text('Pause sync')),
              PopupMenuItem(value: 'resume', child: Text('Resume sync')),
              PopupMenuDivider(),
              PopupMenuItem(value: 'clear', child: Text('Clear queue')),
              PopupMenuItem(value: 'clear-logs', child: Text('Clear logs')),
            ],
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: 'Queue', icon: Icon(Icons.list_alt)),
            Tab(text: 'Logs', icon: Icon(Icons.timeline)),
          ],
        ),
      ),
      body: Column(
        children: [
          const ConnectivityBanner(),
          _PrimaryStatsRow(stats: stats),
          _SecondaryMetricsLine(stats: stats),
          _FailureTaxonomyStrip(stats: stats),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _QueueTab(
                  queueAsync: queueAsync,
                  maxRetries: ref
                      .read(offlineSyncEngineProvider)
                      .config
                      .maxRetries,
                ),
                _LogsTab(logs: logs),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Four primary lifecycle counters in a single horizontal row.
/// Compact (~90px tall) to leave room for the tabs below.
class _PrimaryStatsRow extends StatelessWidget {
  const _PrimaryStatsRow({required this.stats});
  final SyncStatistics stats;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: Row(
        children: [
          Expanded(
            child: _MiniStat(
              label: 'Pending',
              value: stats.pending,
              color: StatusPalette.pending,
              icon: Icons.hourglass_top,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _MiniStat(
              label: 'Processing',
              value: stats.processing,
              color: StatusPalette.processing,
              icon: Icons.sync,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _MiniStat(
              label: 'Completed',
              value: stats.success,
              color: StatusPalette.success,
              icon: Icons.check_circle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _MiniStat(
              label: 'Failed',
              value: stats.failed,
              color: StatusPalette.failed,
              icon: Icons.error,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });
  final String label;
  final int value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: color.withValues(alpha: 0.08),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 18),
            const SizedBox(height: 4),
            TweenAnimationBuilder<int>(
              tween: IntTween(begin: 0, end: value),
              duration: const Duration(milliseconds: 360),
              builder: (_, v, __) => Text(
                '$v',
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.bold,
                  fontSize: 20,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(label,
                style: const TextStyle(fontSize: 11, color: Colors.black87),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }
}

/// Small text line: secondary metrics (queue size, avg retries, last sync).
class _SecondaryMetricsLine extends StatelessWidget {
  const _SecondaryMetricsLine({required this.stats});
  final SyncStatistics stats;

  @override
  Widget build(BuildContext context) {
    final lastSync = stats.lastSync == null
        ? '—'
        : DateFormat('HH:mm:ss').format(stats.lastSync!);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: DefaultTextStyle.merge(
        style: const TextStyle(fontSize: 11, color: Colors.black54),
        child: Wrap(
          spacing: 12,
          runSpacing: 2,
          children: [
            Text('Queue size  ${stats.queueSize}'),
            Text('Avg retries  ${stats.averageRetries.toStringAsFixed(2)}'),
            Text('Last sync  $lastSync'),
          ],
        ),
      ),
    );
  }
}

/// Shows the two failure taxonomies side-by-side with live counts. Lets the
/// developer see at a glance which failures the engine will auto-recover
/// from and which need user intervention.
class _FailureTaxonomyStrip extends StatelessWidget {
  const _FailureTaxonomyStrip({required this.stats});
  final SyncStatistics stats;

  @override
  Widget build(BuildContext context) {
    // IntrinsicHeight is required so the Row resolves to the taller card's
    // height and `CrossAxisAlignment.stretch` has something finite to fill.
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _TaxonomyCard(
                title: 'Recoverable',
                count: stats.recoverableFailures,
                color: StatusPalette.pending,
                icon: Icons.replay_circle_filled,
                footnote: 'Auto-retried on reconnect',
                reasons: const [
                  'No Connection',
                  'Timeout',
                  'Server Error',
                  'Rate Limited'
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _TaxonomyCard(
                title: 'Permanent',
                count: stats.permanentFailures,
                color: StatusPalette.failed,
                icon: Icons.block,
                footnote: 'Needs user intervention',
                reasons: const [
                  'Validation',
                  'Unauthorized',
                  'Forbidden',
                  'Conflict',
                  'Not Found',
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TaxonomyCard extends StatelessWidget {
  const _TaxonomyCard({
    required this.title,
    required this.count,
    required this.color,
    required this.icon,
    required this.footnote,
    required this.reasons,
  });
  final String title;
  final int count;
  final Color color;
  final IconData icon;
  final String footnote;
  final List<String> reasons;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: color.withValues(alpha: 0.06),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 14),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TweenAnimationBuilder<int>(
                  tween: IntTween(begin: 0, end: count),
                  duration: const Duration(milliseconds: 360),
                  builder: (_, v, __) => Text(
                    '$v',
                    style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              reasons.join(' · '),
              style: TextStyle(color: color, fontSize: 10, height: 1.3),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              footnote,
              style: const TextStyle(fontSize: 9, color: Colors.black54),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

class _QueueTab extends ConsumerWidget {
  const _QueueTab({required this.queueAsync, required this.maxRetries});
  final AsyncValue<List<SyncJob>> queueAsync;
  final int maxRetries;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return queueAsync.when(
      data: (jobs) {
        if (jobs.isEmpty) {
          return const _EmptyMessage(
            icon: Icons.cloud_done_outlined,
            title: 'No pending synchronization.',
            subtitle: 'Every queued change has been delivered.',
          );
        }
        final ordered = jobs.toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return ListView.separated(
          padding: const EdgeInsets.all(12),
          itemCount: ordered.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (_, i) {
            final job = ordered[i];
            final engine = ref.read(offlineSyncEngineProvider);
            return QueueTile(
              job: job,
              maxRetries: maxRetries,
              onRemove: () => engine.remove(job.id),
              onPause: () => engine.pauseJob(job.id),
              onResume: () => engine.resumeJob(job.id),
              onCancel: () => engine.cancelJob(job.id),
            );
          },
        );
      },
      error: (e, _) => Center(child: Text('Failed: $e')),
      loading: () => const Center(child: CircularProgressIndicator()),
    );
  }
}

class _LogsTab extends StatelessWidget {
  const _LogsTab({required this.logs});
  final List logs;

  @override
  Widget build(BuildContext context) {
    if (logs.isEmpty) {
      return const _EmptyMessage(
        icon: Icons.timeline,
        title: 'Activity log is empty.',
        subtitle: 'Sync events appear here in real time.',
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: logs.length,
      itemBuilder: (_, i) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        transitionBuilder: (child, anim) =>
            FadeTransition(opacity: anim, child: child),
        child: LogTile(key: ValueKey(logs[i].timestamp), entry: logs[i]),
      ),
    );
  }
}

class _EmptyMessage extends StatelessWidget {
  const _EmptyMessage({
    required this.icon,
    required this.title,
    required this.subtitle,
  });
  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 72, color: Colors.black.withValues(alpha: 0.25)),
            const SizedBox(height: 14),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.black54)),
          ],
        ),
      ),
    );
  }
}
