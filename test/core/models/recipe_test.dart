import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/recipe.dart';

void main() {
  group('RecipeDraft', () {
    const draft = RecipeDraft(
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
    );

    test('divides totals by servings', () {
      expect(draft.totalGrams, 400);
      expect(draft.gramsPerServing, 200);
      expect(draft.total.calories, closeTo(197, 0.001));
      expect(draft.perServing.calories, closeTo(98.5, 0.001));
      expect(draft.perServing.proteinG, closeTo(7.85, 0.001));
      expect(draft.perServing.fatG, closeTo(5.3, 0.001));
      expect(draft.perServing.carbsG, closeTo(6.2, 0.001));
      expect(draft.perServing.sodiumMg, closeTo(72.5, 0.001));
    });

    test('treats non-positive servings as one', () {
      const broken = RecipeDraft(
        name: 'x',
        servings: 0,
        ingredients: [
          RecipeIngredientInput(
            name: 'a',
            grams: 100,
            calories: 100,
            proteinG: 0,
            fatG: 0,
            carbsG: 0,
            sodiumMg: 0,
          ),
        ],
      );
      expect(broken.perServing.calories, 100);
      expect(broken.gramsPerServing, 100);
    });
  });

  group('RecipeJson', () {
    test('parses a list and keeps optional per-100g fields', () {
      final entries = RecipeJson.parse(
        jsonEncode([
          {
            'name': '番茄炒蛋',
            'description': '家常',
            'servings': 2,
            'ingredients': [
              {'name': '番茄', 'grams': 300},
              {
                'name': '神秘酱',
                'grams': 50,
                'caloriesPer100g': 200,
                'proteinPer100g': 10,
              },
            ],
          },
        ]),
      );
      expect(entries, hasLength(1));
      final entry = entries.single;
      expect(entry.name, '番茄炒蛋');
      expect(entry.servings, 2);
      expect(entry.description, '家常');
      expect(entry.ingredients, hasLength(2));
      expect(entry.ingredients.first.grams, 300);
      expect(entry.ingredients.first.hasExplicitNutrition, isFalse);
      expect(entry.ingredients.last.caloriesPer100g, 200);
      expect(entry.ingredients.last.hasExplicitNutrition, isTrue);
    });

    test('accepts {recipes: [...]} and a single recipe object', () {
      final nested = RecipeJson.parse(
        jsonEncode({
          'recipes': [
            {
              'name': '燕麦杯',
              'ingredients': [
                {'name': '燕麦', 'grams': 40},
              ],
            },
          ],
        }),
      );
      expect(nested.single.name, '燕麦杯');

      final single = RecipeJson.parse(
        jsonEncode({
          'name': '水煮蛋',
          'ingredients': [
            {'name': '鸡蛋', 'grams': 50},
          ],
        }),
      );
      expect(single.single.servings, 1);
    });

    test('rejects malformed documents with readable messages', () {
      expect(
        () => RecipeJson.parse('not json'),
        throwsA(
          isA<RecipeImportException>().having(
            (e) => e.message,
            'message',
            '文件不是有效的 JSON',
          ),
        ),
      );
      expect(
        () => RecipeJson.parse('{"foo": 1}'),
        throwsA(isA<RecipeImportException>()),
      );
      expect(
        () => RecipeJson.parse('[]'),
        throwsA(
          isA<RecipeImportException>().having(
            (e) => e.message,
            'message',
            contains('没有食谱'),
          ),
        ),
      );
      expect(
        () => RecipeJson.parse(
          jsonEncode([
            {'name': '空食谱', 'ingredients': []},
          ]),
        ),
        throwsA(
          isA<RecipeImportException>().having(
            (e) => e.message,
            'message',
            contains('至少需要一个食材'),
          ),
        ),
      );
      expect(
        () => RecipeJson.parse(
          jsonEncode([
            {
              'name': '坏份数',
              'servings': 0,
              'ingredients': [
                {'name': '鸡蛋', 'grams': 50},
              ],
            },
          ]),
        ),
        throwsA(
          isA<RecipeImportException>().having(
            (e) => e.message,
            'message',
            contains('份数必须是正整数'),
          ),
        ),
      );
      expect(
        () => RecipeJson.parse(
          jsonEncode([
            {
              'name': '坏克数',
              'ingredients': [
                {'name': '鸡蛋', 'grams': 0},
              ],
            },
          ]),
        ),
        throwsA(
          isA<RecipeImportException>().having(
            (e) => e.message,
            'message',
            contains('克数'),
          ),
        ),
      );
    });
  });
}
