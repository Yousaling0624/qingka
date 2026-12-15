import 'dart:math';

import '../db/app_database.dart';
import '../models/models.dart';
import '../utils/dates.dart';
import '../utils/meal_allocation.dart';
import '../utils/nutrition.dart';

class RecommendationEngine {
  const RecommendationEngine();

  List<MealRecommendation> build({
    required List<Food> foods,
    required DayTotals totals,
    required MacroTargets targets,
    required DateTime now,
    int seed = 0,
    Set<String> avoid = const {},
    Set<String> loggedMeals = const {},
  }) {
    final mealType = mealTypeForTime(now);
    final plan = buildMealBudgetPlan(
      targets: targets,
      totals: totals,
      now: now,
      loggedMeals: loggedMeals,
    );
    final mealCalories = plan.currentCalories;
    final mealProtein = plan.currentProteinG;

    final candidates = RecommendationEngine.candidatesForMeal(
      foods: foods,
      mealType: mealType,
      avoid: avoid,
    );
    if (candidates.isEmpty) return const [];

    final random = Random(seed + now.day * 131 + now.hour * 17);
    final shuffled = [...candidates]..shuffle(random);
    final used = <String>{};
    final results = <MealRecommendation>[];

    for (var i = 0; i < 3; i++) {
      final rec = _buildOne(
        shuffled: shuffled,
        used: used,
        mealType: mealType,
        remainingCalories: mealCalories,
        remainingProtein: mealProtein,
        index: i,
      );
      if (rec != null) results.add(rec);
    }
    return results;
  }

  /// Shared candidate filter for the local engine and AI recommendations.
  ///
  /// Keeps foods whose category fits [mealType], drops near-zero calorie
  /// items and names containing an avoided token. Returns a new list.
  static List<Food> candidatesForMeal({
    required List<Food> foods,
    required String mealType,
    required Set<String> avoid,
  }) {
    final allowed = switch (mealType) {
      'breakfast' => {'主食', '肉蛋', '豆奶', '水果'},
      'snack' => {'水果', '豆奶', '零食', '饮品'},
      _ => {'主食', '肉蛋', '水产', '蔬菜', '菜品', '豆奶', '汤粥'},
    };
    return foods.where((food) {
      if (!allowed.contains(food.category)) return false;
      if (food.caloriesPer100g < 10) return false;
      final name = food.name.toLowerCase();
      for (final token in avoid) {
        if (token.trim().isNotEmpty &&
            name.contains(token.trim().toLowerCase())) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  MealRecommendation? _buildOne({
    required List<Food> shuffled,
    required Set<String> used,
    required String mealType,
    required double remainingCalories,
    required double remainingProtein,
    required int index,
  }) {
    final protein = _pick(
      shuffled,
      used,
      (f) =>
          f.category == '肉蛋' ||
          f.category == '水产' ||
          (f.category == '豆奶' && f.proteinPer100g >= 5) ||
          (f.category == '菜品' && f.proteinPer100g >= 8),
    );
    final carb = _pick(shuffled, used, (f) => f.category == '主食');
    final veg = _pick(
      shuffled,
      used,
      (f) => f.category == '蔬菜' || f.category == '水果' || f.category == '汤粥',
    );

    final items = <RecommendedItem>[];
    if (protein != null) {
      final grams = _gramsForProtein(protein, remainingProtein * 0.55);
      items.add(_item(protein, grams));
      used.add(protein.id);
    }
    if (carb != null) {
      final grams = _gramsForCalories(carb, remainingCalories * 0.36);
      items.add(_item(carb, grams));
      used.add(carb.id);
    }
    if (veg != null) {
      final grams = mealType == 'breakfast' ? 150.0 : 180.0;
      items.add(_item(veg, grams));
      used.add(veg.id);
    }

    if (items.isEmpty) {
      final fallback = _pick(shuffled, used, (_) => true);
      if (fallback == null) return null;
      items.add(_item(fallback, fallback.defaultPortionGrams));
    }

    // Nudge the carb portion so the meal lands near the remaining calories.
    final current = items.fold(0.0, (sum, item) => sum + item.calories);
    final gap = remainingCalories - current;
    if (gap.abs() > 80) {
      final carbIndex = items.indexWhere((item) => item.food.category == '主食');
      if (carbIndex >= 0) {
        final item = items[carbIndex];
        final perGram = item.food.caloriesPer100g / 100;
        if (perGram > 0) {
          final adjusted = (item.grams + gap / perGram).clamp(30.0, 380.0);
          items[carbIndex] = _item(item.food, adjusted);
        }
      }
    }

    final totalCalories = items.fold(0.0, (sum, item) => sum + item.calories);
    final totalProtein = items.fold(0.0, (sum, item) => sum + item.proteinG);
    final totalFat = items.fold(0.0, (sum, item) => sum + item.fatG);
    final totalCarbs = items.fold(0.0, (sum, item) => sum + item.carbsG);
    final totalSodium = items.fold(0.0, (sum, item) => sum + item.sodiumMg);

    final needsProtein = remainingProtein - totalProtein;
    final reason = needsProtein > 8
        ? '这一餐蛋白质还差 ${needsProtein.round()}g，优先补蛋白'
        : totalCalories < remainingCalories * 0.55
        ? '热量还有余量，可以再加一份水果或酸奶'
        : '热量和宏量比较接近这一餐的预算';

    final isReady = items.every(
      (item) => const {
        '菜品',
        '主食',
        '水果',
        '豆奶',
        '零食',
        '饮品',
        '汤粥',
      }.contains(item.food.category),
    );

    return MealRecommendation(
      title: index == 0 ? '主推荐' : '替换 ${index + 1}',
      reason: reason,
      items: items,
      calories: totalCalories,
      proteinG: totalProtein,
      fatG: totalFat,
      carbsG: totalCarbs,
      sodiumMg: totalSodium,
      tag: isReady ? '即食' : '需做',
    );
  }

  Food? _pick(
    List<Food> foods,
    Set<String> used,
    bool Function(Food) predicate,
  ) {
    for (final food in foods) {
      if (used.contains(food.id)) continue;
      if (predicate(food)) return food;
    }
    return null;
  }

  double _gramsForProtein(Food food, double proteinGrams) {
    final per100 = food.proteinPer100g;
    if (per100 <= 0) return food.defaultPortionGrams;
    return ((proteinGrams / per100) * 100).clamp(50.0, 260.0);
  }

  double _gramsForCalories(Food food, double calories) {
    final per100 = food.caloriesPer100g;
    if (per100 <= 0) return food.defaultPortionGrams;
    return ((calories / per100) * 100).clamp(40.0, 360.0);
  }

  RecommendedItem _item(Food food, double grams) {
    final ratio = grams / 100;
    return RecommendedItem(
      food: food,
      grams: grams,
      calories: food.caloriesPer100g * ratio,
      proteinG: food.proteinPer100g * ratio,
      fatG: food.fatPer100g * ratio,
      carbsG: food.carbsPer100g * ratio,
      sodiumMg: food.sodiumPer100g * ratio,
    );
  }
}
