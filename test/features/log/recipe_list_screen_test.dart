import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/recipe.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/recipe_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/log/recipe_editor_screen.dart';
import 'package:qingka/features/log/recipe_list_screen.dart';

import '../../support/fixtures.dart';

void _useViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('empty recipe list explains the feature and import action', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 1400));
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          recipesProvider.overrideWith((ref) => Stream.value(const <Recipe>[])),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const RecipeListScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('我的食谱'), findsOneWidget);
    expect(find.text('还没有食谱'), findsOneWidget);
    expect(find.text('新建食谱'), findsOneWidget);
    expect(find.text('从 JSON 导入食谱'), findsOneWidget);
  });

  testWidgets('recipe list shows per-serving nutrition and logs one serving', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 1400));
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final service = RecipeService(db);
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

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          recipesProvider.overrideWith((ref) => Stream.value([saved])),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: RecipeListScreen(mealType: 'lunch', day: DateTime(2026, 1, 15)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('番茄炒蛋'), findsOneWidget);
    expect(find.textContaining('每份 98.5 kcal'), findsOneWidget);
    expect(find.byTooltip('记入午餐 1 份'), findsOneWidget);

    await tester.tap(find.byTooltip('记入午餐 1 份'));
    await tester.pumpAndSettle();

    final entries = await db.getEntriesBetween(
      DateTime(2026, 1, 15),
      DateTime(2026, 1, 16),
    );
    expect(entries, hasLength(1));
    expect(entries.single.name, '番茄炒蛋');
    expect(entries.single.mealType, 'lunch');
    expect(entries.single.calories, closeTo(98.5, 0.001));
    expect(entries.single.unitLabel, '份');
  });

  testWidgets('editor adds an ingredient from the library and saves', (
    tester,
  ) async {
    _useViewport(tester, const Size(390, 1800));
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final food = makeFood(
      id: 'food-tomato',
      name: '番茄',
      pinyin: 'fanqie',
      caloriesPer100g: 18,
      proteinPer100g: 0.9,
      fatPer100g: 0.2,
      carbsPer100g: 3.8,
      sodiumPer100g: 5,
      defaultPortionGrams: 100,
      portionLabel: '1个',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          foodsProvider.overrideWith((ref) async => [food]),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const RecipeEditorScreen(),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('新建食谱'), findsOneWidget);
    expect(find.text('还没有食材'), findsOneWidget);

    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == '例如：番茄炒蛋',
      ),
      '番茄汁',
    );

    await tester.tap(find.text('添加食材'));
    await tester.pumpAndSettle();
    expect(find.text('番茄'), findsOneWidget);
    await tester.tap(find.text('番茄'));
    await tester.pumpAndSettle();

    expect(find.text('「番茄」用多少克？'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '200');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(find.textContaining('200 g · 36 kcal'), findsOneWidget);

    await tester.tap(find.text('保存食谱'));
    await tester.pumpAndSettle();

    final recipes = await db.getRecipes();
    expect(recipes, hasLength(1));
    expect(recipes.single.name, '番茄汁');
    expect(recipes.single.caloriesPerServing, closeTo(36, 0.001));
    final ingredients = await db.getRecipeIngredients(recipes.single.id);
    expect(ingredients, hasLength(1));
    expect(ingredients.single.name, '番茄');
    expect(ingredients.single.foodId, 'food-tomato');
    expect(ingredients.single.grams, 200);
  });
}
