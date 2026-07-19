import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/snack.dart';
import '../../core/theme.dart';
import '../../shared/providers.dart';

class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(queueStatsProvider);
    final engine = ref.watch(engineProvider);
    final lastSync = stats.lastSync == null
        ? '—'
        : DateFormat('HH:mm:ss').format(stats.lastSync!);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sync Dashboard'),
        actions: [
          IconButton(
            tooltip: 'Sync timeline',
            icon: const Icon(Icons.timeline),
            onPressed: () => context.push('/timeline'),
          ),
          IconButton(
            tooltip: 'Sync now',
            icon: const Icon(Icons.sync),
            onPressed: engine == null
                ? null
                : () async {
                    await engine.sync();
                    if (context.mounted) Snack.info(context, 'Sync triggered');
                  },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          GridView.count(
            crossAxisCount: 4,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 0.95,
            children: [
              _Stat('Pending', stats.pending, StatusPalette.pending,
                  Icons.hourglass_top),
              _Stat('Processing', stats.processing, StatusPalette.processing,
                  Icons.sync),
              _Stat('Retrying', stats.retrying, StatusPalette.pending,
                  Icons.replay),
              _Stat('Completed', stats.completed, StatusPalette.success,
                  Icons.check_circle),
              _Stat(
                  'Failed', stats.failed, StatusPalette.failed, Icons.error),
              _Stat('Conflict', stats.conflict, StatusPalette.conflict,
                  Icons.warning_amber),
              _Stat('Paused', stats.paused, StatusPalette.paused,
                  Icons.pause_circle),
              _Stat('Cancelled', stats.cancelled, StatusPalette.cancelled,
                  Icons.block),
            ],
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Wrap(
                spacing: 18,
                runSpacing: 4,
                children: [
                  _kv('Queue size', '${stats.queueSize}'),
                  _kv('Avg attempts', stats.avgRetries.toStringAsFixed(2)),
                  _kv('Last sync', lastSync),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _TaxonomyCard(
                  title: 'Recoverable failures',
                  count: stats.recoverable,
                  color: StatusPalette.pending,
                  icon: Icons.replay_circle_filled,
                  detail: 'No connection · Timeout · Server error · '
                      'Rate limited\nAuto-retried when connectivity returns',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _TaxonomyCard(
                  title: 'Permanent failures',
                  count: stats.permanent,
                  color: StatusPalette.failed,
                  icon: Icons.block,
                  detail: 'Validation · Unauthorized · Forbidden · '
                      'Conflict · Not found\nNeed user intervention',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Card(
            child: Column(
              children: [
                ListTile(
                  dense: true,
                  leading:
                      const Icon(Icons.replay, color: StatusPalette.syncing),
                  title: const Text('Retry failed jobs'),
                  subtitle: const Text(
                      'Re-arms every failed job (retry counter reset) and syncs'),
                  onTap: engine == null
                      ? null
                      : () async {
                          final n = await engine.retryFailed();
                          if (context.mounted) {
                            Snack.info(
                                context,
                                n == 0
                                    ? 'No failed jobs'
                                    : 'Re-armed $n job${n == 1 ? '' : 's'}');
                          }
                        },
                ),
                const Divider(height: 0),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.timeline),
                  title: const Text('Open sync timeline'),
                  subtitle:
                      const Text('Chronological view of every sync event'),
                  onTap: () => context.push('/timeline'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _kv(String k, String v) => Text.rich(TextSpan(children: [
        TextSpan(
            text: '$k  ',
            style: const TextStyle(fontSize: 12, color: Colors.black54)),
        TextSpan(
            text: v,
            style:
                const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
      ]));
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, this.color, this.icon);
  final String label;
  final int value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: color.withValues(alpha: 0.08),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(height: 4),
            TweenAnimationBuilder<int>(
              tween: IntTween(begin: 0, end: value),
              duration: const Duration(milliseconds: 350),
              builder: (_, v, __) => Text('$v',
                  style: TextStyle(
                      fontSize: 17, fontWeight: FontWeight.bold, color: color)),
            ),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 9.5, color: Colors.black87)),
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
    required this.detail,
  });
  final String title;
  final int count;
  final Color color;
  final IconData icon;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: color.withValues(alpha: 0.06),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 14, color: color),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: color)),
                ),
                Text('$count',
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: color)),
              ],
            ),
            const SizedBox(height: 4),
            Text(detail,
                style: TextStyle(
                    fontSize: 9.5, height: 1.35, color: Colors.grey.shade700)),
          ],
        ),
      ),
    );
  }
}
