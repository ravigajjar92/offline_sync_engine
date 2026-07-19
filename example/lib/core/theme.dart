import 'package:flutter/material.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

class AppTheme {
  AppTheme._();

  static const Color brand = Color(0xFF2962FF);

  static ThemeData light() => ThemeData(
        useMaterial3: true,
        colorSchemeSeed: brand,
        brightness: Brightness.light,
        scaffoldBackgroundColor: const Color(0xFFF6F7FB),
        cardTheme: CardThemeData(
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Colors.black.withValues(alpha: 0.06)),
          ),
        ),
        appBarTheme: const AppBarTheme(
          centerTitle: false,
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
      );

}

/// Semantic colors shared by chips, banners, badges.
class StatusPalette {
  StatusPalette._();

  static const online = Color(0xFF2E7D32);
  static const offline = Color(0xFFD32F2F);
  static const syncing = Color(0xFF1565C0);
  static const pending = Color(0xFFF57C00);
  static const processing = Color(0xFF1976D2);
  static const success = Color(0xFF2E7D32);
  static const failed = Color(0xFFD32F2F);
  static const conflict = Color(0xFF7B1FA2);
  static const paused = Color(0xFF546E7A);
  static const cancelled = Color(0xFF9E9E9E);

  static (String, Color) jobStatus(SyncJobStatus s) => switch (s) {
        SyncJobStatus.pending => ('Pending', pending),
        SyncJobStatus.processing => ('Processing', processing),
        SyncJobStatus.retrying => ('Retrying', pending),
        SyncJobStatus.completed => ('Completed', success),
        SyncJobStatus.failed => ('Failed', failed),
        SyncJobStatus.paused => ('Paused', paused),
        SyncJobStatus.cancelled => ('Cancelled', cancelled),
        SyncJobStatus.conflict => ('Conflict', conflict),
      };

  static const retryableReasons = <FailureReason>{
    FailureReason.noConnection,
    FailureReason.timeout,
    FailureReason.serverError,
    FailureReason.rateLimited,
  };

  static Color reasonColor(FailureReason r) =>
      retryableReasons.contains(r) ? pending : failed;
}
