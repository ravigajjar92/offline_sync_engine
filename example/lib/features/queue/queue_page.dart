import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

import '../../core/snack.dart';
import '../../core/theme.dart';
import '../../shared/engine_service.dart';
import '../../shared/event_log.dart';
import '../../shared/providers.dart';

/// Queue Inspector: every job with status, failure reason, attempts, and an
/// expandable panel showing headers, payload, session response, and retry
/// history. Per-job actions: pause / resume / cancel / remove.
class QueuePage extends ConsumerWidget {
  const QueuePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobsAsync = ref.watch(queueProvider);
    final engine = ref.watch(engineProvider);
    final maxRetries = ref
            .watch(engineServiceProvider)
            .valueOrNull
            ?.config
            .maxRetries ??
        0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Queue Inspector'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (a) async {
              if (engine == null) return;
              switch (a) {
                case 'sync':
                  await engine.sync();
                case 'pause':
                  await engine.pause();
                case 'resume':
                  await engine.resume();
                case 'retry-failed':
                  final n = await engine.retryFailed();
                  if (context.mounted) {
                    Snack.info(context, 'Re-armed $n failed job(s)');
                  }
                case 'clear':
                  await engine.clear();
                  if (context.mounted) Snack.warning(context, 'Queue cleared');
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'sync', child: Text('Sync now')),
              PopupMenuItem(value: 'pause', child: Text('Pause sync')),
              PopupMenuItem(value: 'resume', child: Text('Resume sync')),
              PopupMenuItem(
                  value: 'retry-failed', child: Text('Retry failed jobs')),
              PopupMenuDivider(),
              PopupMenuItem(value: 'clear', child: Text('Clear queue')),
            ],
          ),
        ],
      ),
      body: jobsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (jobs) {
          if (jobs.isEmpty) {
            return const Center(
              child: Text('Queue is empty.\nEverything is synchronized.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.black54)),
            );
          }
          final ordered = jobs.toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: ordered.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (_, i) =>
                _JobTile(job: ordered[i], maxRetries: maxRetries),
          );
        },
      ),
    );
  }
}

class _JobTile extends ConsumerWidget {
  const _JobTile({required this.job, required this.maxRetries});
  final SyncJob job;
  final int maxRetries;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final engine = ref.watch(engineProvider);
    final df = DateFormat('HH:mm:ss');
    final (statusLabel, statusColor) = StatusPalette.jobStatus(job.status);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 12),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        leading: _MethodChip(method: job.method),
        title: Text(
          job.endpoint,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _pill(statusLabel, statusColor),
              if (job.failureReason != null)
                _pill(job.failureReason!.name,
                    StatusPalette.reasonColor(job.failureReason!)),
              Text('Attempt ${job.retryCount} / ${maxRetries + 1}',
                  style: const TextStyle(fontSize: 11, color: Colors.black54)),
              Text('created ${df.format(job.createdAt)}',
                  style: const TextStyle(fontSize: 11, color: Colors.black54)),
              Text('updated ${df.format(job.updatedAt)}',
                  style: const TextStyle(fontSize: 11, color: Colors.black54)),
            ],
          ),
        ),
        trailing: engine == null
            ? null
            : PopupMenuButton<String>(
                tooltip: 'Job actions',
                onSelected: (a) {
                  switch (a) {
                    case 'pause':
                      engine.pauseJob(job.id);
                    case 'resume':
                      engine.resumeJob(job.id);
                    case 'cancel':
                      engine.cancelJob(job.id);
                    case 'remove':
                      engine.remove(job.id);
                  }
                },
                itemBuilder: (_) => [
                  if (job.status.isActive)
                    const PopupMenuItem(value: 'pause', child: Text('Pause')),
                  if (job.status == SyncJobStatus.paused)
                    const PopupMenuItem(value: 'resume', child: Text('Resume')),
                  if (!job.status.isTerminal)
                    const PopupMenuItem(value: 'cancel', child: Text('Cancel')),
                  const PopupMenuItem(
                      value: 'remove', child: Text('Remove (delete)')),
                ],
              ),
        children: [
          _Expanded(job: job),
        ],
      ),
    );
  }

  Widget _pill(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 10, fontWeight: FontWeight.w700, color: color)),
      );
}

class _MethodChip extends StatelessWidget {
  const _MethodChip({required this.method});
  final HttpMethod method;

  @override
  Widget build(BuildContext context) {
    final color = switch (method) {
      HttpMethod.get => Colors.blueGrey,
      HttpMethod.post => StatusPalette.success,
      HttpMethod.put => StatusPalette.processing,
      HttpMethod.patch => StatusPalette.conflict,
      HttpMethod.delete => StatusPalette.failed,
    };
    return Container(
      width: 52,
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(method.wireName,
          textAlign: TextAlign.center,
          style: TextStyle(
              color: color, fontWeight: FontWeight.bold, fontSize: 10.5)),
    );
  }
}

/// Expanded panel: payload / headers / session response / retry history.
class _Expanded extends ConsumerWidget {
  const _Expanded({required this.job});
  final SyncJob job;

  static const _encoder = JsonEncoder.withIndent('  ');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = ref.watch(eventLogProvider);
    final response = log.responses[job.id];
    final history = log.historyFor(job.id).reversed.toList();
    final df = DateFormat('HH:mm:ss');

    // Hide internal chaining markers from the payload display.
    final visiblePayload = Map.of(job.payload)
      ..removeWhere((k, _) => k.startsWith('__'));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _section(context, 'Payload', _encoder.convert(visiblePayload)),
        if (job.headers != null && job.headers!.isNotEmpty)
          _section(context, 'Headers', _encoder.convert(job.headers)),
        if (job.lastError != null)
          _section(context, 'Last error', job.lastError!),
        _section(
          context,
          'Response (this session)',
          response == null
              ? '— not completed in this session —'
              : 'HTTP ${response.statusCode ?? '—'}\n'
                  '${_tryEncode(response.body)}',
        ),
        if (history.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.only(top: 8, bottom: 4),
            child: Text('Retry history (this session)',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          ),
          for (final e in history)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(df.format(e.timestamp),
                      style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10.5,
                          color: Colors.black54)),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(e.message,
                          style: TextStyle(fontSize: 11.5, color: e.color))),
                ],
              ),
            ),
        ],
      ],
    );
  }

  String _tryEncode(Object? body) {
    try {
      return _encoder.convert(body);
    } catch (_) {
      return body.toString();
    }
  }

  Widget _section(BuildContext context, String title, String content) =>
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                content.length > 900
                    ? '${content.substring(0, 900)}…'
                    : content,
                style:
                    const TextStyle(fontFamily: 'monospace', fontSize: 10.5),
              ),
            ),
          ],
        ),
      );
}
