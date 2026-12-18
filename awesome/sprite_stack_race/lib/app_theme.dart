import 'package:flutter/material.dart';

/// Colours the whole game shares. Keep the palette here instead of scattering
/// hex literals through the screens.
abstract final class RaceColors {
  /// Near-black blue, darker than the asphalt so the UI reads as a cockpit.
  static const Color background = Color(0xFF0A0D12);

  /// Cards and panels.
  static const Color surface = Color(0xFF141922);
  static const Color surfaceHigh = Color(0xFF1D2431);

  /// F1-ish red, used for the primary action and highlights.
  static const Color accent = Color(0xFFE10600);
  static const Color accentSoft = Color(0xFFFF6A3D);

  /// Muted lines, borders and the circuit drawing.
  static const Color line = Color(0xFF2A3140);

  /// Ground shadow under every sprite (car, scenery, garage preview).
  ///
  /// The package's default is a light grey tuned for its white demo backdrop;
  /// on this dark scene it reads as a pale patch next to the car instead of a
  /// shadow. A dark translucent tint is what the old race cache used.
  static const Color spriteShadow = Color(0x55000000);
}

/// Dark, high-contrast theme with tight display type, so the home screen looks
/// like a race poster rather than a settings page.
ThemeData buildRaceTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: RaceColors.accent,
    brightness: Brightness.dark,
  ).copyWith(
    surface: RaceColors.surface,
    primary: RaceColors.accent,
    onPrimary: Colors.white,
  );

  final base = ThemeData(colorScheme: scheme, useMaterial3: true);

  return base.copyWith(
    scaffoldBackgroundColor: RaceColors.background,
    dividerColor: RaceColors.line,
    textTheme: base.textTheme.copyWith(
      displayLarge: base.textTheme.displayLarge?.copyWith(
        fontWeight: FontWeight.w900,
        letterSpacing: -2,
        height: 0.92,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
      ),
      labelLarge: base.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: 0.4,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: RaceColors.accent,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 54),
        padding: const EdgeInsets.symmetric(horizontal: 26),
        textStyle: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
        ),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(14)),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 46),
        side: const BorderSide(color: RaceColors.line),
        textStyle: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
      ),
    ),
  );
}
