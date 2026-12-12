import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/theme/accent_palette.dart';

void main() {
  group('AccentPalette derivation', () {
    test('every preset keeps accessible strong and on-accent colors', () {
      for (final preset in AccentPreset.values) {
        final palette = AccentPalette.fromSeed(preset.seed);
        expect(
          AccentPalette.contrastRatio(palette.accentStrong, Colors.white),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.label} strong must pass AA on white',
        );
        expect(
          AccentPalette.contrastRatio(palette.accentStrong, palette.accentSoft),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.label} strong must pass AA on accentSoft',
        );
        expect(
          AccentPalette.contrastRatio(palette.onAccent, palette.accentStrong),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.label} onAccent must pass AA on strong',
        );
      }
    });

    test('fog is the default accent and leads the preset list', () {
      expect(AccentPalette.defaultSeed, const Color(0xFF5B8DEF));
      expect(AccentPreset.fallback, AccentPreset.fog);
      expect(AccentPreset.values.first, AccentPreset.fog);
      expect(AccentPreset.fog.label, '雾蓝');
      expect(AccentPreset.values.map((preset) => preset.id), [
        'fog',
        'coral',
        'amber',
        'teal',
        'wisteria',
        'pine',
      ]);
    });

    test('accentSoft is the seed composited at 12% over white', () {
      const seed = Color(0xFFF0705A);
      final palette = AccentPalette.fromSeed(seed);
      expect(
        palette.accentSoft,
        Color.alphaBlend(seed.withValues(alpha: 0.12), Colors.white),
      );
    });

    test('custom colors derive the same accessible variants', () {
      const custom = Color(0xFF123456);
      final palette = AccentPalette.fromSeed(custom);
      expect(palette.seed, custom);
      expect(
        AccentPalette.contrastRatio(palette.accentStrong, Colors.white),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('dark palette keeps strong readable on the dark card', () {
      const surface = Color(0xFF1C1C1E);
      for (final preset in AccentPreset.values) {
        final palette = AccentPalette.fromSeed(
          preset.seed,
          surface: surface,
          brightness: Brightness.dark,
        );
        expect(
          AccentPalette.contrastRatio(palette.accentStrong, surface),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.label} strong must pass AA on dark card',
        );
      }
    });

    test('dark accent is roughly 8% lighter than the seed', () {
      for (final preset in AccentPreset.values) {
        final palette = AccentPalette.fromSeed(
          preset.seed,
          surface: const Color(0xFF1C1C1E),
          brightness: Brightness.dark,
        );
        final seedHsl = HSLColor.fromColor(preset.seed);
        final accentHsl = HSLColor.fromColor(palette.accent);
        expect(
          accentHsl.lightness,
          closeTo((seedHsl.lightness + 0.08).clamp(0.0, 1.0), 0.005),
          reason: '${preset.label} data accent should lift 8% in dark mode',
        );
      }
    });
  });
}
