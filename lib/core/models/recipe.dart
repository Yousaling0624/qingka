import 'dart:convert';

/// A resolved ingredient line: nutrition is absolute for [grams].
class RecipeIngredientInput {
  const RecipeIngredientInput({
    this.foodId,
    required this.name,
    required this.grams,
    required this.calories,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    required this.sodiumMg,
  });

  final String? foodId;
  final String name;
  final double grams;
  final double calories;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final double sodiumMg;
}

class RecipeNutrition {
  const RecipeNutrition({
    required this.calories,
    required this.proteinG,
    required this.fatG,
    required this.carbsG,
    required this.sodiumMg,
  });

  final double calories;
  final double proteinG;
  final double fatG;
  final double carbsG;
  final double sodiumMg;

  static const zero = RecipeNutrition(
    calories: 0,
    proteinG: 0,
    fatG: 0,
    carbsG: 0,
    sodiumMg: 0,
  );
}

/// Pure recipe input used by the editor, the importer and the service layer.
class RecipeDraft {
  const RecipeDraft({
    required this.name,
    this.description = '',
    this.servings = 1,
    required this.ingredients,
  });

  final String name;
  final String description;
  final int servings;
  final List<RecipeIngredientInput> ingredients;

  double get totalGrams =>
      ingredients.fold(0.0, (sum, item) => sum + item.grams);

  RecipeNutrition get total => RecipeNutrition(
    calories: ingredients.fold(0.0, (sum, item) => sum + item.calories),
    proteinG: ingredients.fold(0.0, (sum, item) => sum + item.proteinG),
    fatG: ingredients.fold(0.0, (sum, item) => sum + item.fatG),
    carbsG: ingredients.fold(0.0, (sum, item) => sum + item.carbsG),
    sodiumMg: ingredients.fold(0.0, (sum, item) => sum + item.sodiumMg),
  );

  RecipeNutrition get perServing {
    final divisor = servings <= 0 ? 1 : servings;
    final t = total;
    return RecipeNutrition(
      calories: t.calories / divisor,
      proteinG: t.proteinG / divisor,
      fatG: t.fatG / divisor,
      carbsG: t.carbsG / divisor,
      sodiumMg: t.sodiumMg / divisor,
    );
  }

  double get gramsPerServing {
    final divisor = servings <= 0 ? 1 : servings;
    return totalGrams / divisor;
  }
}

class RecipeImportException implements Exception {
  RecipeImportException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// One ingredient parsed from a recipe JSON document. Nutrition per 100 g is
/// optional: when absent the importer resolves the ingredient against the
/// local food library by name.
class RecipeImportIngredient {
  const RecipeImportIngredient({
    this.foodId,
    required this.name,
    required this.grams,
    this.caloriesPer100g,
    this.proteinPer100g,
    this.fatPer100g,
    this.carbsPer100g,
    this.sodiumPer100g,
  });

  final String? foodId;
  final String name;
  final double grams;
  final double? caloriesPer100g;
  final double? proteinPer100g;
  final double? fatPer100g;
  final double? carbsPer100g;
  final double? sodiumPer100g;

  bool get hasExplicitNutrition => caloriesPer100g != null;
}

class RecipeImportEntry {
  const RecipeImportEntry({
    required this.name,
    this.description = '',
    this.servings = 1,
    required this.ingredients,
  });

  final String name;
  final String description;
  final int servings;
  final List<RecipeImportIngredient> ingredients;
}

/// Parses recipe import JSON.
///
/// Accepted shapes:
/// - a list of recipe objects
/// - `{ "recipes": [ ... ] }`
/// - a single recipe object with `name` and `ingredients`
class RecipeJson {
  const RecipeJson._();

  static List<RecipeImportEntry> parse(String content) {
    dynamic decoded;
    try {
      decoded = jsonDecode(content);
    } catch (_) {
      throw RecipeImportException('文件不是有效的 JSON');
    }

    List<dynamic> rawList;
    if (decoded is List) {
      rawList = decoded;
    } else if (decoded is Map) {
      final map = Map<String, dynamic>.from(decoded);
      final nested = map['recipes'];
      if (nested is List) {
        rawList = nested;
      } else if (map['name'] != null) {
        rawList = [map];
      } else {
        throw RecipeImportException('没有找到食谱列表：请提供数组或 {recipes: [...]}');
      }
    } else {
      throw RecipeImportException('食谱文件格式不正确');
    }

    if (rawList.isEmpty) {
      throw RecipeImportException('文件里没有食谱');
    }

    final result = <RecipeImportEntry>[];
    for (var i = 0; i < rawList.length; i++) {
      final item = rawList[i];
      if (item is! Map) {
        throw RecipeImportException('第 ${i + 1} 个食谱格式不正确');
      }
      result.add(_parseEntry(Map<String, dynamic>.from(item), i + 1));
    }
    return result;
  }

  static RecipeImportEntry _parseEntry(Map<String, dynamic> data, int index) {
    final name = (data['name'] as Object?)?.toString().trim() ?? '';
    if (name.isEmpty) {
      throw RecipeImportException('第 $index 个食谱缺少名称');
    }
    final description =
        (data['description'] as Object?)?.toString().trim() ?? '';
    final servingsRaw = data['servings'];
    final servings = servingsRaw == null ? 1 : _positiveInt(servingsRaw);
    if (servings == null) {
      throw RecipeImportException('「$name」的份数必须是正整数');
    }
    final rawIngredients = data['ingredients'];
    if (rawIngredients is! List || rawIngredients.isEmpty) {
      throw RecipeImportException('「$name」至少需要一个食材');
    }
    final ingredients = <RecipeImportIngredient>[];
    for (var i = 0; i < rawIngredients.length; i++) {
      final raw = rawIngredients[i];
      if (raw is! Map) {
        throw RecipeImportException('「$name」第 ${i + 1} 个食材格式不正确');
      }
      ingredients.add(
        _parseIngredient(Map<String, dynamic>.from(raw), name, i + 1),
      );
    }
    return RecipeImportEntry(
      name: name,
      description: description,
      servings: servings,
      ingredients: ingredients,
    );
  }

  static RecipeImportIngredient _parseIngredient(
    Map<String, dynamic> data,
    String recipeName,
    int index,
  ) {
    final name = (data['name'] as Object?)?.toString().trim() ?? '';
    if (name.isEmpty) {
      throw RecipeImportException('「$recipeName」第 $index 个食材缺少名称');
    }
    final grams = _number(data['grams']);
    if (grams == null || grams <= 0 || grams > 10000) {
      throw RecipeImportException('「$recipeName」的「$name」克数需在 0–10000g 之间');
    }
    final foodId = (data['foodId'] as Object?)?.toString().trim();
    double? optional(String key) {
      if (!data.containsKey(key) || data[key] == null) return null;
      final value = _number(data[key]);
      if (value == null || value < 0) {
        throw RecipeImportException('「$recipeName」的「$name」营养值格式不正确');
      }
      return value;
    }

    return RecipeImportIngredient(
      foodId: foodId == null || foodId.isEmpty ? null : foodId,
      name: name,
      grams: grams,
      caloriesPer100g: optional('caloriesPer100g'),
      proteinPer100g: optional('proteinPer100g'),
      fatPer100g: optional('fatPer100g'),
      carbsPer100g: optional('carbsPer100g'),
      sodiumPer100g: optional('sodiumPer100g'),
    );
  }

  static double? _number(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }

  static int? _positiveInt(Object? value) {
    if (value is int) return value > 0 ? value : null;
    if (value is double) {
      return value == value.roundToDouble() && value > 0 ? value.toInt() : null;
    }
    if (value is String) {
      final parsed = int.tryParse(value.trim());
      return parsed != null && parsed > 0 ? parsed : null;
    }
    return null;
  }
}
