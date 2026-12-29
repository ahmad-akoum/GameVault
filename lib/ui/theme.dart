import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/vault_gradient.dart';

LinearGradient? vaultBackdrop(ThemeData theme, VaultGradient? settings) {
  if (settings == null || settings.intensity == 0) return null;
  final angle = settings.direction * math.pi / 180;
  final end = Alignment(math.cos(angle), math.sin(angle));
  return LinearGradient(
    begin: Alignment(-end.x, -end.y),
    end: end,
    colors: settings.colors
        .map(
          (color) => Color.lerp(
            theme.colorScheme.surface,
            appearanceSurface(color, theme.brightness),
            settings.intensity,
          )!,
        )
        .toList(),
  );
}

// Custom hues adapt to the selected mode so every surface remains readable.
Color appearanceSurface(int value, Brightness brightness) {
  final color = HSLColor.fromColor(Color(value));
  final lightness = brightness == Brightness.dark
      ? color.lightness.clamp(0.03, 0.20)
      : color.lightness.clamp(0.85, 0.98);
  return color.withLightness(lightness).toColor();
}

ThemeData vaultTheme(
  Brightness brightness,
  int accent, {
  int? background,
  int? surface,
}) {
  final dark = brightness == Brightness.dark;
  final seeded = ColorScheme.fromSeed(
    seedColor: Color(accent),
    brightness: brightness,
  );
  final bg = background == null
      ? (dark ? const Color(0xff0b111b) : const Color(0xffedf2f6))
      : appearanceSurface(background, brightness);
  final panel = surface == null
      ? (dark ? const Color(0xff131d2b) : const Color(0xfffafcfe))
      : appearanceSurface(surface, brightness);
  var primary = dark && Color(accent).computeLuminance() >= 0.2
      ? Color(accent)
      : seeded.primary;
  double contrast(Color a, Color b) {
    final x = a.computeLuminance(), y = b.computeLuminance();
    return (x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05));
  }

  for (
    var i = 0;
    i < 20 && (contrast(primary, bg) < 4.5 || contrast(primary, panel) < 4.5);
    i++
  ) {
    primary = Color.lerp(primary, dark ? Colors.white : Colors.black, .15)!;
  }
  final ink = dark ? const Color(0xfff4f7fc) : const Color(0xff132031);
  final highest = Color.lerp(panel, ink, .04)!;
  var muted = Color.lerp(ink, panel, .29)!;
  while ([bg, panel, highest].any((color) => contrast(muted, color) < 4.5) &&
      muted != ink) {
    muted = Color.lerp(muted, ink, .2)!;
    if (contrast(muted, ink) < 1.01) muted = ink;
  }
  final scheme = seeded.copyWith(
    surface: bg,
    onSurface: ink,
    onSurfaceVariant: muted,
    surfaceContainer: panel,
    surfaceContainerLow: Color.lerp(
      bg,
      dark ? Colors.black : Colors.white,
      dark ? .18 : .70,
    ),
    surfaceContainerHigh: Color.lerp(panel, ink, .035),
    surfaceContainerHighest: highest,
    primary: primary,
    onPrimary: primary.computeLuminance() > 0.179
        ? const Color(0xff0b111b)
        : Colors.white,
    outlineVariant: Color.lerp(panel, ink, dark ? .115 : .18),
  );
  final radius = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(10),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
    fontFamily: 'Segoe UI',
    scaffoldBackgroundColor: scheme.surface,
    visualDensity: VisualDensity.compact,
    textTheme: TextTheme(
      headlineLarge: TextStyle(
        fontSize: 34,
        fontWeight: FontWeight.w700,
        letterSpacing: -1.25,
        color: scheme.onSurface,
      ),
      headlineMedium: TextStyle(
        fontSize: 25,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.5,
        color: scheme.onSurface,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        letterSpacing: -.45,
        color: scheme.onSurface,
      ),
      titleMedium: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
      bodyMedium: TextStyle(fontSize: 14, height: 1.5, color: scheme.onSurface),
      bodySmall: TextStyle(
        fontSize: 12,
        height: 1.4,
        color: scheme.onSurfaceVariant,
      ),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: radius,
        minimumSize: const Size(0, 38),
        padding: const EdgeInsets.symmetric(horizontal: 18),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: radius,
        minimumSize: const Size(0, 38),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: radius),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: scheme.surfaceContainer,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
    ),
    dialogTheme: DialogThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      backgroundColor: panel,
      surfaceTintColor: Colors.transparent,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: panel,
      shape: radius.copyWith(side: BorderSide(color: scheme.outlineVariant)),
      elevation: 9,
      surfaceTintColor: Colors.transparent,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: scheme.inverseSurface,
      shape: radius,
      behavior: SnackBarBehavior.floating,
      contentTextStyle: TextStyle(
        color: scheme.onInverseSurface,
        fontWeight: FontWeight.w500,
      ),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      collapsedIconColor: scheme.onSurfaceVariant,
      iconColor: primary,
      shape: radius,
      collapsedShape: radius,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: panel,
      selectedColor: Color.alphaBlend(primary.withValues(alpha: .15), panel),
      side: BorderSide(color: scheme.outlineVariant),
      shape: radius,
      checkmarkColor: primary,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: panel,
      shape: radius.copyWith(side: BorderSide(color: scheme.outlineVariant)),
    ),
    tooltipTheme: const TooltipThemeData(
      waitDuration: Duration(milliseconds: 450),
    ),
  );
}
