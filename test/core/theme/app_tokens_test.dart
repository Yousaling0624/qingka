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
      expect(tokens.background, const Color(0xFFF4F7F6));
      expect(tokens.card, const Color(0xFFFFFFFF));
      expect(tokens.textPrimary, const Color(0xFF16211F));
      expect(tokens.textSecondary, const Color(0xFF5B6B67));
      expect(tokens.textTertiary, const Color(0xFF93A19D));
      expect(tokens.divider, const Color(0xFFE6ECEA));
    });

    test('keeps fixed macro and warning colors', () {
      expect(tokens.protein, const Color(0xFF5B8DEF));
      expect(tokens.carbs, const Color(0xFFEDB44C));
      expect(tokens.fat, const Color(0xFFA78BDA));
      expect(tokens.sodium, const Color(0xFF9AA6A2));
      expect(tokens.warning, const Color(0xFFE8845C));
    });

    test('body and supporting type sizes meet the minimums', () {
      expect(tokens.text.body.fontSize, greaterThanOrEqualTo(14));
      expect(tokens.text.subtitle.fontSize, greaterThanOrEqualTo(13));
      expect(tokens.text.caption.fontSize, greaterThanOrEqualTo(12));
      expect(tokens.text.captionStrong.fontSize, greaterThanOrEqualTo(12));
      expect(tokens.text.nav.fontSize, greaterThanOrEqualTo(12));
    });

    test('card and spacing metrics follow the visual spec', () {
      expect(tokens.radii.card, 20);
      expect(tokens.space.card, 16);
      expect(tokens.space.gap, 12);
      expect(tokens.space.page, 16);
      expect(tokens.background, const Color(0xFFF4F7F6));
    });

    test('secondary text passes AA contrast on the card', () {
      expect(
        AccentPalette.contrastRatio(tokens.textSecondary, tokens.card),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        AccentPalette.contrastRatio(tokens.textPrimary, tokens.card),
        greaterThanOrEqualTo(7),
      );
    });
  });
}
