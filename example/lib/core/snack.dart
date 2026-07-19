import 'package:flutter/material.dart';

import 'theme.dart';

/// Lightweight wrapper that gives every snackbar a consistent shape and color.
class Snack {
  Snack._();

  static void info(BuildContext context, String message) =>
      _show(context, message, Theme.of(context).colorScheme.primary);

  static void success(BuildContext context, String message) =>
      _show(context, message, StatusPalette.success);

  static void warning(BuildContext context, String message) =>
      _show(context, message, StatusPalette.pending);

  static void error(BuildContext context, String message) =>
      _show(context, message, StatusPalette.failed);

  static void _show(BuildContext context, String message, Color color) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        backgroundColor: color,
        duration: const Duration(seconds: 3),
      ));
  }
}
