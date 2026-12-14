import 'package:drift/drift.dart' show Value;
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';
import '../models/recipe.dart';

class RecipeImportResult {
  const RecipeImportResult({required this.imported, required this.skipped});

  final List<Recipe> imported;

  /// Human-readable "名称：原因" lines for recipes that could not be imported.
  final List<String> skipped;

  bool get hasSkipped => skipped.isNotEmpty;
}

class RecipeService {
  RecipeService(this.db);

  final AppDatabase db;
  static const _uuid = Uuid();

  /// Builds a draft from persisted recipe rows for editing.
  static RecipeDraft draftFromRows(
    Recipe recipe,
    List<RecipeIngredient> ingredients,
  ) {
    return RecipeDraft(
      name: recipe.name,
      description: recipe.description,
      servings: recipe.servings,
      ingredients: [
        for (final item in ingredients)
          RecipeIngredientInput(
            foodId: item.foodId,
            name: item.name,
            grams: item.grams,
            calories: item.calories,
            proteinG: item.proteinG,
            fatG: item.fatG,
            carbsG: item.carbsG,
            sodiumMg: item.sodiumMg,
          ),
      ],
    );
  }

  Future<Recipe> saveDraft(
    RecipeDraft draft, {
    String? existingId,
    String source = 'custom',
  }) async {
    final name = draft.name.trim();
    if (name.isEmpty) throw RecipeImportException('给食谱起个名字');
    if (draft.servings <= 0) throw RecipeImportException('份数必须是正整数');
    if (draft.ingredients.isEmpty) {
      throw RecipeImportException('至少添加一个食材');
    }

    final id = existingId ?? _uuid.v4();
    final existing = existingId == null
        ? null
        : await db.getRecipeById(existingId);
    final now = DateTime.now();
    final perServing = draft.perServing;

    final recipeRow = RecipesCompanion.insert(
      id: id,
      name: name,
      description: Value(draft.description.trim()),
      servings: Value(draft.servings),
      caloriesPerServing: perServing.calories,
      proteinPerServing: perServing.proteinG,
      fatPerServing: perServing.fatG,
      carbsPerServing: perServing.carbsG,
      sodiumPerServing: perServing.sodiumMg,
      source: Value(existing?.source ?? source),
      createdAt: Value(existing?.createdAt ?? now),
      updatedAt: Value(now),
    );

    final ingredientRows = <RecipeIngredientsCompanion>[];
    for (var i = 0; i < draft.ingredients.length; i++) {
      final item = draft.ingredients[i];
      ingredientRows.add(
        RecipeIngredientsCompanion.insert(
          id: _uuid.v4(),
          recipeId: id,
          foodId: Value(item.foodId),
          name: item.name,
          grams: item.grams,
          calories: item.calories,
          proteinG: item.proteinG,
          fatG: item.fatG,
          carbsG: item.carbsG,
          sodiumMg: item.sodiumMg,
          sortOrder: Value(i),
          createdAt: Value(now),
        ),
      );
    }

    await db.saveRecipe(recipeRow, ingredientRows);
    final saved = await db.getRecipeById(id);
    if (saved == null) throw RecipeImportException('食谱保存失败');
    return saved;
  }

  Future<void> deleteRecipe(String id) => db.deleteRecipe(id);

  /// Imports recipes from JSON. Each entry is resolved against the local food
  /// library (preferred) or explicit per-100g nutrition in the file. Entries
  /// with unresolved ingredients are skipped and reported instead of aborting
  /// the whole file.
  Future<RecipeImportResult> importJson(String content) async {
    final entries = RecipeJson.parse(content);
    final imported = <Recipe>[];
    final skipped = <String>[];
    for (final entry in entries) {
      try {
        final ingredients = <RecipeIngredientInput>[];
        final missing = <String>[];
        for (final item in entry.ingredients) {
          final resolved = await _resolveIngredient(item);
          if (resolved == null) {
            missing.add(item.name);
          } else {
            ingredients.add(resolved);
          }
        }
        if (missing.isNotEmpty) {
          skipped.add('${entry.name}：食物库里没有 ${missing.join('、')}');
          continue;
        }
        final saved = await saveDraft(
          RecipeDraft(
            name: entry.name,
            description: entry.description,
            servings: entry.servings,
            ingredients: ingredients,
          ),
          source: 'imported',
        );
        imported.add(saved);
      } on RecipeImportException catch (e) {
        skipped.add(e.message);
      }
    }
    return RecipeImportResult(imported: imported, skipped: skipped);
  }

  Future<RecipeIngredientInput?> _resolveIngredient(
    RecipeImportIngredient item,
  ) async {
    if (!item.hasExplicitNutrition) {
      Food? food;
      if (item.foodId != null) food = await db.getFoodById(item.foodId!);
      food ??= await db.findFoodByName(item.name);
      if (food != null) {
        final ratio = item.grams / 100;
        return RecipeIngredientInput(
          foodId: food.id,
          name: food.name,
          grams: item.grams,
          calories: food.caloriesPer100g * ratio,
          proteinG: food.proteinPer100g * ratio,
          fatG: food.fatPer100g * ratio,
          carbsG: food.carbsPer100g * ratio,
          sodiumMg: food.sodiumPer100g * ratio,
        );
      }
    }
    if (!item.hasExplicitNutrition) return null;
    final ratio = item.grams / 100;
    return RecipeIngredientInput(
      foodId: item.foodId,
      name: item.name.trim(),
      grams: item.grams,
      calories: (item.caloriesPer100g ?? 0) * ratio,
      proteinG: (item.proteinPer100g ?? 0) * ratio,
      fatG: (item.fatPer100g ?? 0) * ratio,
      carbsG: (item.carbsPer100g ?? 0) * ratio,
      sodiumMg: (item.sodiumPer100g ?? 0) * ratio,
    );
  }

  /// Logs one serving of [recipe] as a meal entry and returns its id.
  Future<String> logServing({
    required Recipe recipe,
    required List<RecipeIngredient> ingredients,
    required String mealType,
    required DateTime eatenAt,
  }) async {
    final id = _uuid.v4();
    final servings = recipe.servings <= 0 ? 1 : recipe.servings;
    final totalGrams = ingredients.fold(0.0, (sum, item) => sum + item.grams);
    final servingGrams = totalGrams <= 0 ? 100.0 : totalGrams / servings;
    await db.addMealEntry(
      MealEntriesCompanion.insert(
        id: id,
        eatenAt: eatenAt,
        mealType: mealType,
        name: recipe.name,
        grams: servingGrams,
        unitLabel: const Value('份'),
        unitGrams: Value(servingGrams),
        unitAmount: const Value(1),
        calories: recipe.caloriesPerServing,
        proteinG: recipe.proteinPerServing,
        fatG: recipe.fatPerServing,
        carbsG: recipe.carbsPerServing,
        sodiumMg: recipe.sodiumPerServing,
      ),
    );
    return id;
  }
}
