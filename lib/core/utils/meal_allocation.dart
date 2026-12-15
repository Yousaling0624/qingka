import 'dart:math' as math;

import '../models/models.dart';
import 'dates.dart';
import 'nutrition.dart';

/// One meal slot in the whole-day calorie allocation plan.
class MealBudgetSlot {
  const MealBudgetSlot({
    required this.mealType,
    required this.label,
    required this.status,
    required this.logged,
    required this.calories,
    required this.proteinG,
  });

  final String mealType;
  final String label;

  /// One of `done`, `skipped`, `current`, `upcoming`.
  final String status;
  final bool logged;
  final double calories;
  final double proteinG;

  bool get isSkipped => status == 'skipped';

  Map<String, dynamic> toJson() => {
    'meal': mealType,
    'label': label,
    'status': status,
    'logged': logged,
    'target_calories': _round1(calories),
    'target_protein_g': _round1(proteinG),
  };
}

/// Whole-day meal allocation derived from the daily target, today's intake,
/// the current time and which meals already have entries.
///
/// Default split: breakfast 25%, lunch 35%, dinner 30%, snack 10%.
/// Meals that already passed without being logged keep their share in the
/// remaining meals (for example skipping breakfast raises lunch and dinner),
/// but every main meal is capped at a reasonable single-meal share so skipped
/// calories are never piled into one dinner.
class MealBudgetPlan {
  const MealBudgetPlan({
    required this.currentMealType,
    required this.currentMealLabel,
    required this.currentCalories,
    required this.currentProteinG,
    required this.dailyTargetCalories,
    required this.remainingCalories,
    required this.slots,
  });

  final String currentMealType;
  final String currentMealLabel;
  final double currentCalories;
  final double currentProteinG;
  final double dailyTargetCalories;
  final double remainingCalories;
  final List<MealBudgetSlot> slots;

  List<String> get loggedMeals => [
    for (final slot in slots)
      if (slot.logged) slot.mealType,
  ];

  List<String> get skippedMeals => [
    for (final slot in slots)
      if (slot.isSkipped) slot.mealType,
  ];

  List<String> get remainingMeals => [
    for (final slot in slots)
      if (!slot.logged && !slot.isSkipped) slot.mealType,
  ];

  MealBudgetSlot get currentSlot =>
      slots.firstWhere((slot) => slot.mealType == currentMealType);

  Map<String, dynamic> toAiPayload() => {
    'this_meal_budget': {
      'meal': currentMealType,
      'label': currentMealLabel,
      'calories': _round1(currentCalories),
      'protein_g': _round1(currentProteinG),
    },
    'daily_target_calories': _round1(dailyTargetCalories),
    'logged_meals': loggedMeals,
    'skipped_meals': skippedMeals,
    'today_plan': [for (final slot in slots) slot.toJson()],
  };
}

const _mealOrder = ['breakfast', 'lunch', 'dinner', 'snack'];

/// Share of the daily target when all meals are still ahead.
const _mealWeights = <String, double>{
  'breakfast': 0.25,
  'lunch': 0.35,
  'dinner': 0.30,
  'snack': 0.10,
};

/// Hard ceiling for any single meal as a share of the daily target.
const _mealCaps = <String, double>{
  'breakfast': 0.30,
  'lunch': 0.45,
  'dinner': 0.40,
  'snack': 0.15,
};

const _proteinCaps = <String, double>{
  'breakfast': 35.0,
  'lunch': 55.0,
  'dinner': 55.0,
  'snack': 25.0,
};

const _minMealCalories = 200.0;

/// Builds the allocation for [now]. [loggedMeals] contains meal types that
/// already have at least one entry today.
MealBudgetPlan buildMealBudgetPlan({
  required MacroTargets targets,
  required DayTotals totals,
  required DateTime now,
  Set<String> loggedMeals = const {},
}) {
  final daily = targets.calories.isFinite && targets.calories > 0
      ? targets.calories.toDouble()
      : 0.0;
  final remainingCalories = math.max(0.0, daily - totals.calories);
  final currentMealType = mealTypeForTime(now);
  final currentIndex = _mealOrder.indexOf(currentMealType);
  final remainingSlots = currentIndex < 0
      ? _mealOrder
      : _mealOrder.sublist(currentIndex);

  // Water-filling: assign weights of the daily target to remaining meals and
  // cap any meal that would take too large a share, redistributing the rest.
  final preScale = <String, double>{};
  var budgetLeft = daily;
  var uncapped = [...remainingSlots];
  while (uncapped.isNotEmpty && budgetLeft > 0 && daily > 0) {
    final weightSum = uncapped.fold(
      0.0,
      (sum, meal) => sum + _mealWeights[meal]!,
    );
    if (weightSum <= 0) break;
    final overCap = <String>[];
    for (final meal in uncapped) {
      final share = budgetLeft * _mealWeights[meal]! / weightSum;
      if (share > daily * _mealCaps[meal]! + 1e-6) overCap.add(meal);
    }
    if (overCap.isEmpty) {
      for (final meal in uncapped) {
        preScale[meal] = budgetLeft * _mealWeights[meal]! / weightSum;
      }
      break;
    }
    for (final meal in overCap) {
      final capped = daily * _mealCaps[meal]!;
      preScale[meal] = capped;
      budgetLeft = math.max(0.0, budgetLeft - capped);
    }
    uncapped = [
      for (final meal in uncapped)
        if (!overCap.contains(meal)) meal,
    ];
  }

  final plannedTotal = remainingSlots.fold(
    0.0,
    (sum, meal) => sum + (preScale[meal] ?? 0.0),
  );
  final scale = plannedTotal <= 0
      ? 0.0
      : (remainingCalories / plannedTotal).clamp(0.0, 1.0).toDouble();

  final calories = <String, double>{
    for (final meal in remainingSlots) meal: (preScale[meal] ?? 0.0) * scale,
  };
  final currentRaw = calories[currentMealType] ?? 0.0;
  final currentCalories = math.max(_minMealCalories, currentRaw);

  // Protein: distribute today's remaining protein with the same weights and
  // cap per meal so a single meal never chases the whole day's shortfall.
  final remainingProtein = math.max(0.0, targets.proteinG - totals.proteinG);
  final proteinWeightSum = remainingSlots.fold(
    0.0,
    (sum, meal) => sum + _mealWeights[meal]!,
  );
  final protein = <String, double>{
    for (final meal in remainingSlots)
      meal: proteinWeightSum <= 0
          ? 0.0
          : math.min(
              remainingProtein * _mealWeights[meal]! / proteinWeightSum,
              _proteinCaps[meal]!,
            ),
  };
  final currentProtein = protein[currentMealType] ?? 0.0;

  final slots = <MealBudgetSlot>[];
  for (var i = 0; i < _mealOrder.length; i++) {
    final meal = _mealOrder[i];
    final logged = loggedMeals.contains(meal);
    final String status;
    if (meal == currentMealType) {
      status = 'current';
    } else if (i < currentIndex) {
      status = logged ? 'done' : 'skipped';
    } else {
      status = logged ? 'done' : 'upcoming';
    }
    final slotCalories = meal == currentMealType
        ? currentCalories
        : (calories[meal] ?? 0.0);
    slots.add(
      MealBudgetSlot(
        mealType: meal,
        label: mealTypeLabel(meal),
        status: status,
        logged: logged,
        calories: slotCalories,
        proteinG: protein[meal] ?? 0.0,
      ),
    );
  }

  return MealBudgetPlan(
    currentMealType: currentMealType,
    currentMealLabel: mealTypeLabel(currentMealType),
    currentCalories: currentCalories,
    currentProteinG: currentProtein,
    dailyTargetCalories: daily,
    remainingCalories: remainingCalories,
    slots: slots,
  );
}

double _round1(num value) => (value * 10).roundToDouble() / 10;
