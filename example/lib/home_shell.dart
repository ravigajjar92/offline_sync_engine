import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

import 'core/snack.dart';
import 'features/contacts/presentation/contacts_page.dart';
import 'features/dashboard/presentation/dashboard_page.dart';
import 'features/settings/presentation/settings_page.dart';
import 'shared/providers.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _index = 0;

  static const _pages = <Widget>[
    ContactsPage(),
    DashboardPage(),
    SettingsPage(),
  ];

  @override
  Widget build(BuildContext context) {
    // App-level snackbars for major lifecycle events.
    ref.listen<AsyncValue<SyncEvent>>(syncEventsProvider, (_, next) {
      final event = next.valueOrNull;
      if (event == null || !mounted) return;
      switch (event) {
        case SyncCompleted(:final processed, :final succeeded, :final failed):
          if (processed == 0) return;
          if (failed == 0 && succeeded > 0) {
            Snack.success(context, 'Synchronization complete');
          }
        case FailedJobsRequeued(:final count):
          Snack.info(context,
              'Recoverable failures detected — re-armed $count job${count == 1 ? '' : 's'}');
        default:
          return;
      }
    });

    final stats = ref.watch(statisticsProvider);
    final queueBadge = stats.queueSize;

    return Scaffold(
      body: IndexedStack(index: _index, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.people_outline),
            selectedIcon: Icon(Icons.people),
            label: 'Contacts',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: queueBadge > 0,
              label: Text('$queueBadge'),
              child: const Icon(Icons.dashboard_outlined),
            ),
            selectedIcon: Badge(
              isLabelVisible: queueBadge > 0,
              label: Text('$queueBadge'),
              child: const Icon(Icons.dashboard),
            ),
            label: 'Dashboard',
          ),
          const NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}
