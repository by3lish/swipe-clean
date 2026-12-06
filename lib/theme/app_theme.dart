import 'package:flutter/material.dart';

/// Centralized color tokens and glassmorphism styling for Swipe Clean.
class AppTheme {
  AppTheme._();

  static const Color obsidianBackground = Color(0xFF08080C);
  static const Color obsidianSurface = Color(0xFF12121A);
  static const Color obsidianElevated = Color(0xFF1A1A26);
  static const Color cardBackground = Color(0xFF13131B);

  static const Color keepAccent = Color(0xFF34D399);
  static const Color trashAccent = Color(0xFFFB7185);
  static const Color undoAccent = Color(0xFFA5B4FC);
  static const Color warningAccent = Color(0xFFFBBF24);

  static ThemeData buildDarkTheme() {
    return ThemeData.dark(useMaterial3: true).copyWith(
      scaffoldBackgroundColor: obsidianBackground,
      colorScheme: const ColorScheme.dark(
        primary: keepAccent,
        secondary: undoAccent,
        error: trashAccent,
        surface: obsidianSurface,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: obsidianElevated,
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: Colors.white.withAlpha(24)),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  static BoxDecoration glassPanel({
    double radius = 20,
    Color? tint,
    Color? borderColor,
    int backgroundAlpha = 195,
    int borderAlpha = 26,
  }) {
    return BoxDecoration(
      color: (tint ?? obsidianSurface).withAlpha(backgroundAlpha),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: (borderColor ?? Colors.white).withAlpha(borderAlpha),
        width: 1,
      ),
    );
  }
}
