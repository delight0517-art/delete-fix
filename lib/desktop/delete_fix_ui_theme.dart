import 'package:flutter/material.dart';

/// Shared light theme for Delete Fix and in-app routes that must not inherit a
/// dark scaffold (avoids black “empty” layers behind stacked UIs on macOS).
ThemeData deleteFixLightTheme() {
  const Color scaffoldBg = Color(0xFFF4FAFF);
  final ColorScheme scheme = ColorScheme.fromSeed(
    seedColor: Colors.lightBlue,
    brightness: Brightness.light,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: scheme,
    scaffoldBackgroundColor: scaffoldBg,
    canvasColor: scaffoldBg,
    cardColor: Colors.white,
    dialogTheme: const DialogThemeData(backgroundColor: Colors.white),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.white,
      foregroundColor: Color(0xFF1A237E),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    textTheme: const TextTheme(
      bodyMedium: TextStyle(fontSize: 15, color: Color(0xFF212121)),
      titleMedium: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: Color(0xFF1A237E),
      ),
    ),
  );
}

/// Alias for older imports (`main.dart` historically exported this name).
ThemeData deleteFixTheme() => deleteFixLightTheme();
