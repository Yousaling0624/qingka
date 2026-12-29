import 'dart:math' as math;

import '../data/meal_combos.dart';
import '../db/app_database.dart';
import '../models/models.dart';

/// A typed combo alias match and the optional local food row it resolves to.
class MealComboLookup {
  const MealComboLookup({required this.combo, this.food});

  final MealCombo combo;
  final Food? food;
}

/// Single resolver shared by typed food lookup and conversational logging.
abstract final class MealComboResolver {
  static Future<MealComboLookup?> resolve(AppDatabase db, String query) async {
    final combo = MealComboLibrary.byName(query);
    if (combo == null) return null;
    return MealComboLookup(
      combo: combo,
      food: await db.findFoodByName(combo.name),
    );
  }
}

/// Folds AI-recognized sub-items back into one whole-meal record when the
/// result clearly matches a curated combo (rice bowl, bento, noodle soup...).
///
/// The model is asked to prefer whole meals, but vision models often still
/// split a plate into protein + rice + sides. The merge is deliberately
/// conservative:
/// - at least two recognized items must match;
/// - one of them must contain a `main` keyword (the protein/staple that names
///   the combo), so a random side dish cannot trigger a merge;
/// - an item that is already an exact combo name/alias is left alone.
class MealComboService {
  const MealComboService();

  /// Returns [items] with the best matching group replaced by one combo item.
  /// Unmatched items keep their order; the merged item sits at the first
  /// matched position.
  List<AiFoodItem> mergeRecognized(List<AiFoodItem> items) {
    if (items.length < 2) return items;

    final match = _bestMatch(items);
    if (match == null) return items;

    final merged = _merge(match.combo, [
      for (final index in match.indices) items[index],
    ]);

    final result = <AiFoodItem>[];
    var inserted = false;
    for (var i = 0; i < items.length; i++) {
      if (match.indices.contains(i)) {
        if (!inserted) {
          result.add(merged);
          inserted = true;
        }
      } else {
        result.add(items[i]);
      }
    }
    return result;
  }

  _ComboMatch? _bestMatch(List<AiFoodItem> items) {
    // A dish that is already a whole combo must not be folded into another
    // combo; the user may have ordered an extra side on purpose.
    final wholeIndices = <int>{};
    for (var i = 0; i < items.length; i++) {
      if (MealComboLibrary.exact(items[i].name) != null) wholeIndices.add(i);
    }
    if (wholeIndices.length == items.length) return null;

    _ComboMatch? best;
    for (final combo in mealCombos) {
      final indices = <int>[];
      final hitTerms = <String>{};
      var mainHit = false;

      for (var i = 0; i < items.length; i++) {
        if (wholeIndices.contains(i)) continue;
        final name = MealComboLibrary.normalize(items[i].name);
        if (name.isEmpty) continue;

        var itemHit = false;
        for (final term in combo.searchTerms) {
          final value = MealComboLibrary.normalize(term);
          if (value.length < 2 || !name.contains(value)) continue;
          itemHit = true;
          hitTerms.add(value);
        }
        if (!itemHit) continue;

        indices.add(i);
        if (combo.mains.any((main) {
          final value = MealComboLibrary.normalize(main);
          return value.length >= 2 && name.contains(value);
        })) {
          mainHit = true;
        }
      }

      if (indices.length < 2 || !mainHit) continue;

      // A direct substring such as 牛肉 + 面条 -> 牛肉面 breaks ties between
      // similar combos (e.g. 牛腩面 vs 红烧牛肉面).
      final joined = indices
          .map((index) => MealComboLibrary.normalize(items[index].name))
          .join();
      final joinedBonus =
          combo.searchTerms.any((term) {
            final value = MealComboLibrary.normalize(term);
            return value.length >= 3 && joined.contains(value);
          })
          ? 30
          : 0;

      // Prefer the combo whose defining mains are actually on the plate:
      // 排骨 + 米饭 + 青菜 should become 排骨饭, not 豉汁排骨饭.
      final mainHits = combo.mains.where((main) {
        final value = MealComboLibrary.normalize(main);
        return value.length >= 2 &&
            indices.any(
              (index) =>
                  MealComboLibrary.normalize(items[index].name).contains(value),
            );
      }).length;
      final mainBonus = mainHits * 20 - (combo.mains.length - mainHits) * 5;

      final score =
          indices.length * 100 + hitTerms.length * 10 + joinedBonus + mainBonus;
      if (best == null || score > best.score) {
        best = _ComboMatch(combo, indices, score);
      }
    }
    return best;
  }

  AiFoodItem _merge(MealCombo combo, List<AiFoodItem> parts) {
    var grams = 0.0;
    var calories = 0.0;
    var protein = 0.0;
    var fat = 0.0;
    var carbs = 0.0;
    var sodium = 0.0;
    var confidence = 1.0;

    for (final part in parts) {
      grams += part.grams;
      calories += part.calories;
      protein += part.proteinG;
      fat += part.fatG;
      carbs += part.carbsG;
      sodium += part.sodiumMg;
      confidence = math.min(confidence, part.confidence);
    }

    // A recognition with missing totals still gets a usable record: fall back
    // to the curated combo estimate scaled to the recognized weight.
    if (calories <= 0 || grams <= 0) {
      grams = grams > 0 ? grams : combo.portionGrams;
      final ratio = grams / combo.portionGrams;
      calories = combo.calories * ratio;
      protein = combo.proteinG * ratio;
      fat = combo.fatG * ratio;
      carbs = combo.carbsG * ratio;
      sodium = combo.sodiumMg * ratio;
    }

    // Use the protein's crop as the merged thumbnail when possible; the
    // first item may be a side or the rice.
    final mainPart = parts.firstWhere((part) {
      final name = MealComboLibrary.normalize(part.name);
      return combo.mains.any((main) {
        final value = MealComboLibrary.normalize(main);
        return value.length >= 2 && name.contains(value);
      });
    }, orElse: () => parts.first);

    final alternatives = <String>{};
    for (final part in parts) {
      alternatives.addAll(part.alternatives);
    }
    return AiFoodItem(
      name: combo.name,
      grams: grams,
      calories: calories,
      proteinG: protein,
      fatG: fat,
      carbsG: carbs,
      sodiumMg: sodium,
      confidence: confidence,
      alternatives: alternatives.take(4).toList(),
      assumptions: [
        '已合并为整份套餐，营养为 ${parts.length} 个分项合计（估算）',
        '整份参考约 ${combo.calories} kcal',
      ],
      category: combo.category,
      photoPath: mainPart.photoPath,
      components: List<AiFoodItem>.unmodifiable(parts),
    );
  }
}

class _ComboMatch {
  const _ComboMatch(this.combo, this.indices, this.score);

  final MealCombo combo;
  final List<int> indices;
  final int score;
}
