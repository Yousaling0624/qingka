import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:qingka/core/data/meal_combos.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/meal_combo_service.dart';

AiFoodItem _item(
  String name, {
  required double grams,
  required double calories,
  double protein = 10,
  double fat = 8,
  double carbs = 20,
  double sodium = 300,
  double confidence = 0.7,
}) {
  return AiFoodItem(
    name: name,
    grams: grams,
    calories: calories,
    proteinG: protein,
    fatG: fat,
    carbsG: carbs,
    sodiumMg: sodium,
    confidence: confidence,
  );
}

void main() {
  const service = MealComboService();

  group('meal combo data', () {
    test('has at least 80 unique whole-meal estimates', () {
      expect(mealCombos.length, greaterThanOrEqualTo(80));
      final names = mealCombos.map((combo) => combo.name).toSet();
      expect(names.length, mealCombos.length);
      for (final combo in mealCombos) {
        expect(combo.portionGrams, greaterThan(0));
        expect(combo.calories, greaterThan(0));
        expect(combo.proteinG, greaterThanOrEqualTo(0));
        expect(combo.fatG, greaterThanOrEqualTo(0));
        expect(combo.carbsG, greaterThanOrEqualTo(0));
        expect(combo.sodiumMg, greaterThanOrEqualTo(0));
        expect(combo.category, '套餐');
        expect(combo.estimated, isTrue);
        expect(combo.mains, isNotEmpty);
        expect(combo.keywords, isNotEmpty);
      }
    });

    test('contains the black-pepper pork chop rice combo', () {
      final combo = MealComboLibrary.exact('黑椒猪扒饭');
      expect(combo, isNotNull);
      expect(combo!.mains, containsAll(<String>['黑椒', '猪扒', '猪排']));
      expect(combo.calories, inInclusiveRange(700, 1100));
    });

    test('resolves aliases and refuses overly broad queries', () {
      expect(MealComboLibrary.byName('黑椒猪排饭')?.name, '黑椒猪扒饭');
      expect(MealComboLibrary.byName('猪排饭')?.name, '黑椒猪扒饭');
      expect(MealComboLibrary.byName('黑椒'), isNull);
      expect(MealComboLibrary.searchNames('叉烧饭'), contains('蜜汁叉烧饭'));
    });

    test('does not match generic ingredient keywords', () {
      // "猪肉" is a keyword of 卤肉饭, but 猪肉玉米包 is its own dish.
      expect(MealComboLibrary.byName('猪肉玉米包'), isNull);
      expect(MealComboLibrary.byName('玉米猪肉包'), isNull);
    });

    test(
      'resolver returns both the alias target and its local food row',
      () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        await db.addCustomFood(
          FoodsCompanion.insert(
            id: 'black-pepper-pork',
            name: '黑椒猪扒饭',
            category: '套餐',
            caloriesPer100g: 144,
            proteinPer100g: 10,
            fatPer100g: 8,
            carbsPer100g: 14,
            sodiumPer100g: 300,
          ),
        );

        final lookup = await MealComboResolver.resolve(db, '黑椒猪排饭');

        expect(lookup?.combo.name, '黑椒猪扒饭');
        expect(lookup?.food?.id, 'black-pepper-pork');
        expect(await MealComboResolver.resolve(db, '黑椒'), isNull);
      },
    );
  });

  group('MealComboService.mergeRecognized', () {
    test('merges the five split items into one 黑椒猪扒饭 record', () {
      final items = [
        _item(
          '黑椒煎猪排',
          grams: 150,
          calories: 340,
          protein: 26,
          fat: 24,
          carbs: 6,
          sodium: 650,
          confidence: 0.82,
        ),
        _item(
          '煎蛋盖饭',
          grams: 300,
          calories: 480,
          protein: 14,
          fat: 12,
          carbs: 76,
          sodium: 700,
          confidence: 0.75,
        ),
        _item(
          '清炒菜花',
          grams: 90,
          calories: 55,
          protein: 2,
          fat: 3,
          carbs: 5,
          sodium: 200,
          confidence: 0.6,
        ),
        _item(
          '炸春卷',
          grams: 25,
          calories: 75,
          protein: 1,
          fat: 5,
          carbs: 6,
          sodium: 120,
          confidence: 0.55,
        ),
        _item(
          '黄瓜番茄配菜',
          grams: 35,
          calories: 12,
          protein: 0.5,
          fat: 0.2,
          carbs: 2.5,
          sodium: 30,
          confidence: 0.5,
        ),
      ];

      final merged = service.mergeRecognized(items);

      expect(merged, hasLength(1));
      final combo = merged.single;
      expect(combo.name, '黑椒猪扒饭');
      expect(combo.category, '套餐');
      expect(combo.grams, closeTo(600, 0.01));
      expect(combo.calories, closeTo(962, 0.01));
      expect(combo.proteinG, closeTo(43.5, 0.01));
      expect(combo.fatG, closeTo(44.2, 0.01));
      expect(combo.carbsG, closeTo(95.5, 0.01));
      expect(combo.sodiumMg, closeTo(1700, 0.01));
      expect(combo.confidence, 0.5);
      expect(combo.components, hasLength(5));
      expect(combo.components.first.name, '黑椒煎猪排');
      expect(combo.assumptions.join(), contains('估算'));
    });

    test('keeps unmatched items and puts the merge at the first match', () {
      final items = [
        _item('清炒菜花', grams: 90, calories: 55),
        _item('黑椒煎猪排', grams: 150, calories: 340),
        _item('冻柠茶', grams: 350, calories: 120),
        _item('煎蛋盖饭', grams: 300, calories: 480),
        _item('炸春卷', grams: 25, calories: 75),
        _item('黄瓜番茄配菜', grams: 35, calories: 12),
      ];

      final merged = service.mergeRecognized(items);

      expect(merged, hasLength(2));
      expect(merged.first.name, '黑椒猪扒饭');
      expect(merged.last.name, '冻柠茶');
    });

    test('prefers the combo whose defining mains are present', () {
      final items = [
        _item('蒸排骨', grams: 200, calories: 300),
        _item('米饭', grams: 200, calories: 232),
        _item('青菜', grams: 100, calories: 30),
      ];

      final merged = service.mergeRecognized(items);

      expect(merged, hasLength(1));
      expect(merged.single.name, '排骨饭');
    });

    test('does not merge a protein with an unrelated drink', () {
      final items = [
        _item('宫保鸡丁', grams: 220, calories: 440),
        _item('可乐', grams: 330, calories: 140),
      ];

      expect(service.mergeRecognized(items), hasLength(2));
    });

    test('does not fold an already-whole combo into another combo', () {
      final items = [
        _item('黑椒猪排饭', grams: 500, calories: 800),
        _item('米饭', grams: 150, calories: 174),
      ];

      expect(service.mergeRecognized(items), hasLength(2));
    });

    test('leaves a single item untouched', () {
      final items = [_item('黑椒猪扒饭', grams: 600, calories: 862)];
      expect(service.mergeRecognized(items), same(items));
    });

    test('scaledTo scales nested components with the merged record', () {
      final items = [
        _item('黑椒煎猪排', grams: 150, calories: 340),
        _item('煎蛋盖饭', grams: 300, calories: 480),
        _item('清炒菜花', grams: 90, calories: 55),
      ];
      final merged = service.mergeRecognized(items).single;
      final scaled = merged.scaledTo(300);

      expect(scaled.grams, 300);
      expect(scaled.calories, closeTo(875 * 300 / 540, 0.01));
      expect(scaled.components, hasLength(3));
      expect(
        scaled.components.fold<double>(0, (sum, item) => sum + item.grams),
        closeTo(300, 0.01),
      );
      expect(scaled.components.first.grams, closeTo(150 * 300 / 540, 0.01));
      expect(scaled.components.first.calories, closeTo(340 * 300 / 540, 0.01));
    });
  });
}
