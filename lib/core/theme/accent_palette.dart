import 'dart:math' as math;

import 'package:flutter/material.dart';

/// One selectable accent seed.
///
/// Only the seed is stored. Everything else (strong/soft/foreground) is
/// derived by [AccentPalette], so custom colors behave exactly like presets.
@immutable
class AccentPreset {
  const AccentPreset({
    required this.id,
    required this.label,
    required this.seed,
  });

  final String id;
  final String label;
  final Color seed;

  static const fog = AccentPreset(
    id: 'fog',
    label: '雾蓝',
    seed: Color(0xFF5B8DEF),
  );
  static const teal = AccentPreset(
    id: 'teal',
    label: '水鸭青',
    seed: Color(0xFF2B9A9A),
  );
  static const coral = AccentPreset(
    id: 'coral',
    label: '珊瑚',
    seed: Color(0xFFF0705A),
  );
  static const amber = AccentPreset(
    id: 'amber',
    label: '琥珀',
    seed: Color(0xFFE8A33D),
  );
  static const wisteria = AccentPreset(
    id: 'wisteria',
    label: '紫藤',
    seed: Color(0xFF8E7CC3),
  );
  static const pine = AccentPreset(
    id: 'pine',
    label: '松绿',
    seed: Color(0xFF4FA66B),
  );

  static const values = [fog, coral, amber, teal, wisteria, pine];

  static const fallback = fog;

  static AccentPreset byId(String? id) {
    for (final preset in values) {
      if (preset.id == id) return preset;
    }
    return fallback;
  }
}

/// Derived accent colors for one surface.
///
/// The derivation intentionally follows the product rules:
/// * [accent] stays close to the chosen seed and is used for graphics.
/// * [accentStrong] starts at HSL lightness -12% and keeps darkening until it
///   reaches WCAG AA (4.5:1) against the card it is drawn on.
/// * [accentSoft] is the seed at 12% alpha composited over the card.
/// * [onAccent] is the readable foreground for [accentStrong].
@immutable
class AccentPalette {
  const AccentPalette._({
    required this.seed,
    required this.accent,
    required this.accentStrong,
    required this.accentSoft,
    required this.onAccent,
    required this.surface,
    required this.brightness,
  });

  final Color seed;
  final Color accent;
  final Color accentStrong;
  final Color accentSoft;
  final Color onAccent;
  final Color surface;
  final Brightness brightness;

  static const Color defaultSeed = Color(0xFF5B8DEF);

  factory AccentPalette.fromSeed(
    Color seed, {
    Color surface = Colors.white,
    Brightness brightness = Brightness.light,
  }) {
    final opaqueSeed = seed.withValues(alpha: 1);
    final hsl = HSLColor.fromColor(opaqueSeed);
    final startLightness =
        (hsl.lightness + (brightness == Brightness.light ? -0.12 : 0.10)).clamp(
          0.0,
          1.0,
        );
    var strong = hsl.withLightness(startLightness).toColor();

    strong = _ensureContrast(
      strong,
      surface,
      minimum: 4.5,
      preferDarker: brightness == Brightness.light,
    );

    final soft = Color.alphaBlend(
      opaqueSeed.withValues(
        alpha: brightness == Brightness.light ? 0.12 : 0.20,
      ),
      surface,
    );

    // Links and tags sit on accentSoft, so the strong tone must win there too.
    strong = _ensureContrast(
      strong,
      soft,
      minimum: 4.5,
      preferDarker: brightness == Brightness.light,
    );

    final whiteOnStrong = contrastRatio(Colors.white, strong);
    final onAccent = whiteOnStrong >= 4.5
        ? Colors.white
        : contrastRatio(Colors.black, strong) >= 4.5
        ? Colors.black
        : Colors.white;

    // Data colours are lifted ~8% in dark mode. accentStrong is derived from
    // the raw seed above so filled buttons keep their contrast.
    final accent = brightness == Brightness.dark
        ? hsl.withLightness((hsl.lightness + 0.08).clamp(0.0, 1.0)).toColor()
        : opaqueSeed;

    return AccentPalette._(
      seed: opaqueSeed,
      accent: accent,
      accentStrong: strong,
      accentSoft: soft,
      onAccent: onAccent,
      surface: surface,
      brightness: brightness,
    );
  }

  factory AccentPalette.fromPreset(
    AccentPreset preset, {
    Color surface = Colors.white,
    Brightness brightness = Brightness.light,
  }) => AccentPalette.fromSeed(
    preset.seed,
    surface: surface,
    brightness: brightness,
  );

  /// Moves [foreground] lighter or darker until it reaches [minimum] contrast
  /// against [background]. Returns the closest reachable color when the
  /// requested ratio is impossible.
  static Color ensureContrast(
    Color foreground,
    Color background, [
    double minimum = 4.5,
  ]) {
    return _ensureContrast(
      foreground,
      background,
      minimum: minimum,
      preferDarker: background.computeLuminance() > 0.45,
    );
  }

  static Color _ensureContrast(
    Color foreground,
    Color background, {
    required double minimum,
    required bool preferDarker,
  }) {
    if (contrastRatio(foreground, background) >= minimum) return foreground;

    final hsl = HSLColor.fromColor(foreground);
    final directions = preferDarker ? const [-1.0, 1.0] : const [1.0, -1.0];
    Color best = foreground;
    var bestRatio = contrastRatio(foreground, background);

    for (final direction in directions) {
      var lightness = hsl.lightness;
      for (var i = 0; i < 100; i++) {
        lightness = (lightness + direction * 0.01).clamp(0.0, 1.0);
        final candidate = hsl.withLightness(lightness).toColor();
        final ratio = contrastRatio(candidate, background);
        if (ratio > bestRatio) {
          best = candidate;
          bestRatio = ratio;
        }
        if (ratio >= minimum) return candidate;
        if (lightness <= 0.0 || lightness >= 1.0) break;
      }
    }
    return best;
  }

  /// WCAG 2.x relative-luminance contrast ratio.
  static double contrastRatio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final lighter = math.max(la, lb);
    final darker = math.min(la, lb);
    return (lighter + 0.05) / (darker + 0.05);
  }

  @override
  bool operator ==(Object other) =>
      other is AccentPalette &&
      other.seed == seed &&
      other.accent == accent &&
      other.accentStrong == accentStrong &&
      other.accentSoft == accentSoft &&
      other.onAccent == onAccent &&
      other.surface == surface &&
      other.brightness == brightness;

  @override
  int get hashCode => Object.hash(
    seed,
    accent,
    accentStrong,
    accentSoft,
    onAccent,
    surface,
    brightness,
  );
}
