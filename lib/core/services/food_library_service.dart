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
import 'photo_ocr_service.dart';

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
  FoodLibraryService(this.db, this.ai, {PhotoOcrService? ocrService})
    : _ocr = ocrService ?? PhotoOcrService();

  final AppDatabase db;
  final AiService ai;
  final PhotoOcrService _ocr;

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
    if (!_compatibleFood(item, food)) return null;

    final portion = _resolvePortion(food, item);
    final grams = portion.grams;
    final base = itemFromFood(food, grams);
    return base.copyWith(
      confidence: item.confidence,
      foodId: food.id,
      quantity: portion.quantity,
      unit: portion.unit,
      alternatives: item.alternatives,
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

  /// Applies [matchRecognizedItem] to every item in a photo result, with
  /// fallback recall through OCR brand/product candidates and model-provided
  /// [AiFoodItem.alternatives].
  Future<List<AiFoodItem>> resolveRecognizedItems(
    List<AiFoodItem> items, {
    String? brandHint,
    String? ocrText,
  }) async {
    final ocrCandidates = (ocrText != null && ocrText.trim().isNotEmpty)
        ? await _ocr.extractOcrFoodCandidates(db, ocrText)
        : const <OcrFoodCandidate>[];
    final resolved = <AiFoodItem>[];
    for (final item in items) {
      var local = await matchRecognizedItem(item, brandHint: brandHint);
      if (local != null &&
          !_sameItemName(item.name, local.name) &&
          (!_compatibleBoundItem(item, local) ||
              !_nutritionPlausibleValues(
                item,
                calories: local.calories,
                proteinG: local.proteinG,
                carbsG: local.carbsG,
                fatG: local.fatG,
              ))) {
        local = null;
      }
      if (local == null && ocrCandidates.isNotEmpty && item.grams > 0) {
        local = _bindOcrCandidate(item, ocrCandidates);
      }
      if (local == null) {
        for (final alt in item.alternatives) {
          if (alt.trim().isEmpty || alt.trim() == item.name) continue;
          final candidate = await matchRecognizedItem(
            item.copyWith(name: alt.trim()),
            brandHint: brandHint,
          );
          if (candidate == null) continue;
          if (!_compatibleBoundItem(item, candidate) ||
              (!_sameItemName(item.name, candidate.name) &&
                  !_nutritionPlausibleValues(
                    item,
                    calories: candidate.calories,
                    proteinG: candidate.proteinG,
                    carbsG: candidate.carbsG,
                    fatG: candidate.fatG,
                  ))) {
            continue;
          }
          local = candidate;
          break;
        }
      }
      resolved.add(local ?? item);
    }
    return resolved;
  }

  /// Strict local-library matching fusing three clue sources per item:
  /// 1. primary name `item.name`;
  /// 2. model-suggested `item.alternatives`;
  /// 3. offline OCR packaging candidates (e.g. `汉堡王大皇堡（天椒）`).
  ///
  /// OCR packaging hits are promoted when the model missed or only produced
  /// a generic name (e.g. "汉堡"); high-confidence `alternatives` also bind
  /// when the primary name misses. Other items stay unconfirmed with merged,
  /// deduplicated Top-K candidates from all three sources.
  Future<List<StrictItemMatch>> resolveStrictItems(
    List<AiFoodItem> items, {
    String? brandHint,
    String? ocrText,
    int candidateLimit = 5,
  }) async {
    final ocrCandidates = (ocrText != null && ocrText.trim().isNotEmpty)
        ? await _ocr.extractOcrFoodCandidates(db, ocrText)
        : const <OcrFoodCandidate>[];
    final result = <StrictItemMatch>[];
    for (final item in items) {
      final candidates = await FoodNameMatcher.matchTopK(
        db,
        item.name,
        brandHint: brandHint,
        limit: candidateLimit,
      );
      final nameTop = FoodNameMatcher.highConfidenceFood(
        candidates,
        query: item.name,
      );

      final altCandidates = <FoodMatchCandidate>[];
      final seenAltIds = <String>{};
      for (final alt in item.alternatives) {
        final query = alt.trim();
        if (query.length < 2 || query == item.name) continue;
        final list = await FoodNameMatcher.matchTopK(
          db,
          query,
          brandHint: brandHint,
          limit: 3,
        );
        for (final c in list) {
          if (c.kind == 'decomposed') continue;
          if (seenAltIds.add(c.food.id)) altCandidates.add(c);
        }
      }

      Food? chosen;
      for (final c in ocrCandidates) {
        if (c.score < 120) continue;
        if (_ocrShouldLead(item.name, nameTop, c)) {
          chosen = c.food;
          break;
        }
      }
      chosen ??= nameTop;
      if (chosen != null && !_compatibleFood(item, chosen)) {
        chosen = null;
      }

      if (chosen != null && item.grams > 0) {
        result.add(
          StrictItemMatch(item: bindFood(chosen, item), candidates: const []),
        );
      } else {
        // Unmatched: merge candidates in priority order — OCR packaging hits
        // first (strongest brand/product evidence), then main-name Top-K,
        // then alternatives Top-K.
        final merged = <FoodMatchCandidate>[];
        final seenIds = <String>{};
        void push(FoodMatchCandidate c) {
          if (c.kind == 'decomposed') return;
          if (merged.length >= candidateLimit * 2) return;
          if (seenIds.add(c.food.id)) merged.add(c);
        }

        for (final c in ocrCandidates) {
          push(FoodMatchCandidate(food: c.food, score: c.score, kind: 'exact'));
        }
        for (final c in candidates) {
          push(c);
        }
        for (final c in altCandidates) {
          push(c);
        }
        result.add(
          StrictItemMatch(
            item: item.copyWith(fromLibrary: false, logOnly: false),
            candidates: merged,
          ),
        );
      }
    }
    return result;
  }

  static AiFoodItem? _bindOcrCandidate(
    AiFoodItem item,
    List<OcrFoodCandidate> candidates,
  ) {
    for (final c in candidates) {
      final food = c.food;
      if (!FoodNameMatcher.isSpecificOcrProduct(
        food.name,
        category: food.category,
      )) {
        continue;
      }
      if (!_compatibleFood(item, food)) continue;
      if (!_ocrMayOverrideItem(item, c)) continue;
      if (!_nutritionPlausibleFood(item, food)) continue;
      return bindFood(food, item);
    }
    return null;
  }

  static bool _isBrandedOrChain(Food food) =>
      _brandOf(food.name) != null || food.source == 'chain';

  /// A strong OCR hit comes from an exact product phrase, a brand-bearing
  /// query, or the full candidate name — never merely a loose / partial
  /// substring match from noisy OCR text.
  static bool _isStrongOcrQuery(OcrFoodCandidate candidate) {
    if (candidate.kind == 'exact' || candidate.kind == 'combo') return true;
    final query = candidate.query.trim();
    if (FoodNameMatcher.hasBrandAlias(query)) return true;
    return query.toLowerCase() == candidate.food.name.trim().toLowerCase();
  }

  /// Whether an OCR product candidate may replace the model's primary label.
  /// Raw single ingredients are never allowed to replace a composite dish;
  /// a specific model dish is only overridden by a semantically overlapping
  /// product or a strong branded / chain finished-product hit.
  static bool _ocrMayOverrideItem(AiFoodItem item, OcrFoodCandidate candidate) {
    final food = candidate.food;
    if (FoodNameMatcher.isRawIngredient(food.name, category: food.category)) {
      return !FoodNameMatcher.isCompositeDishName(item.name) &&
          FoodNameMatcher.namesHighlyOverlap(item.name, food.name);
    }
    final modelBrand = _brandOf(item.name);
    final foodBrand = _brandOf(food.name);
    if (modelBrand != null && foodBrand != null && modelBrand != foodBrand) {
      return false;
    }
    if (_isGenericLabel(item.name)) return true;
    if (FoodNameMatcher.namesHighlyOverlap(item.name, food.name)) return true;
    return _isBrandedOrChain(food) && _isStrongOcrQuery(candidate);
  }

  static bool _ocrShouldLead(
    String itemName,
    Food? nameTop,
    OcrFoodCandidate candidate,
  ) {
    final ocrFood = candidate.food;
    if (nameTop != null && nameTop.id == ocrFood.id) return true;
    final ocrRaw = FoodNameMatcher.isRawIngredient(
      ocrFood.name,
      category: ocrFood.category,
    );
    final overlap = FoodNameMatcher.namesHighlyOverlap(itemName, ocrFood.name);
    if (ocrRaw) {
      return !FoodNameMatcher.isCompositeDishName(itemName) && overlap;
    }
    if (FoodNameMatcher.hasCompositeCategoryConflict(itemName, ocrFood.name)) {
      return false;
    }
    // Never override an explicit conflicting brand recognized by the model.
    final modelBrand = _brandOf(itemName);
    final ocrFoodBrand = _brandOf(ocrFood.name);
    if (modelBrand != null &&
        ocrFoodBrand != null &&
        modelBrand != ocrFoodBrand) {
      return false;
    }
    // Model only gave a generic label ("汉堡", "米饭", "套餐") or dropped the
    // brand/flavour that packaging OCR explicitly printed.
    if (_isGenericLabel(itemName)) return true;
    if (overlap) return true;
    if (nameTop == null &&
        _isBrandedOrChain(ocrFood) &&
        _isStrongOcrQuery(candidate)) {
      return true;
    }
    final ocrFlavorSpecific = RegExp(r'天椒|辣|芝士|双层|三层|小皇堡|大皇堡')
        .hasMatch(ocrFood.name);
    final modelHasFlavor = RegExp(r'天椒|辣|芝士|双层|三层').hasMatch(itemName);
    if (ocrFlavorSpecific && !modelHasFlavor && modelBrand == null && overlap) {
      return true;
    }
    return false;
  }

  static bool _sameItemName(String a, String b) =>
      a.trim().toLowerCase() == b.trim().toLowerCase();

  static bool _compatibleFood(AiFoodItem item, Food food) {
    if (FoodNameMatcher.isRawIngredient(food.name, category: food.category) &&
        FoodNameMatcher.isCompositeDishName(item.name)) {
      return false;
    }
    if (FoodNameMatcher.hasCompositeCategoryConflict(item.name, food.name)) {
      return false;
    }
    final modelBrand = _brandOf(item.name);
    final foodBrand = _brandOf(food.name);
    if (modelBrand != null && foodBrand != null && modelBrand != foodBrand) {
      return false;
    }
    return true;
  }

  static bool _compatibleBoundItem(AiFoodItem original, AiFoodItem bound) {
    if (FoodNameMatcher.isRawIngredient(bound.name, category: bound.category) &&
        FoodNameMatcher.isCompositeDishName(original.name)) {
      return false;
    }
    if (FoodNameMatcher.hasCompositeCategoryConflict(
      original.name,
      bound.name,
    )) {
      return false;
    }
    final a = _brandOf(original.name);
    final b = _brandOf(bound.name);
    if (a != null && b != null && a != b) return false;
    return true;
  }

  static bool _nutritionPlausibleFood(AiFoodItem item, Food food) {
    if (item.grams <= 0) return true;
    final ratio = item.grams / 100;
    return _nutritionPlausibleValues(
      item,
      calories: food.caloriesPer100g * ratio,
      proteinG: food.proteinPer100g * ratio,
      carbsG: food.carbsPer100g * ratio,
      fatG: food.fatPer100g * ratio,
    );
  }

  /// Rejects library replacements whose energy / macros are wildly different
  /// from a reasonable model estimate (e.g. 443 kcal sandwich -> 18 kcal
  /// lettuce, or a 40 g carb sandwich -> 0 g carb tuna). Items without an
  /// energy estimate (local model output) are always accepted.
  static bool _nutritionPlausibleValues(
    AiFoodItem item, {
    required double calories,
    required double proteinG,
    required double carbsG,
    required double fatG,
  }) {
    if (item.grams <= 0 || item.calories <= 0) return true;
    if (calories <= 0) return false;
    final ratio = calories / item.calories;
    if (ratio < 0.4 || ratio > 2.5) return false;
    if (item.proteinG >= 15 && proteinG < item.proteinG * 0.3) return false;
    if (item.carbsG >= 15 && carbsG < item.carbsG * 0.3) return false;
    if (item.fatG >= 10 && fatG < item.fatG * 0.25) return false;
    return true;
  }

  static String? _brandOf(String text) {
    final compact = text.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    for (final entry in FoodNameMatcher.brandAliases.entries) {
      for (final alias in entry.value) {
        if (alias.isNotEmpty && compact.contains(alias.toLowerCase())) {
          return entry.key;
        }
      }
    }
    return null;
  }

  static bool _isGenericLabel(String name) {
    final trimmed = name.trim().toLowerCase();
    const generic = {
      '汉堡',
      '汉堡包',
      'burger',
      '鸡肉汉堡',
      '牛肉汉堡',
      '饭',
      '米饭',
      '套餐',
      '快餐',
      '食物',
      '餐',
      '面',
      '面条',
      '小吃',
      '饮品',
      '饮料',
      '咖啡',
      '奶茶',
    };
    return generic.contains(trimmed);
  }

  /// Binds an explicit library row [food] onto [template] (keeping template's
  /// grams or household portion, scaled by the library nutrition).
  static AiFoodItem bindFood(Food food, AiFoodItem template) {
    final portion = _resolvePortion(food, template);
    final grams = portion.grams;
    final base = itemFromFood(food, grams);
    return base.copyWith(
      confidence: template.confidence,
      foodId: food.id,
      logOnly: false,
      quantity: portion.quantity,
      unit: portion.unit,
      alternatives: template.alternatives,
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

  /// Resolves total grams and household `unit`/`quantity` for [template]
  /// against the food library's standard unit weights.
  ///
  /// When the model supplies a plausible `unit` + `quantity` matching one of
  /// the food's household units (e.g. `1 个` where `1 个 = 290g`), the library
  /// standard unit weight wins over the model's gram guess and `unit` /
  /// `quantity` are kept for user editing. Otherwise template grams (or the
  /// food's default portion when grams are missing) are used.
  static ({double grams, double? quantity, String? unit}) _resolvePortion(
    Food food,
    AiFoodItem template,
  ) {
    final rawGrams = template.grams > 0
        ? template.grams
        : food.defaultPortionGrams;
    final unitLabel = template.unit?.trim() ?? '';
    final quantity = template.quantity;
    if (unitLabel.isNotEmpty && quantity != null && quantity > 0) {
      final units = resolveFoodUnits(
        unitsJson: food.unitsJson,
        portionLabel: food.portionLabel,
        portionGrams: food.defaultPortionGrams,
      );
      final unit = matchFoodUnit(units, unitLabel);
      if (unit != null && unit.grams > 0) {
        final total = (quantity * unit.grams).clamp(1.0, 3000.0).toDouble();
        return (grams: total, quantity: quantity, unit: unit.label);
      }
    }
    return (
      grams: rawGrams.clamp(1.0, 3000.0).toDouble(),
      quantity: null,
      unit: null,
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
