import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/providers.dart';
import '../data/contact_repository.dart';
import '../domain/contact.dart';

/// Set by `main()` after the local store + API are initialized.
final contactRepositoryProvider = Provider<ContactRepository>((ref) {
  throw UnimplementedError(
    'contactRepositoryProvider must be overridden in ProviderScope.',
  );
});

/// Live list of contacts, refreshed whenever the repository mutates state.
final contactsProvider = StreamProvider<List<Contact>>(
  (ref) => ref.watch(contactRepositoryProvider).watch(),
);

/// Convenience: current online state, exposed without callers having to
/// `.valueOrNull` themselves.
final isOnlineProvider = Provider<bool>(
  (ref) => ref.watch(connectivityProvider).valueOrNull ?? true,
);
