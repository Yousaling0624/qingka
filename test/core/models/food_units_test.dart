import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/food_units.dart';

void main() {
  group('FoodUnit JSON', () {
    test('round-trips valid units and drops duplicates', () {
      final raw = encodeFoodUnits(const [
        FoodUnit(label: ' 个 ', grams: 50),
        FoodUnit(label: '个', grams: 80),
        FoodUnit(label: '片', grams: 10),
        FoodUnit(label: '', grams: 10),
        FoodUnit(label: '坏', grams: 0),
      ]);

      expect(raw, '[{"label":"个","grams":50.0},{"label":"片","grams":10.0}]');
      expect(decodeFoodUnits(raw), const [
        FoodUnit(label: '个', grams: 50),
        FoodUnit(label: '片', grams: 10),
      ]);
    });

    test('ignores malformed JSON', () {
      expect(decodeFoodUnits(''), isEmpty);
      expect(decodeFoodUnits('not json'), isEmpty);
      expect(decodeFoodUnits('{}'), isEmpty);
      expect(decodeFoodUnits('[{"label":"个"}]'), isEmpty);
    });

    test('encodes an empty list as []', () {
      expect(encodeFoodUnits(const []), '[]');
    });
  });

  group('legacyUnitFromPortionLabel', () {
    test('converts one serving to grams', () {
      expect(
        legacyUnitFromPortionLabel('1个', 100),
        const FoodUnit(label: '个', grams: 100),
      );
      expect(
        legacyUnitFromPortionLabel('1 碗', 150),
        const FoodUnit(label: '碗', grams: 150),
      );
    });

    test('divides a multi-unit label', () {
      expect(
        legacyUnitFromPortionLabel('2片', 50),
        const FoodUnit(label: '片', grams: 25),
      );
      expect(
        legacyUnitFromPortionLabel('10个', 200),
        const FoodUnit(label: '个', grams: 20),
      );
      expect(
        legacyUnitFromPortionLabel('半个', 100),
        const FoodUnit(label: '个', grams: 200),
      );
    });

    test('does not treat grams or unparseable labels as units', () {
      expect(legacyUnitFromPortionLabel('100g', 100), isNull);
      expect(legacyUnitFromPortionLabel('100 克', 100), isNull);
      expect(legacyUnitFromPortionLabel('一份', 100), isNull);
      expect(legacyUnitFromPortionLabel('', 100), isNull);
    });
  });

  group('resolveFoodUnits', () {
    test('prefers explicit units over the legacy label', () {
      final units = resolveFoodUnits(
        unitsJson: encodeFoodUnits(const [FoodUnit(label: '个', grams: 50)]),
        portionLabel: '2片',
        portionGrams: 50,
      );
      expect(units, const [FoodUnit(label: '个', grams: 50)]);
    });

    test('falls back to the legacy label for old rows', () {
      final units = resolveFoodUnits(
        unitsJson: '[]',
        portionLabel: '1碗',
        portionGrams: 150,
      );
      expect(units, const [FoodUnit(label: '碗', grams: 150)]);
    });
  });

  group('preferredUnit', () {
    test('picks the longest matching label', () {
      const units = [
        FoodUnit(label: '个', grams: 50),
        FoodUnit(label: '大个', grams: 100),
      ];
      expect(preferredUnit(units, '1大个'), units[1]);
      expect(preferredUnit(units, '1个'), units[0]);
      expect(preferredUnit(units, '100g'), units[0]);
      expect(preferredUnit(const [], '1个'), isNull);
    });
  });

  group('amountForPortion', () {
    test('converts grams to unit count', () {
      expect(
        amountForPortion(
          portionGrams: 75,
          unit: const FoodUnit(label: '个', grams: 50),
        ),
        1.5,
      );
      expect(amountForPortion(portionGrams: 75, unit: null), 75);
    });
  });
}
