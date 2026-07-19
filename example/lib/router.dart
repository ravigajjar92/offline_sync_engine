import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'features/auth/login_page.dart';
import 'features/dashboard/dashboard_page.dart';
import 'features/product/presentation/product_form_page.dart';
import 'features/product/presentation/product_page.dart';
import 'features/product/presentation/products_page.dart';
import 'features/queue/queue_page.dart';
import 'features/settings/settings_page.dart';
import 'features/timeline/timeline_page.dart';
import 'shell.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

final router = GoRouter(
  navigatorKey: rootNavigatorKey,
  initialLocation: '/products',
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => AppShell(shell: shell),
      branches: [
        StatefulShellBranch(routes: [
          GoRoute(path: '/products', builder: (_, __) => const ProductsPage()),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
              path: '/dashboard', builder: (_, __) => const DashboardPage()),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(path: '/queue', builder: (_, __) => const QueuePage()),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(path: '/settings', builder: (_, __) => const SettingsPage()),
        ]),
      ],
    ),
    GoRoute(
      path: '/product/add',
      parentNavigatorKey: rootNavigatorKey,
      builder: (_, __) => const ProductFormPage(),
    ),
    GoRoute(
      path: '/product/:localId',
      parentNavigatorKey: rootNavigatorKey,
      builder: (_, state) =>
          ProductPage(localId: state.pathParameters['localId']!),
    ),
    GoRoute(
      path: '/product/:localId/edit',
      parentNavigatorKey: rootNavigatorKey,
      builder: (_, state) =>
          ProductFormPage(editLocalId: state.pathParameters['localId']),
    ),
    GoRoute(
      path: '/timeline',
      parentNavigatorKey: rootNavigatorKey,
      builder: (_, __) => const TimelinePage(),
    ),
    GoRoute(
      path: '/login',
      parentNavigatorKey: rootNavigatorKey,
      builder: (_, __) => const LoginPage(),
    ),
  ],
);
