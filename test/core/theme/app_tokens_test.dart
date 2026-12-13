import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/theme/accent_palette.dart';
import 'package:qingka/core/theme/app_tokens.dart';

void main() {
  group('AppTokens light', () {
    final tokens = AppTokens.light(
      AccentPalette.fromSeed(AccentPalette.defaultSeed),
    );

    test('uses the agreed light base palette', () {
      expect(tokens.background, const Color(0xFFF0F1F3));
      expect(tokens.card, const Color(0xFFFFFFFF));
      expect(tokens.cardMuted, const Color(0xFFF2F3F5));
      expect(tokens.track, const Color(0xFFEDEDEF));
      expect(tokens.textPrimary, const Color(0xFF111214));
      expect(tokens.textSecondary, const Color(0xFF646A73));
      expect(tokens.textTertiary, const Color(0xFFB5B9C0));
      expect(tokens.divider, const Color(0xFFE6E7E9));
    });

    test('keeps the fixed data colors', () {
      expect(tokens.protein, const Color(0xFF5B8DEF));
      expect(tokens.carbs, const Color(0xFFF2B84B));
      expect(tokens.fat, const Color(0xFFA78BDA));
      expect(tokens.sodium, const Color(0xFF9AA0A8));
      expect(tokens.fasting, const Color(0xFFF08A3C));
      expect(tokens.warning, const Color(0xFFE8845C));
    });

    test('excess is a red with AA contrast on the card', () {
      expect(tokens.excess, isNot(tokens.warningStrong));
      expect(
        AccentPalette.contrastRatio(tokens.excess, tokens.card),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('card and spacing metrics follow the visual spec', () {
      expect(tokens.radii.card, 24);
      expect(tokens.radii.nested, 16);
      expect(tokens.radii.small, 14);
      expect(tokens.radii.button, 14);
      expect(tokens.radii.nav, 32);
      expect(tokens.space.card, 20);
      expect(tokens.space.gap, 12);
      expect(tokens.space.page, 16);
      expect(AppMetrics.inputRowHeight, 52);
      expect(AppMetrics.primaryButtonHeight, 50);
    });

    test('group labels stay quieter than card titles', () {
      expect(tokens.text.groupTitle.fontSize, 13);
      expect(tokens.text.groupTitle.fontWeight, FontWeight.w500);
      expect(tokens.text.groupTitle.color, tokens.textSecondary);
      expect(tokens.text.cardTitle.fontSize, greaterThan(13));
      expect(tokens.text.cardTitle.color, tokens.textPrimary);
      expect(tokens.text.detailTitle.fontSize, 28);
      expect(tokens.text.detailTitle.fontWeight, FontWeight.w700);
    });

    test('body and supporting type sizes meet the minimums', () {
      expect(tokens.text.body.fontSize, 14);
      expect(tokens.text.subtitle.fontSize, greaterThanOrEqualTo(13));
      expect(tokens.text.caption.fontSize, greaterThanOrEqualTo(13));
      expect(tokens.text.captionStrong.fontSize, greaterThanOrEqualTo(13));
      expect(tokens.text.nav.fontSize, greaterThanOrEqualTo(12));
      expect(tokens.text.unit.fontSize, 15);
    });

    test('numeric roles use Manrope with tabular figures', () {
      for (final style in [
        tokens.text.numberHero,
        tokens.text.numberLarge,
        tokens.text.number,
        tokens.text.numberSmall,
      ]) {
        expect(style.fontFamily, 'Manrope');
        expect(
          style.fontFeatures,
          contains(const FontFeature.tabularFigures()),
        );
      }
    });

    test('body text keeps AAA contrast on the card', () {
      expect(
        AccentPalette.contrastRatio(tokens.textPrimary, tokens.card),
        greaterThanOrEqualTo(7),
      );
      expect(
        AccentPalette.contrastRatio(tokens.textPrimary, tokens.background),
        greaterThanOrEqualTo(7),
      );
    });

    test('supporting copy clears AA on every light surface', () {
      for (final surface in [
        tokens.card,
        tokens.background,
        tokens.cardMuted,
      ]) {
        expect(
          AccentPalette.contrastRatio(tokens.textSecondary, surface),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          AccentPalette.contrastRatio(tokens.text.caption.color!, surface),
          greaterThanOrEqualTo(4.5),
        );
      }
    });

    test('feature colours are mapped consistently', () {
      expect(tokens.featureAi, tokens.fat);
      expect(tokens.featureHealth, tokens.accent);
      expect(tokens.featureFasting, tokens.fasting);
      expect(tokens.featureBackup, tokens.carbs);
      expect(tokens.featureTargets, tokens.accentStrong);
      expect(tokens.featureDanger, tokens.warningStrong);
    });
  });

  group('AppTokens dark', () {
    final palette = AccentPalette.fromSeed(
      AccentPalette.defaultSeed,
      surface: AppTokens.darkCard,
      brightness: Brightness.dark,
    );
    final tokens = AppTokens.dark(palette);

    test('uses the already-lifted dark accent without lifting it twice', () {
      expect(tokens.accent, palette.accent);
    });

    test('uses the agreed dark base palette', () {
      expect(tokens.background, const Color(0xFF0B0B0C));
      expect(tokens.card, const Color(0xFF1C1C1E));
      expect(tokens.cardMuted, const Color(0xFF2A2A2C));
      expect(tokens.track, const Color(0xFF2C2C2E));
      expect(tokens.textPrimary, const Color(0xFFF5F5F7));
      expect(tokens.textSecondary, const Color(0xFF949499));
      expect(tokens.textTertiary, const Color(0xFF5C5C61));
    });

    test('excess keeps AA contrast on the dark card', () {
      expect(
        AccentPalette.contrastRatio(tokens.excess, tokens.card),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('lifts data colors by about 8% lightness', () {
      final light = AppTokens.light(
        AccentPalette.fromSeed(AccentPalette.defaultSeed),
      );
      for (final pair in [
        (tokens.protein, light.protein),
        (tokens.carbs, light.carbs),
        (tokens.fat, light.fat),
        (tokens.fasting, light.fasting),
      ]) {
        final darkHsl = HSLColor.fromColor(pair.$1);
        final lightHsl = HSLColor.fromColor(pair.$2);
        expect(
          darkHsl.lightness,
          closeTo((lightHsl.lightness + 0.08).clamp(0.0, 1.0), 0.005),
        );
      }
    });

    test('body text keeps AAA contrast on the card', () {
      expect(
        AccentPalette.contrastRatio(tokens.textPrimary, tokens.card),
        greaterThanOrEqualTo(7),
      );
    });

    test('nav surfaces are translucent in both modes', () {
      final light = AppTokens.light(
        AccentPalette.fromSeed(AccentPalette.defaultSeed),
      );
      expect(light.glass.a, closeTo(0.70, 0.01));
      expect(tokens.glass.a, closeTo(0.70, 0.01));
      expect(light.navStyle, NavStyle.glass);
      expect(tokens.navStyle, NavStyle.glass);
    });
  });

  group('supporting copy across accents', () {
    for (final preset in AccentPreset.values) {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        test('${preset.label} ${brightness.name} keeps AA', () {
          final surface = brightness == Brightness.light
              ? AppTokens.lightCard
              : AppTokens.darkCard;
          final palette = AccentPalette.fromPreset(
            preset,
            surface: surface,
            brightness: brightness,
          );
          final tokens = brightness == Brightness.light
              ? AppTokens.light(palette)
              : AppTokens.dark(palette);
          for (final background in [
            tokens.card,
            tokens.background,
            tokens.cardMuted,
          ]) {
            expect(
              AccentPalette.contrastRatio(
                tokens.text.caption.color!,
                background,
              ),
              greaterThanOrEqualTo(4.5),
            );
          }
        });
      }
    }
  });
}
