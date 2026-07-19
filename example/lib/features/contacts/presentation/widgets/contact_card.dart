import 'package:flutter/material.dart';

import '../../../../core/theme.dart';
import '../../domain/contact.dart';

class ContactCard extends StatelessWidget {
  const ContactCard({
    super.key,
    required this.contact,
    required this.onEdit,
    required this.onDelete,
  });

  final Contact contact;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final initials = _initials(contact.name);
    final pendingDelete = contact.syncState == ContactSyncState.pendingDelete;

    return Card(
      child: Opacity(
        opacity: pendingDelete ? 0.55 : 1.0,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor:
                    theme.colorScheme.primaryContainer.withValues(alpha: .7),
                child: Text(
                  initials,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            contact.name,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              decoration: pendingDelete
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _SyncStatusChip(state: contact.syncState),
                      ],
                    ),
                    const SizedBox(height: 6),
                    _Line(icon: Icons.mail_outline, text: contact.email),
                    if (contact.phone != null && contact.phone!.isNotEmpty)
                      _Line(icon: Icons.phone_outlined, text: contact.phone!),
                    if (contact.website != null && contact.website!.isNotEmpty)
                      _Line(icon: Icons.language_outlined, text: contact.website!),
                  ],
                ),
              ),
              Column(
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Edit',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: pendingDelete ? null : onEdit,
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Delete',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: pendingDelete ? null : onDelete,
                    color: StatusPalette.failed,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _initials(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts.first.substring(0, 1) + parts.last.substring(0, 1))
        .toUpperCase();
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Icon(icon, size: 14, color: Colors.black54),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 13, color: Colors.black87),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _SyncStatusChip extends StatelessWidget {
  const _SyncStatusChip({required this.state});
  final ContactSyncState state;

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = switch (state) {
      ContactSyncState.synced => ('Synced', StatusPalette.success, Icons.cloud_done),
      ContactSyncState.pendingCreate =>
        ('Pending sync', StatusPalette.pending, Icons.cloud_upload),
      ContactSyncState.pendingUpdate =>
        ('Pending update', StatusPalette.pending, Icons.cloud_sync),
      ContactSyncState.pendingDelete =>
        ('Pending delete', StatusPalette.pending, Icons.cloud_off),
      ContactSyncState.failed => ('Failed', StatusPalette.failed, Icons.error_outline),
    };

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      transitionBuilder: (child, anim) =>
          FadeTransition(opacity: anim, child: child),
      child: Container(
        key: ValueKey(state),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                  color: color, fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}
