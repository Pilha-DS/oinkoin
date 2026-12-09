import 'package:flutter/material.dart';

/// Canonical Atena palette, mirrored from `documents/Atena-Layout-Cores.md`.
///
/// Amber is the ecosystem signature: it marks the primary action, the selected
/// item and the focus ring, never a large block of the screen. The base stays
/// ink black (dark) or paper white (light) so the amber stands out on its own.
///
/// This is the default theme only. The user-chosen "System" and "Monthly
/// Image" color options keep deriving their accent from Android/the banner.
class AtenaPalette {
  AtenaPalette._();

  // Amber — the accent, with one weight per brightness. Only the deep tone
  // has contrast as text on a light surface, so the two themes use different
  // weights of the same color.
  static const Color amber = Color(0xFFF0B429);
  static const Color amberLight = Color(0xFFF5C86B);
  static const Color amberDeep = Color(0xFF8A5A00);

  /// Text and icons drawn on top of the amber fill.
  static const Color onAmber = Color(0xFF101218);

  // Base (dark): ink black, never pure black outside the OLED "Black" style.
  static const Color darkBackground = Color(0xFF101218);
  static const Color darkContent = Color(0xFF07080B);
  static const Color darkSurface = Color(0xFF191C24);
  static const Color darkSurfaceHigh = Color(0xFF21242D);
  static const Color darkText = Color(0xFFE8F0F1);
  static const Color darkTextSoft = Color(0xFF8D9EA3);

  // Base (light): paper white.
  static const Color lightBackground = Color(0xFFFCFCFC);
  static const Color lightContent = Color(0xFFFFFFFF);
  static const Color lightSurface = Color(0xFFEFF0F1);
  static const Color lightSurfaceHigh = Color(0xFFE4E6E9);
  static const Color lightText = Color(0xFF232629);
  static const Color lightTextSoft = Color(0xFF5A5E63);

  // Semantic colors. Each one has a single meaning; do not swap them to
  // "match" a screen.
  static const Color redDark = Color(0xFFE35656);
  static const Color redLight = Color(0xFFB3261E);
  static const Color yellowDark = Color(0xFFD8D24A);
  static const Color yellowLight = Color(0xFF6F6A00);
  static const Color greenDark = Color(0xFF3DDC97);
  static const Color greenLight = Color(0xFF1E7D4E);

  /// Accent for the given brightness: bright amber on the dark base, deep
  /// amber on the light one.
  static Color amberFor(Brightness brightness) =>
      brightness == Brightness.dark ? amber : amberDeep;

  /// Text/icon color on top of [amberFor].
  static Color onAmberFor(Brightness brightness) =>
      brightness == Brightness.dark ? onAmber : Colors.white;

  /// Error, failure and destructive actions.
  static Color redFor(Brightness brightness) =>
      brightness == Brightness.dark ? redDark : redLight;

  /// Warnings and recoverable operational problems.
  static Color yellowFor(Brightness brightness) =>
      brightness == Brightness.dark ? yellowDark : yellowLight;

  /// Success, finished work, healthy state (also income amounts).
  static Color greenFor(Brightness brightness) =>
      brightness == Brightness.dark ? greenDark : greenLight;

  /// The default Material 3 scheme: amber accent on the ink/paper base.
  static ColorScheme colorScheme(Brightness brightness) =>
      brightness == Brightness.dark ? darkScheme : lightScheme;

  /// Dark scheme: amber on ink black. Surfaces step up from the window
  /// background instead of using shadows.
  static const ColorScheme darkScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: amber,
    onPrimary: onAmber,
    primaryContainer: Color(0xFF5C3F00),
    onPrimaryContainer: Color(0xFFFFDF9E),
    primaryFixed: amberLight,
    primaryFixedDim: amber,
    onPrimaryFixed: Color(0xFF241A00),
    onPrimaryFixedVariant: Color(0xFF5C3F00),
    secondary: Color(0xFFE0C68A),
    onSecondary: Color(0xFF101218),
    secondaryContainer: Color(0xFF40331A),
    onSecondaryContainer: Color(0xFFF5E3C0),
    secondaryFixed: Color(0xFFF5E3C0),
    secondaryFixedDim: Color(0xFFE0C68A),
    onSecondaryFixed: Color(0xFF241A00),
    onSecondaryFixedVariant: Color(0xFF574500),
    tertiary: Color(0xFFD8B36A),
    onTertiary: Color(0xFF101218),
    tertiaryContainer: Color(0xFF3F2E10),
    onTertiaryContainer: Color(0xFFF5DFB4),
    tertiaryFixed: Color(0xFFF5DFB4),
    tertiaryFixedDim: Color(0xFFD8B36A),
    onTertiaryFixed: Color(0xFF241A00),
    onTertiaryFixedVariant: Color(0xFF574500),
    error: redDark,
    onError: Color(0xFF101218),
    errorContainer: Color(0xFF4A1F22),
    onErrorContainer: Color(0xFFFFDADB),
    surface: darkBackground,
    onSurface: darkText,
    surfaceDim: darkContent,
    surfaceBright: darkSurfaceHigh,
    surfaceContainerLowest: darkContent,
    surfaceContainerLow: Color(0xFF14161C),
    surfaceContainer: darkSurface,
    surfaceContainerHigh: Color(0xFF1D2029),
    surfaceContainerHighest: darkSurfaceHigh,
    onSurfaceVariant: darkTextSoft,
    outline: Color(0xFF5C6A70),
    outlineVariant: Color(0xFF262A31),
    inverseSurface: darkText,
    onInverseSurface: Color(0xFF101218),
    inversePrimary: amberDeep,
    surfaceTint: amber,
  );

  /// Light scheme: deep amber on paper white.
  static const ColorScheme lightScheme = ColorScheme(
    brightness: Brightness.light,
    primary: amberDeep,
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFF8E3B0),
    onPrimaryContainer: Color(0xFF2B1B00),
    primaryFixed: amberLight,
    primaryFixedDim: amber,
    onPrimaryFixed: Color(0xFF241A00),
    onPrimaryFixedVariant: Color(0xFF5C3F00),
    secondary: Color(0xFF6F5B2E),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFF2E4C8),
    onSecondaryContainer: Color(0xFF241A00),
    secondaryFixed: Color(0xFFF2E4C8),
    secondaryFixedDim: Color(0xFFE0C68A),
    onSecondaryFixed: Color(0xFF241A00),
    onSecondaryFixedVariant: Color(0xFF574500),
    tertiary: Color(0xFF6F5B2E),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFF2E4C8),
    onTertiaryContainer: Color(0xFF241A00),
    tertiaryFixed: Color(0xFFF5DFB4),
    tertiaryFixedDim: Color(0xFFD8B36A),
    onTertiaryFixed: Color(0xFF241A00),
    onTertiaryFixedVariant: Color(0xFF574500),
    error: redLight,
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFF9DEDC),
    onErrorContainer: Color(0xFF410E0B),
    surface: lightBackground,
    onSurface: lightText,
    surfaceDim: lightSurfaceHigh,
    surfaceBright: lightContent,
    surfaceContainerLowest: lightContent,
    surfaceContainerLow: Color(0xFFF7F7F8),
    surfaceContainer: lightSurface,
    surfaceContainerHigh: Color(0xFFEBECEE),
    surfaceContainerHighest: lightSurfaceHigh,
    onSurfaceVariant: lightTextSoft,
    outline: Color(0xFF8A8E93),
    outlineVariant: Color(0xFFD5D8DB),
    inverseSurface: lightText,
    onInverseSurface: lightBackground,
    inversePrimary: amber,
    surfaceTint: amberDeep,
  );
}
