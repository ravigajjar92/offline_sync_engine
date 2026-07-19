import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/snack.dart';
import '../../../shared/connectivity_banner.dart';
import '../../../shared/providers.dart';
import '../domain/contact.dart';
import '../providers/contact_providers.dart';
import 'contact_form_page.dart';
import 'widgets/contact_card.dart';

class ContactsPage extends ConsumerWidget {
  const ContactsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contactsAsync = ref.watch(contactsProvider);
    final stats = ref.watch(statisticsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Offline CRM'),
        actions: [
          IconButton(
            tooltip: 'Sync now',
            icon: const Icon(Icons.sync),
            onPressed: () async {
              await ref.read(offlineSyncEngineProvider).sync();
              if (context.mounted) Snack.info(context, 'Sync triggered');
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const ContactFormPage()),
        ),
        icon: const Icon(Icons.person_add),
        label: const Text('New contact'),
      ),
      body: Column(
        children: [
          const ConnectivityBanner(),
          _SummaryStrip(
            contactsCount: contactsAsync.valueOrNull?.length ?? 0,
            pending: stats.pending + stats.processing,
            failed: stats.failed,
          ),
          Expanded(
            child: contactsAsync.when(
              data: (contacts) => _ContactList(contacts: contacts),
              error: (e, _) => Center(child: Text('Failed to load: $e')),
              loading: () =>
                  const Center(child: CircularProgressIndicator()),
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryStrip extends StatelessWidget {
  const _SummaryStrip({
    required this.contactsCount,
    required this.pending,
    required this.failed,
  });

  final int contactsCount;
  final int pending;
  final int failed;

  @override
  Widget build(BuildContext context) {
    Widget chip(String label, int value, Color color, IconData icon) {
      return Expanded(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 4),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 14, color: color),
                  const SizedBox(width: 4),
                  TweenAnimationBuilder<int>(
                    tween: IntTween(begin: 0, end: value),
                    duration: const Duration(milliseconds: 400),
                    builder: (_, v, __) => Text(
                      '$v',
                      style: TextStyle(
                          fontWeight: FontWeight.bold, color: color),
                    ),
                  ),
                ],
              ),
              Text(label,
                  style:
                      const TextStyle(fontSize: 11, color: Colors.black54)),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: Row(
        children: [
          chip('Contacts', contactsCount, Colors.indigo, Icons.people_outline),
          chip('Pending sync', pending, Colors.orange, Icons.cloud_upload_outlined),
          chip('Failed', failed, Colors.red, Icons.error_outline),
        ],
      ),
    );
  }
}

class _ContactList extends ConsumerWidget {
  const _ContactList({required this.contacts});

  final List<Contact> contacts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (contacts.isEmpty) {
      return const _EmptyState();
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
      itemCount: contacts.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final c = contacts[i];
        return ContactCard(
          contact: c,
          onEdit: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ContactFormPage(existing: c),
            ),
          ),
          onDelete: () async {
            final confirm = await showDialog<bool>(
              context: context,
              builder: (_) => AlertDialog(
                title: const Text('Delete contact?'),
                content: Text(
                    'This will remove "${c.name}" from your list and sync the delete to the server.'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton.tonal(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Delete'),
                  ),
                ],
              ),
            );
            if (confirm != true || !context.mounted) return;
            await ref.read(contactRepositoryProvider).delete(c);
            if (context.mounted) {
              Snack.warning(context, 'Contact "${c.name}" deleted');
            }
          },
        );
      },
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.people_outline,
                size: 96, color: Colors.black.withValues(alpha: 0.25)),
            const SizedBox(height: 16),
            Text('No contacts yet',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            const Text(
              'Add your first contact to get started.\n'
              'Try going offline and adding contacts — they will sync when you reconnect.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }
}
