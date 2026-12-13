import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/services/food_library_service.dart';

import '../../support/fixtures.dart';

void main() {
  group('FoodLibraryService.itemFromFood', () {
    test('scales per-100g nutrition to the requested portion', () {
      final food = makeFood();

      final item = FoodLibraryService.itemFromFood(food, 150);

      expect(item.name, '米饭');
      expect(item.grams, 150);
      expect(item.calories, closeTo(food.caloriesPer100g * 1.5, 0.001));
      expect(item.proteinG, closeTo(food.proteinPer100g * 1.5, 0.001));
      expect(item.fatG, closeTo(food.fatPer100g * 1.5, 0.001));
      expect(item.carbsG, closeTo(food.carbsPer100g * 1.5, 0.001));
      expect(item.sodiumMg, closeTo(food.sodiumPer100g * 1.5, 0.001));
      expect(item.category, food.category);
      expect(item.confidence, 1);
      expect(item.assumptions, contains('来自本地食物库'));
    });

    test('zero grams produce zero nutrition without dividing by zero', () {
      final item = FoodLibraryService.itemFromFood(makeFood(), 0);

      expect(item.grams, 0);
      expect(item.calories, 0);
      expect(item.proteinG, 0);
    });
  });
}
