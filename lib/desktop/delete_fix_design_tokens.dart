import 'package:flutter/material.dart';

/// Shared knobs for the app's visual identity; code/diagnostic text may override them.
abstract final class DeleteFixDesignTokens {
  static const Color accent = Color(0xFF2563EB);
  static const Color scaffoldBackground = Color(0xFFF5F7FB);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color outline = Color(0xFFE2E8F0);
  static const Color primaryText = Color(0xFF1F2937);
  static const Color secondaryText = Color(0xFF64748B);
  static const Color titleText = Color(0xFF172B4D);
  static const String? fontFamily = null; // null keeps the platform default.
  static const double bodyFontSize = 14;
  static const double titleFontSize = 17;
  static const double radius = 14;
}
