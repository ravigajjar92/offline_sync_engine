import 'package:flutter/material.dart';

import 'core/theme.dart';
import 'router.dart';

class SyncStoreApp extends StatelessWidget {
  const SyncStoreApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'SyncStore',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      themeMode: ThemeMode.light,
      routerConfig: router,
    );
  }
}
