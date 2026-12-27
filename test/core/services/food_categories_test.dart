import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/data/food_categories.dart';
import 'package:qingka/core/services/ai_mock_results.dart';
import 'package:qingka/core/services/ai_prompts.dart';
import 'package:qingka/core/services/ai_service.dart';

void main() {
  group('FoodCategories', () {
    test('exposes one unique canonical list with a valid default', () {
      expect(
        FoodCategories.values.toSet(),
        hasLength(FoodCategories.values.length),
      );
      expect(FoodCategories.allowed, hasLength(FoodCategories.values.length));
      expect(FoodCategories.allowed, contains(FoodCategories.defaultCategory));
      expect(FoodCategories.promptChoices, FoodCategories.values.join('/'));
    });

    test('normalizes missing, padded and unknown categories', () {
      expect(FoodCategories.normalize(' 水果 '), FoodCategories.fruit);
      expect(FoodCategories.normalize('未知分类'), FoodCategories.defaultCategory);
      expect(FoodCategories.normalize(null), FoodCategories.defaultCategory);
      expect(FoodCategories.normalize(''), FoodCategories.defaultCategory);
    });

    test(
      'preserves missing values in AI output but normalizes explicit ones',
      () {
        expect(FoodCategories.normalizeOrNull(null), isNull);
        expect(FoodCategories.normalizeOrNull('  '), isNull);
        expect(
          FoodCategories.normalizeOrNull(' 汤粥 '),
          FoodCategories.soupPorridge,
        );

        final item = AiService.parseFoodEstimate(
          '{"name":"测试菜","category":"不存在","grams":100,"calories":180}',
          fallbackName: '测试菜',
          fallbackGrams: 100,
        );
        expect(item.category, FoodCategories.defaultCategory);

        final missing = AiService.parseFoodEstimate(
          '{"name":"测试菜","grams":100,"calories":180}',
          fallbackName: '测试菜',
          fallbackGrams: 100,
        );
        expect(missing.category, isNull);
      },
    );

    test('all category prompts embed the canonical category rule', () {
      expect(FoodCategories.promptChoices, isNot(contains('菜品/主食')));
      expect(AiPrompts.categoryRule, contains(FoodCategories.promptChoices));
      for (final prompt in AiPrompts.allCategoryPrompts) {
        expect(prompt, contains(AiPrompts.categoryRule));
      }
    });

    test('mock results use only allowed categories', () {
      final categories = [
        ...AiMockResults.describe.items.map((item) => item.category),
        ...AiMockResults.image.items.map((item) => item.category),
      ];
      for (final category in categories) {
        expect(category, isNotNull);
        expect(FoodCategories.allowed, contains(category));
      }
    });
  });
}
