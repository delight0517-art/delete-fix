import 'package:flutter/material.dart';

import 'delete_fix_design_tokens.dart';

/// Shared light theme for Delete Fix and in-app routes that must not inherit a
/// dark scaffold (avoids black “empty” layers behind stacked UIs on macOS).
ThemeData deleteFixLightTheme() {
  final ColorScheme scheme = ColorScheme.fromSeed(
    seedColor: DeleteFixDesignTokens.accent,
    brightness: Brightness.light,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: scheme,
    fontFamily: DeleteFixDesignTokens.fontFamily,
    scaffoldBackgroundColor: DeleteFixDesignTokens.scaffoldBackground,
    canvasColor: DeleteFixDesignTokens.scaffoldBackground,
    cardColor: DeleteFixDesignTokens.surface,
    dividerColor: DeleteFixDesignTokens.outline,
    visualDensity: VisualDensity.standard,
    cardTheme: CardThemeData(
      color: DeleteFixDesignTokens.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(DeleteFixDesignTokens.radius),
        side: const BorderSide(color: DeleteFixDesignTokens.outline),
      ),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: DeleteFixDesignTokens.surface,
      surfaceTintColor: Colors.transparent,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: DeleteFixDesignTokens.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: DeleteFixDesignTokens.surface,
      foregroundColor: DeleteFixDesignTokens.titleText,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: DeleteFixDesignTokens.titleText,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(40, 40),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(DeleteFixDesignTokens.radius),
        ),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        elevation: 0,
        minimumSize: const Size(40, 40),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(DeleteFixDesignTokens.radius),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(40, 40),
        side: const BorderSide(color: DeleteFixDesignTokens.outline),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(DeleteFixDesignTokens.radius),
        ),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        side: const WidgetStatePropertyAll<BorderSide>(
          BorderSide(color: DeleteFixDesignTokens.outline),
        ),
        shape: WidgetStatePropertyAll<OutlinedBorder>(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(DeleteFixDesignTokens.radius),
          ),
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: const Color(0xFFF1F5F9),
      selectedColor: const Color(0xFFDBEAFE),
      side: const BorderSide(color: DeleteFixDesignTokens.outline),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(DeleteFixDesignTokens.radius),
      ),
      labelStyle: const TextStyle(color: DeleteFixDesignTokens.primaryText),
    ),
    tabBarTheme: const TabBarThemeData(
      dividerColor: DeleteFixDesignTokens.outline,
      indicatorColor: DeleteFixDesignTokens.accent,
      labelColor: DeleteFixDesignTokens.titleText,
      unselectedLabelColor: DeleteFixDesignTokens.secondaryText,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: DeleteFixDesignTokens.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(DeleteFixDesignTokens.radius),
        borderSide: const BorderSide(color: DeleteFixDesignTokens.outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(DeleteFixDesignTokens.radius),
        borderSide: const BorderSide(color: DeleteFixDesignTokens.outline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(DeleteFixDesignTokens.radius),
        borderSide: const BorderSide(
          color: DeleteFixDesignTokens.accent,
          width: 1.5,
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: DeleteFixDesignTokens.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(DeleteFixDesignTokens.radius),
        side: const BorderSide(color: DeleteFixDesignTokens.outline),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(DeleteFixDesignTokens.radius),
      ),
    ),
    textTheme: const TextTheme(
      bodyMedium: TextStyle(
        fontSize: DeleteFixDesignTokens.bodyFontSize,
        color: DeleteFixDesignTokens.primaryText,
      ),
      titleMedium: TextStyle(
        fontSize: DeleteFixDesignTokens.titleFontSize,
        fontWeight: FontWeight.w600,
        color: DeleteFixDesignTokens.titleText,
      ),
      bodySmall: TextStyle(color: DeleteFixDesignTokens.secondaryText),
      labelLarge: TextStyle(fontWeight: FontWeight.w600),
    ),
  );
}

/// Alias for older imports (`main.dart` historically exported this name).
ThemeData deleteFixTheme() => deleteFixLightTheme();
