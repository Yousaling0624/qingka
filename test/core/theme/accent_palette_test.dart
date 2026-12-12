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

    test('default seed is the requested teal', () {
      expect(AccentPalette.defaultSeed, const Color(0xFF2B9A9A));
      expect(AccentPreset.values.first.seed, AccentPalette.defaultSeed);
      expect(AccentPreset.values.first.label, '水鸭青');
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
      const surface = Color(0xFF151F1C);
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
  });
}
