import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/recipe.dart';
import 'package:qingka/core/services/recipe_service.dart';

void main() {
  late AppDatabase db;
  late RecipeService service;

  Future<void> addFood(
    String id,
    String name, {
    required double calories,
    required double protein,
    required double fat,
    required double carbs,
    required double sodium,
  }) {
    return db.addCustomFood(
      FoodsCompanion.insert(
        id: id,
        name: name,
        pinyin: const Value(''),
        category: '菜品',
        caloriesPer100g: calories,
        proteinPer100g: protein,
        fatPer100g: fat,
        carbsPer100g: carbs,
        sodiumPer100g: sodium,
      ),
    );
  }

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = RecipeService(db);
    await addFood(
      'food-tomato',
      '番茄',
      calories: 18,
      protein: 0.9,
      fat: 0.2,
      carbs: 3.8,
      sodium: 5,
    );
    await addFood(
      'food-egg',
      '鸡蛋',
      calories: 143,
      protein: 13,
      fat: 10,
      carbs: 1,
      sodium: 130,
    );
  });

  tearDown(() => db.close());

  test('imports recipes resolved against the local food library', () async {
    final content = jsonEncode([
      {
        'name': '番茄炒蛋',
        'servings': 2,
        'ingredients': [
          {'name': '番茄', 'grams': 300},
          {'name': '鸡蛋', 'grams': 100},
        ],
      },
    ]);
    final result = await service.importJson(content);

    expect(result.skipped, isEmpty);
    expect(result.imported, hasLength(1));
    final recipe = result.imported.single;
    expect(recipe.name, '番茄炒蛋');
    expect(recipe.source, 'imported');
    expect(recipe.servings, 2);
    expect(recipe.caloriesPerServing, closeTo(98.5, 0.001));
    expect(recipe.proteinPerServing, closeTo(7.85, 0.001));
    expect(recipe.sodiumPerServing, closeTo(72.5, 0.001));

    final ingredients = await db.getRecipeIngredients(recipe.id);
    expect(ingredients, hasLength(2));
    expect(ingredients.first.name, '番茄');
    expect(ingredients.first.foodId, 'food-tomato');
    expect(ingredients.first.calories, closeTo(54, 0.001));
    expect(ingredients.last.name, '鸡蛋');
    expect(ingredients.last.foodId, 'food-egg');
  });

  test(
    'uses explicit per-100g nutrition when the food is not in the library',
    () async {
      final content = jsonEncode([
        {
          'name': '特调酱汁',
          'servings': 1,
          'ingredients': [
            {
              'name': '神秘酱',
              'grams': 50,
              'caloriesPer100g': 200,
              'proteinPer100g': 10,
              'fatPer100g': 8,
              'carbsPer100g': 20,
              'sodiumPer100g': 600,
            },
          ],
        },
      ]);
      final result = await service.importJson(content);

      expect(result.skipped, isEmpty);
      final recipe = result.imported.single;
      expect(recipe.caloriesPerServing, closeTo(100, 0.001));
      expect(recipe.proteinPerServing, closeTo(5, 0.001));
      expect(recipe.sodiumPerServing, closeTo(300, 0.001));
      final ingredients = await db.getRecipeIngredients(recipe.id);
      expect(ingredients.single.foodId, isNull);
    },
  );

  test('skips recipes with missing ingredients and keeps valid ones', () async {
    final content = jsonEncode([
      {
        'name': '黑暗料理',
        'ingredients': [
          {'name': '不存在的食材', 'grams': 100},
        ],
      },
      {
        'name': '番茄蛋汤',
        'ingredients': [
          {'name': '番茄', 'grams': 200},
          {'name': '鸡蛋', 'grams': 50},
        ],
      },
    ]);
    final result = await service.importJson(content);

    expect(result.imported, hasLength(1));
    expect(result.imported.single.name, '番茄蛋汤');
    expect(result.skipped, hasLength(1));
    expect(result.skipped.single, contains('黑暗料理'));
    expect(result.skipped.single, contains('不存在的食材'));
  });

  test('saving an existing recipe replaces its ingredient rows', () async {
    final saved = await service.saveDraft(
      const RecipeDraft(
        name: '番茄炒蛋',
        servings: 2,
        ingredients: [
          RecipeIngredientInput(
            name: '番茄',
            grams: 300,
            calories: 54,
            proteinG: 2.7,
            fatG: 0.6,
            carbsG: 11.4,
            sodiumMg: 15,
          ),
        ],
      ),
    );

    await service.saveDraft(
      const RecipeDraft(
        name: '番茄炒蛋（少油）',
        description: '更新',
        servings: 1,
        ingredients: [
          RecipeIngredientInput(
            foodId: 'food-egg',
            name: '鸡蛋',
            grams: 100,
            calories: 143,
            proteinG: 13,
            fatG: 10,
            carbsG: 1,
            sodiumMg: 130,
          ),
        ],
      ),
      existingId: saved.id,
    );

    final updated = await db.getRecipeById(saved.id);
    expect(updated, isNotNull);
    expect(updated!.name, '番茄炒蛋（少油）');
    expect(updated.servings, 1);
    expect(updated.caloriesPerServing, closeTo(143, 0.001));
    expect(updated.source, 'custom');
    final ingredients = await db.getRecipeIngredients(saved.id);
    expect(ingredients, hasLength(1));
    expect(ingredients.single.name, '鸡蛋');
  });

  test('logs one serving with a 份 unit snapshot', () async {
    final saved = await service.saveDraft(
      const RecipeDraft(
        name: '番茄炒蛋',
        servings: 2,
        ingredients: [
          RecipeIngredientInput(
            name: '番茄',
            grams: 300,
            calories: 54,
            proteinG: 2.7,
            fatG: 0.6,
            carbsG: 11.4,
            sodiumMg: 15,
          ),
          RecipeIngredientInput(
            name: '鸡蛋',
            grams: 100,
            calories: 143,
            proteinG: 13,
            fatG: 10,
            carbsG: 1,
            sodiumMg: 130,
          ),
        ],
      ),
    );
    final ingredients = await db.getRecipeIngredients(saved.id);
    final id = await service.logServing(
      recipe: saved,
      ingredients: ingredients,
      mealType: 'lunch',
      eatenAt: DateTime(2026, 1, 15, 12),
    );

    final entries = await db.getEntriesBetween(
      DateTime(2026, 1, 15),
      DateTime(2026, 1, 16),
    );
    expect(entries, hasLength(1));
    final entry = entries.single;
    expect(entry.id, id);
    expect(entry.name, '番茄炒蛋');
    expect(entry.mealType, 'lunch');
    expect(entry.grams, closeTo(200, 0.001));
    expect(entry.unitLabel, '份');
    expect(entry.unitAmount, 1);
    expect(entry.unitGrams, closeTo(200, 0.001));
    expect(entry.calories, closeTo(98.5, 0.001));
    expect(entry.proteinG, closeTo(7.85, 0.001));
  });

  test('delete removes the recipe and its ingredients', () async {
    final saved = await service.saveDraft(
      const RecipeDraft(
        name: '水煮蛋',
        ingredients: [
          RecipeIngredientInput(
            name: '鸡蛋',
            grams: 50,
            calories: 71.5,
            proteinG: 6.5,
            fatG: 5,
            carbsG: 0.5,
            sodiumMg: 65,
          ),
        ],
      ),
    );
    await service.deleteRecipe(saved.id);
    expect(await db.getRecipeById(saved.id), isNull);
    expect(await db.getRecipeIngredients(saved.id), isEmpty);
  });
}
