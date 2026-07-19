import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

import '../../../../core/theme.dart';

class QueueTile extends StatelessWidget {
  const QueueTile({
    super.key,
    required this.job,
    required this.maxRetries,
    required this.onRemove,
    this.onPause,
    this.onResume,
    this.onCancel,
  });

  final SyncJob job;
  final int maxRetries;
  final VoidCallback onRemove;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final df = DateFormat('HH:mm:ss');
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        leading: _MethodChip(method: job.method),
        title: Text(
          job.endpoint,
          style: const TextStyle(
              fontFamily: 'monospace',
              fontWeight: FontWeight.w500,
              fontSize: 13),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _StatusBadge(status: job.status),
              if (job.failureReason != null)
                _ReasonBadge(reason: job.failureReason!),
              _Meta(
                icon: Icons.refresh,
                label: 'Retry ${job.retryCount} / $maxRetries',
              ),
              _Meta(
                icon: Icons.schedule,
                label: 'created ${df.format(job.createdAt)}',
              ),
              _Meta(
                icon: Icons.update,
                label: 'last ${df.format(job.updatedAt)}',
              ),
              if (job.lastError != null)
                _Meta(
                  icon: Icons.warning_amber,
                  label: job.lastError!,
                  color: StatusPalette.failed,
                ),
            ],
          ),
        ),
        trailing: PopupMenuButton<String>(
          tooltip: 'Job actions',
          icon: const Icon(Icons.more_vert),
          onSelected: (action) {
            switch (action) {
              case 'pause':
                onPause?.call();
              case 'resume':
                onResume?.call();
              case 'cancel':
                onCancel?.call();
              case 'remove':
                onRemove();
            }
          },
          itemBuilder: (_) {
            final items = <PopupMenuEntry<String>>[];
            if (job.status == SyncJobStatus.paused && onResume != null) {
              items.add(
                  const PopupMenuItem(value: 'resume', child: Text('Resume')));
            } else if (job.status.isQueued && onPause != null) {
              items.add(
                  const PopupMenuItem(value: 'pause', child: Text('Pause')));
            }
            if (!job.status.isTerminal && onCancel != null) {
              items.add(
                  const PopupMenuItem(value: 'cancel', child: Text('Cancel')));
            }
            items.add(const PopupMenuItem(
                value: 'remove', child: Text('Remove (delete)')));
            return items;
          },
        ),
      ),
    );
  }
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
      width: 56,
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        method.wireName,
        textAlign: TextAlign.center,
        style: TextStyle(
            color: color,
            fontWeight: FontWeight.bold,
            fontSize: 11,
            letterSpacing: 0.4),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});
  final SyncJobStatus status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      SyncJobStatus.pending => ('Pending', StatusPalette.pending),
      SyncJobStatus.processing => ('Processing', StatusPalette.processing),
      SyncJobStatus.retrying => ('Retrying', StatusPalette.processing),
      SyncJobStatus.completed => ('Completed', StatusPalette.success),
      SyncJobStatus.failed => ('Failed', StatusPalette.failed),
      SyncJobStatus.paused => ('Paused', Colors.blueGrey),
      SyncJobStatus.cancelled => ('Cancelled', Colors.grey),
      SyncJobStatus.conflict => ('Conflict', StatusPalette.conflict),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(label,
          style: TextStyle(
            color: color,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          )),
    );
  }
}

class _ReasonBadge extends StatelessWidget {
  const _ReasonBadge({required this.reason});
  final FailureReason reason;

  @override
  Widget build(BuildContext context) {
    const retryable = {
      FailureReason.noConnection,
      FailureReason.timeout,
      FailureReason.serverError,
      FailureReason.rateLimited,
    };
    final isRetryable = retryable.contains(reason);
    final color = isRetryable ? StatusPalette.pending : StatusPalette.failed;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        reason.name,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.icon, required this.label, this.color});
  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Colors.black54;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: c),
        const SizedBox(width: 3),
        Text(label, style: TextStyle(fontSize: 11, color: c)),
      ],
    );
  }
}
