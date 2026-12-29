import 'package:drift/drift.dart' show Value;
import 'package:uuid/uuid.dart';

import '../data/food_categories.dart';
import '../db/app_database.dart';
import '../models/food_units.dart';
import '../models/models.dart';
import '../utils/number_format.dart';
import 'ai_service.dart';
import 'food_name_matcher.dart';
import 'meal_combo_service.dart';

/// One dish resolved from the local library or estimated by the model.
class DishLookupResult {
  const DishLookupResult({
    required this.item,
    required this.fromLibrary,
    this.source = '',
  });

  final AiFoodItem item;
  final bool fromLibrary;

  /// Stored `Foods.source` when [fromLibrary] is true; empty for AI results.
  final String source;
}

/// A full food-form suggestion: per-100g nutrition plus a sensible default
/// serving and household units. Used by the custom food screen so one tap
/// fills every field and the user only adjusts what looks off.
class FoodSuggestion {
  const FoodSuggestion({
    required this.name,
    required this.category,
    required this.caloriesPer100g,
    required this.proteinPer100g,
    required this.fatPer100g,
    required this.carbsPer100g,
    required this.sodiumPer100g,
    required this.defaultPortionGrams,
    required this.portionLabel,
    required this.units,
    required this.fromLibrary,
    this.source = '',
    this.local = false,
    this.fallbackFromCloud = false,
  });

  final String name;
  final String category;
  final double caloriesPer100g;
  final double proteinPer100g;
  final double fatPer100g;
  final double carbsPer100g;
  final double sodiumPer100g;
  final double defaultPortionGrams;
  final String portionLabel;
  final List<FoodUnit> units;
  final bool fromLibrary;
  final String source;

  /// True when the values were estimated by the on-device model.
  final bool local;

  /// True when the local estimate was used after the cloud API failed.
  final bool fallbackFromCloud;
}

/// Resolves dish names to nutrition and keeps AI-recognized dishes in the
/// local food library.
///
/// Lookup order is deliberately local-first: an exact library name is cheap,
/// reliable and works offline; only unknown names go to the model.
/// Result of strict library resolution for one recognized / described item.
class StrictItemMatch {
  const StrictItemMatch({required this.item, required this.candidates});

  /// High-confidence library item or the original AI estimate when unmatched.
  final AiFoodItem item;

  /// Top-K candidates to show as chips (empty for already matched items).
  final List<FoodMatchCandidate> candidates;

  bool get matched => item.fromLibrary && item.foodId != null;
}

class FoodLibraryService {
  FoodLibraryService(this.db, this.ai);

  final AppDatabase db;
  final AiService ai;

  static const _uuid = Uuid();

  /// Shared local-first food lookup used by name search, AI post-processing
  /// and `ensureFood`:
  /// exact name → curated combo alias → brand-prefix suffix → scored brand /
  /// modifier / synonym match (`FoodNameMatcher`).
  Future<Food?> findLocalMatch(String name, {String? brandHint}) async {
    final query = name.trim();
    if (query.isEmpty) return null;
    final exact = await db.findFoodByName(query);
    if (exact != null) return exact;
    final combo = await MealComboResolver.resolve(db, query);
    if (combo?.food != null) return combo!.food;
    return FoodNameMatcher.matchLibrary(db, query, brandHint: brandHint);
  }

  /// Resolves a recognized item (photo / describe) against the local food
  /// library so existing chain entries reuse their canonical name, nutrition
  /// and `foodId` instead of creating duplicate `ai` rows.
  Future<AiFoodItem?> matchRecognizedItem(
    AiFoodItem item, {
    String? brandHint,
  }) async {
    if (item.grams <= 0) return null;
    final food = await findLocalMatch(item.name, brandHint: brandHint);
    if (food == null) return null;

    var grams = item.grams;
    final unitLabel = item.unit?.trim() ?? '';
    final quantity = item.quantity;
    final hasUnit = unitLabel.isNotEmpty && quantity != null && quantity > 0;
    if (hasUnit) {
      final units = resolveFoodUnits(
        unitsJson: food.unitsJson,
        portionLabel: food.portionLabel,
        portionGrams: food.defaultPortionGrams,
      );
      final unit = matchFoodUnit(units, unitLabel);
      if (unit != null) grams = quantity * unit.grams;
    }
    grams = grams.clamp(1.0, 3000.0).toDouble();
    final base = itemFromFood(food, grams);
    return base.copyWith(
      confidence: item.confidence,
      foodId: food.id,
      quantity: hasUnit ? quantity : null,
      unit: hasUnit ? unitLabel : null,
      bbox: item.bbox,
      photoPath: item.photoPath,
      gramsMin: item.gramsMin == null
          ? null
          : item.gramsMin! * (grams / item.grams),
      gramsMax: item.gramsMax == null
          ? null
          : item.gramsMax! * (grams / item.grams),
      local: item.local,
      fallbackFromCloud: item.fallbackFromCloud,
    );
  }

  /// Applies [matchRecognizedItem] to every item in a photo result.
  Future<List<AiFoodItem>> resolveRecognizedItems(
    List<AiFoodItem> items, {
    String? brandHint,
  }) async {
    final resolved = <AiFoodItem>[];
    for (final item in items) {
      final local = await matchRecognizedItem(item, brandHint: brandHint);
      resolved.add(local ?? item);
    }
    return resolved;
  }

  /// Strict local-library matching: only high-confidence unique hits bind
  /// to a library `foodId` / nutrition. Other items are returned untouched
  /// (not `fromLibrary`, not `logOnly`) together with their Top-K candidates
  /// so the UI can ask the user to confirm, pick or search online.
  Future<List<StrictItemMatch>> resolveStrictItems(
    List<AiFoodItem> items, {
    String? brandHint,
    int candidateLimit = 5,
  }) async {
    final result = <StrictItemMatch>[];
    for (final item in items) {
      final candidates = await FoodNameMatcher.matchTopK(
        db,
        item.name,
        brandHint: brandHint,
        limit: candidateLimit,
      );
      final top = FoodNameMatcher.highConfidenceFood(
        candidates,
        query: item.name,
      );
      if (top != null && item.grams > 0) {
        result.add(
          StrictItemMatch(item: bindFood(top, item), candidates: const []),
        );
      } else {
        result.add(
          StrictItemMatch(
            item: item.copyWith(fromLibrary: false, logOnly: false),
            candidates: candidates,
          ),
        );
      }
    }
    return result;
  }

  /// Binds an explicit library row [food] onto [template] (keeping template's
  /// grams or household portion, scaled by the library nutrition).
  static AiFoodItem bindFood(Food food, AiFoodItem template) {
    var grams = template.grams > 0 ? template.grams : food.defaultPortionGrams;
    final unitLabel = template.unit?.trim() ?? '';
    final quantity = template.quantity;
    final hasUnit = unitLabel.isNotEmpty && quantity != null && quantity > 0;
    if (hasUnit) {
      final units = resolveFoodUnits(
        unitsJson: food.unitsJson,
        portionLabel: food.portionLabel,
        portionGrams: food.defaultPortionGrams,
      );
      final unit = matchFoodUnit(units, unitLabel);
      if (unit != null) grams = quantity * unit.grams;
    }
    grams = grams.clamp(1.0, 3000.0).toDouble();
    final base = itemFromFood(food, grams);
    return base.copyWith(
      confidence: template.confidence,
      foodId: food.id,
      logOnly: false,
      quantity: hasUnit ? quantity : null,
      unit: hasUnit ? unitLabel : null,
      bbox: template.bbox,
      photoPath: template.photoPath,
      gramsMin: template.gramsMin == null || template.grams <= 0
          ? null
          : template.gramsMin! * (grams / template.grams),
      gramsMax: template.gramsMax == null || template.grams <= 0
          ? null
          : template.gramsMax! * (grams / template.grams),
      local: template.local,
      fallbackFromCloud: template.fallbackFromCloud,
    );
  }

  Future<DishLookupResult?> lookupByName({
    required String name,
    required double grams,
    required AiConfig config,
  }) async {
    final query = name.trim();
    if (query.isEmpty || grams <= 0) return null;
    final combo = await MealComboResolver.resolve(db, query);
    final local = await findLocalMatch(query);
    if (local != null) {
      return DishLookupResult(
        item: itemFromFood(local, grams),
        fromLibrary: true,
        source: local.source,
      );
    }

    if (!await ai.canRecognize(config)) return null;
    final item = await ai.estimateDish(
      name: combo?.combo.name ?? query,
      grams: grams,
      config: config,
    );
    return DishLookupResult(item: item, fromLibrary: false);
  }

  /// Suggests every field of a custom food from its name: local library row
  /// first, otherwise an AI serving profile (typical grams, units and
  /// nutrition). Returns null when neither source can answer.
  Future<FoodSuggestion?> suggestByName({
    required String name,
    required AiConfig config,
  }) async {
    final query = name.trim();
    if (query.isEmpty) return null;
    final local = await findLocalMatch(query);
    if (local != null) return _suggestionFromFood(local);

    final combo = await MealComboResolver.resolve(db, query);

    if (!await ai.canRecognize(config)) return null;
    final estimate = await ai.estimateDishProfile(
      name: combo?.combo.name ?? query,
      config: config,
    );
    final units = estimate.units;
    final portionGrams = units.isNotEmpty ? units.first.grams : estimate.grams;
    final label = (estimate.portionLabel?.trim().isNotEmpty ?? false)
        ? estimate.portionLabel!.trim()
        : units.isNotEmpty
        ? '1${units.first.label}'
        : '1 份';
    return FoodSuggestion(
      name: estimate.name,
      category: FoodCategories.normalize(estimate.category),
      caloriesPer100g: estimate.caloriesPer100g,
      proteinPer100g: estimate.proteinPer100g,
      fatPer100g: estimate.fatPer100g,
      carbsPer100g: estimate.carbsPer100g,
      sodiumPer100g: estimate.sodiumPer100g,
      defaultPortionGrams: portionGrams,
      portionLabel: label,
      units: units,
      fromLibrary: false,
      local: estimate.local,
      fallbackFromCloud: estimate.fallbackFromCloud,
    );
  }

  static FoodSuggestion _suggestionFromFood(Food food) {
    final units = resolveFoodUnits(
      unitsJson: food.unitsJson,
      portionLabel: food.portionLabel,
      portionGrams: food.defaultPortionGrams,
    );
    return FoodSuggestion(
      name: food.name,
      category: FoodCategories.normalize(food.category),
      caloriesPer100g: food.caloriesPer100g,
      proteinPer100g: food.proteinPer100g,
      fatPer100g: food.fatPer100g,
      carbsPer100g: food.carbsPer100g,
      sodiumPer100g: food.sodiumPer100g,
      defaultPortionGrams: food.defaultPortionGrams,
      portionLabel: food.portionLabel,
      units: units,
      fromLibrary: true,
      source: food.source,
    );
  }

  /// Converts a per-100g library row to an item for [grams].
  static AiFoodItem itemFromFood(Food food, double grams) {
    final ratio = grams / 100;
    return AiFoodItem(
      name: food.name,
      grams: grams,
      calories: food.caloriesPer100g * ratio,
      proteinG: food.proteinPer100g * ratio,
      fatG: food.fatPer100g * ratio,
      carbsG: food.carbsPer100g * ratio,
      sodiumMg: food.sodiumPer100g * ratio,
      confidence: 1,
      assumptions: const ['来自本地食物库'],
      category: FoodCategories.normalize(food.category),
      fromLibrary: true,
      foodId: food.id,
    );
  }

  /// Returns the id of an existing food with the same name, or inserts the
  /// item as a new library entry. Curated rows are never overwritten.
  Future<String> ensureFood(AiFoodItem item) async {
    final name = item.name.trim();
    if (name.isEmpty || item.grams <= 0) {
      throw ArgumentError('food name and grams must be positive');
    }
    final existing =
        await db.findFoodByName(name) ??
        await FoodNameMatcher.matchLibrary(db, name);
    if (existing != null) return existing.id;

    final id = _uuid.v4();
    final ratio = 100 / item.grams;
    final category = FoodCategories.normalize(item.category);
    // Preserve the household wording from the described item ("2个") as a
    // unit so the saved food defaults to one piece next time instead of the
    // whole eaten portion in grams.
    final unitLabel = item.unit?.trim() ?? '';
    final quantity = item.quantity;
    final hasUnit = unitLabel.isNotEmpty && quantity != null && quantity > 0;
    final unitGrams = hasUnit ? item.grams / quantity : 0.0;
    final units = hasUnit && unitGrams.isFinite && unitGrams >= 0.1
        ? [FoodUnit(label: unitLabel, grams: unitGrams)]
        : const <FoodUnit>[];
    final portionGrams = units.isNotEmpty ? units.first.grams : item.grams;
    final portionLabel = units.isNotEmpty
        ? '1${units.first.label}'
        : '${formatNutrient(item.grams, maxDecimals: 1)} g';
    await db.addCustomFood(
      FoodsCompanion.insert(
        id: id,
        name: name,
        pinyin: const Value(''),
        category: category,
        caloriesPer100g: item.calories * ratio,
        proteinPer100g: item.proteinG * ratio,
        fatPer100g: item.fatG * ratio,
        carbsPer100g: item.carbsG * ratio,
        sodiumPer100g: item.sodiumMg * ratio,
        defaultPortionGrams: Value(portionGrams),
        portionLabel: Value(portionLabel),
        unitsJson: Value(encodeFoodUnits(units)),
        source: const Value('ai'),
        isCustom: const Value(false),
      ),
    );
    return id;
  }

  /// Best-effort bulk import used after photo recognition. A single bad item
  /// must not discard the others.
  Future<void> ensureFoods(Iterable<AiFoodItem> items) async {
    for (final item in items) {
      try {
        await ensureFood(item);
      } catch (_) {
        // Recognition results stay usable even if the library write fails.
      }
    }
  }
}
