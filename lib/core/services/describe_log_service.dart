import '../db/app_database.dart';
import '../models/food_units.dart';
import '../models/models.dart';
import '../models/recognition_progress.dart';
import 'ai_service.dart';
import 'food_library_service.dart';
import 'food_name_matcher.dart';
import 'meal_combo_service.dart';

/// Resolves conversational meal descriptions into nutrition-backed items.
///
/// The model handles language understanding (food names, household portions,
/// meal slot, follow-up edits); nutrition is local-first: items matching the
/// local food library are recalculated from the library row, preferring the
/// food's own household unit when the user described one ("2 碗"). Only
/// unknown dishes keep the model's estimated nutrition.
class DescribeLogService {
  DescribeLogService(this._db, this._ai);

  final AppDatabase _db;
  final AiService _ai;

  /// Sends [message] together with the current [draft] to the model and
  /// returns the complete updated list, enriched from the local library.
  Future<AiDescribeResult> parse({
    required String message,
    required List<AiFoodItem> draft,
    required AiConfig config,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    final result = await _ai.describeMeal(
      message: message,
      draft: draft,
      config: config,
      onProgress: onProgress,
    );
    onProgress?.call(
      const RecognitionProgress(
        stage: RecognitionStage.matchingLibrary,
        message: '正在匹配本地食物库',
      ),
    );
    final withUnits = _carryDraftUnits(result.items, draft);
    final strict =
        config.effectiveStrictLibraryMatch ||
        result.local ||
        result.fallbackFromCloud;
    final resolved = strict
        ? await _resolveItemsStrict(withUnits)
        : await _resolveItems(withUnits);
    if (resolved.isEmpty && result.items.isNotEmpty) {
      throw AiException('无法解析食物营养，请换个说法再试一次');
    }
    if (!result.mock && !strict) {
      // Dishes the library did not know are AI estimates; store them right
      // away (best-effort) so they are searchable next time and reused on
      // save instead of being estimated again.
      try {
        await FoodLibraryService(_db, _ai).ensureFoods(
          resolved.where((item) => !item.fromLibrary && item.calories > 0),
        );
      } catch (_) {
        // Library writes must never block parsing the conversation.
      }
    }
    return AiDescribeResult(
      items: resolved,
      reply: result.reply,
      mealType: result.mealType,
      note: result.note,
      mock: result.mock,
      local: result.local,
      fallbackFromCloud: result.fallbackFromCloud,
    );
  }

  /// Resolves [item] against the local food library, returning null when no
  /// exact, combo-alias or brand-prefixed chain match exists.
  ///
  /// Exact names and combo aliases win over brand-prefix matching so a generic
  /// dish name keeps its generic row when one exists.
  ///
  /// A matching household unit wins over the model's gram estimate because
  /// the library row owns the unit weight; otherwise the model's grams are
  /// used with the library's per-100g nutrition.
  Future<AiFoodItem?> matchLocal(AiFoodItem item) async {
    final query = item.name.trim();
    if (query.isEmpty || item.grams <= 0) return null;
    final combo = await MealComboResolver.resolve(_db, query);
    final food =
        await _db.findFoodByName(query) ??
        combo?.food ??
        await FoodNameMatcher.matchLibrary(_db, query);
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
    final base = FoodLibraryService.itemFromFood(food, grams);
    return base.copyWith(
      confidence: item.confidence,
      quantity: hasUnit ? quantity : null,
      unit: hasUnit ? unitLabel : null,
      assumptions: const ['来自本地食物库'],
      fromLibrary: true,
    );
  }

  /// Matches a described unit label ("碗", "小碗") against a food's units.
  /// Exact label wins; otherwise the longest label that contains, or is
  /// contained by, the described label.
  static FoodUnit? matchUnit(List<FoodUnit> units, String label) =>
      matchFoodUnit(units, label);

  Future<List<AiFoodItem>> _resolveItemsStrict(List<AiFoodItem> items) async {
    final library = FoodLibraryService(_db, _ai);
    final matches = await library.resolveStrictItems(items);
    final out = <AiFoodItem>[];
    for (final match in matches) {
      if (match.matched || match.item.calories > 0) {
        out.add(match.item);
      }
    }
    return out;
  }

  Future<List<AiFoodItem>> _resolveItems(List<AiFoodItem> items) async {
    final resolved = <AiFoodItem>[];
    for (final item in items) {
      final local = await matchLocal(item);
      if (local != null) {
        resolved.add(local);
        continue;
      }
      // An unknown dish without any calorie estimate cannot be recorded.
      if (item.calories <= 0) continue;
      resolved.add(item);
    }
    return resolved;
  }

  /// Follow-up replies occasionally omit `quantity`/`unit` for an untouched
  /// item; carry the draft wording over when the name and grams are unchanged.
  static List<AiFoodItem> _carryDraftUnits(
    List<AiFoodItem> items,
    List<AiFoodItem> draft,
  ) {
    if (items.isEmpty || draft.isEmpty) return items;
    final byName = {for (final item in draft) item.name.trim(): item};
    final out = <AiFoodItem>[];
    for (final item in items) {
      final previous = byName[item.name.trim()];
      if (item.unit == null &&
          item.quantity == null &&
          previous != null &&
          previous.unit != null &&
          previous.quantity != null &&
          (item.grams - previous.grams).abs() <= 0.01) {
        out.add(
          item.copyWith(quantity: previous.quantity, unit: previous.unit),
        );
      } else {
        out.add(item);
      }
    }
    return out;
  }
}
