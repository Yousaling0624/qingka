import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/utils/number_format.dart';

void main() {
  group('formatNutrient', () {
    test('keeps one decimal and trims trailing zeros', () {
      expect(formatNutrient(147), '147');
      expect(formatNutrient(147.0), '147');
      expect(formatNutrient(147.2), '147.2');
      expect(formatNutrient(21.66), '21.7');
      expect(formatNutrient(0.04), '0');
    });

    test('handles invalid values without printing NaN', () {
      expect(formatNutrient(double.nan), '—');
      expect(formatNutrient(double.infinity), '—');
      expect(formatNutrient(-0.01), '0');
    });
  });

  group('formatEditableNumber', () {
    test('keeps enough precision for editing', () {
      expect(formatEditableNumber(50), '50');
      expect(formatEditableNumber(50.5), '50.5');
      expect(formatEditableNumber(50.125), '50.125');
      expect(formatEditableNumber(60.0), '60');
      expect(formatEditableNumber(1.23456), '1.2346');
    });
  });

  group('formatPortion', () {
    test('shows unit amount and grams together', () {
      expect(
        formatPortion(grams: 75, unitLabel: '个', unitAmount: 1.5),
        '1.5个 · 75 g',
      );
      expect(formatPortion(grams: 75), '75 g');
      expect(
        formatPortion(grams: 75, unitLabel: '克', unitAmount: 75),
        '75克 · 75 g',
      );
    });
  });

  group('parseInputNumber', () {
    test('parses decimals and rejects invalid text', () {
      expect(parseInputNumber('1.5'), 1.5);
      expect(parseInputNumber(' 1,200 '), 1200);
      expect(parseInputNumber(''), isNull);
      expect(parseInputNumber('abc'), isNull);
      expect(parseInputNumber('Infinity'), isNull);
    });
  });

  group('validatePortionGrams', () {
    test('accepts 0.1 through 3000 grams', () {
      expect(validatePortionGrams(0.1), isNull);
      expect(validatePortionGrams(1), isNull);
      expect(validatePortionGrams(3000), isNull);
    });

    test('rejects empty, zero and absurd values', () {
      expect(validatePortionGrams(null), isNotNull);
      expect(validatePortionGrams(0), isNotNull);
      expect(validatePortionGrams(0.05), isNotNull);
      expect(validatePortionGrams(3000.1), isNotNull);
      expect(validatePortionGrams(double.nan), isNotNull);
    });
  });

  group('validateUnitGrams', () {
    test('accepts 0.1 through 3000 grams', () {
      expect(validateUnitGrams(0.1), isNull);
      expect(validateUnitGrams(300), isNull);
      expect(validateUnitGrams(3000), isNull);
    });

    test('rejects empty, zero, negative and huge values', () {
      expect(validateUnitGrams(null), isNotNull);
      expect(validateUnitGrams(0), isNotNull);
      expect(validateUnitGrams(-1), isNotNull);
      expect(validateUnitGrams(3000.1), isNotNull);
      expect(validateUnitGrams(double.infinity), isNotNull);
    });
  });
}
