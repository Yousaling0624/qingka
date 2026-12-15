import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/recommendation_engine.dart';
import 'package:qingka/core/utils/nutrition.dart';

import '../../support/fixtures.dart';

void main() {
  const targets = MacroTargets(
    calories: 1800,
    proteinG: 120,
    fatG: 60,
    carbsG: 195,
    sodiumMg: 2000,
  );

  List<Food> breakfastFoods() => [
    makeFood(
      id: 'oat',
      name: '燕麦',
      category: '主食',
      caloriesPer100g: 380,
      proteinPer100g: 13,
    ),
    makeFood(
      id: 'egg',
      name: '鸡蛋',
      category: '肉蛋',
      caloriesPer100g: 144,
      proteinPer100g: 13,
    ),
    makeFood(
      id: 'soy',
      name: '豆浆',
      category: '豆奶',
      caloriesPer100g: 31,
      proteinPer100g: 3,
    ),
    makeFood(
      id: 'apple',
      name: '苹果',
      category: '水果',
      caloriesPer100g: 52,
      proteinPer100g: 0.3,
    ),
  ];

  test('returns up to three recommendations from breakfast categories', () {
    final recs = const RecommendationEngine().build(
      foods: breakfastFoods(),
      totals: DayTotals.zero,
      targets: targets,
      now: DateTime(2026, 1, 15, 8),
    );

    expect(recs, isNotEmpty);
    expect(recs.length, lessThanOrEqualTo(3));
    expect(recs.first.title, '主推荐');
    for (final rec in recs) {
      expect(rec.items, isNotEmpty);
      for (final item in rec.items) {
        expect(const {'主食', '肉蛋', '豆奶', '水果'}, contains(item.food.category));
      }
    }
  });

  test('is deterministic for the same seed, day and hour', () {
    final now = DateTime(2026, 1, 15, 8);
    final first = const RecommendationEngine().build(
      foods: breakfastFoods(),
      totals: DayTotals.zero,
      targets: targets,
      now: now,
      seed: 7,
    );
    final second = const RecommendationEngine().build(
      foods: breakfastFoods(),
      totals: DayTotals.zero,
      targets: targets,
      now: now,
      seed: 7,
    );

    String signature(List<MealRecommendation> recs) => recs
        .map((rec) => rec.items.map((item) => item.food.id).join(','))
        .join('|');

    expect(signature(first), signature(second));
  });

  test('filters avoided foods', () {
    final recs = const RecommendationEngine().build(
      foods: [makeFood(id: 'peanut', name: '花生酱', category: '豆奶')],
      totals: DayTotals.zero,
      targets: targets,
      now: DateTime(2026, 1, 15, 8),
      avoid: const {'花生'},
    );

    expect(recs, isEmpty);
  });

  test('returns empty when no food matches the meal categories', () {
    final dishOnly = [makeFood(id: 'dish', name: '红烧肉', category: '菜品')];

    expect(
      const RecommendationEngine().build(
        foods: dishOnly,
        totals: DayTotals.zero,
        targets: targets,
        now: DateTime(2026, 1, 15, 8),
      ),
      isEmpty,
    );
    expect(
      const RecommendationEngine().build(
        foods: dishOnly,
        totals: DayTotals.zero,
        targets: targets,
        now: DateTime(2026, 1, 15, 12),
      ),
      isNotEmpty,
    );
  });

  test('returns empty for an empty food library', () {
    expect(
      const RecommendationEngine().build(
        foods: const [],
        totals: DayTotals.zero,
        targets: targets,
        now: DateTime(2026, 1, 15, 12),
      ),
      isEmpty,
    );
  });

  test('keeps breakfast near the breakfast share of the daily target', () {
    final recs = const RecommendationEngine().build(
      foods: breakfastFoods(),
      totals: DayTotals.zero,
      targets: targets,
      now: DateTime(2026, 1, 15, 8),
    );

    expect(recs, isNotEmpty);
    // 1800 * 25% = 450 kcal; the local engine should stay near that budget.
    for (final rec in recs) {
      expect(rec.calories, lessThan(700));
    }
  });
}
