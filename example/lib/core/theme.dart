import 'package:flutter/material.dart';

/// Application-wide visual tokens.
class AppTheme {
  AppTheme._();

  static const Color brand = Color(0xFF3D5AFE);

  static ThemeData light() => ThemeData(
        useMaterial3: true,
        colorSchemeSeed: brand,
        brightness: Brightness.light,
        scaffoldBackgroundColor: const Color(0xFFF7F8FC),
        cardTheme: CardThemeData(
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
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

  static ThemeData dark() => ThemeData(
        useMaterial3: true,
        colorSchemeSeed: brand,
        brightness: Brightness.dark,
        cardTheme: const CardThemeData(elevation: 0, margin: EdgeInsets.zero),
      );
}

/// Semantic colors for sync states. Reused by chips, badges, banners.
class StatusPalette {
  StatusPalette._();

  static const Color online = Color(0xFF2E7D32);
  static const Color offline = Color(0xFFD32F2F);
  static const Color pending = Color(0xFFF57C00);
  static const Color processing = Color(0xFF1976D2);
  static const Color success = Color(0xFF2E7D32);
  static const Color failed = Color(0xFFD32F2F);
  static const Color conflict = Color(0xFF7B1FA2);
}
