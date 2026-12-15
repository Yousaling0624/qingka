import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/utils/meal_allocation.dart';
import 'package:qingka/core/utils/nutrition.dart';

void main() {
  const targets = MacroTargets(
    calories: 2000,
    proteinG: 120,
    fatG: 60,
    carbsG: 240,
    sodiumMg: 2000,
  );

  test(
    'splits a full day across meals instead of giving it all to breakfast',
    () {
      final plan = buildMealBudgetPlan(
        targets: targets,
        totals: DayTotals.zero,
        now: DateTime(2026, 1, 15, 8),
      );

      expect(plan.currentMealType, 'breakfast');
      expect(plan.currentCalories, closeTo(500, 0.1));
      expect(plan.currentProteinG, closeTo(30, 0.1));
      expect(plan.slots.map((slot) => slot.mealType).toList(), [
        'breakfast',
        'lunch',
        'dinner',
        'snack',
      ]);
      expect(plan.slots[1].calories, closeTo(700, 0.1));
      expect(plan.slots[2].calories, closeTo(600, 0.1));
      expect(plan.slots[3].calories, closeTo(200, 0.1));
      expect(
        plan.slots.fold<double>(0, (sum, slot) => sum + slot.calories),
        closeTo(2000, 0.1),
      );
    },
  );

  test('raises lunch and dinner budgets when breakfast was skipped', () {
    final plan = buildMealBudgetPlan(
      targets: targets,
      totals: DayTotals.zero,
      now: DateTime(2026, 1, 15, 12),
    );

    expect(plan.currentMealType, 'lunch');
    expect(plan.skippedMeals, ['breakfast']);
    expect(plan.currentCalories, closeTo(900, 0.1));
    expect(plan.slots[2].calories, closeTo(800, 0.1));
    expect(plan.currentProteinG, lessThanOrEqualTo(55));
  });

  test('caps dinner so skipped days are not piled into one meal', () {
    final plan = buildMealBudgetPlan(
      targets: targets,
      totals: DayTotals.zero,
      now: DateTime(2026, 1, 15, 18),
    );

    expect(plan.currentMealType, 'dinner');
    expect(plan.skippedMeals, ['breakfast', 'lunch']);
    expect(plan.currentCalories, closeTo(800, 0.1));
    expect(plan.currentCalories, lessThan(plan.dailyTargetCalories * 0.5));
    expect(plan.remainingCalories, 2000);
  });

  test('shrinks remaining meal budgets when earlier meals were logged', () {
    final plan = buildMealBudgetPlan(
      targets: targets,
      totals: const DayTotals(
        calories: 600,
        proteinG: 30,
        fatG: 20,
        carbsG: 70,
        sodiumMg: 800,
      ),
      now: DateTime(2026, 1, 15, 12),
      loggedMeals: const {'breakfast'},
    );

    expect(plan.loggedMeals, ['breakfast']);
    expect(plan.skippedMeals, isEmpty);
    expect(plan.currentCalories, closeTo(630, 0.1));
    expect(plan.currentProteinG, closeTo(42, 0.1));
    expect(plan.slots.first.status, 'done');
  });

  test('keeps a small minimum budget when already over the daily target', () {
    final plan = buildMealBudgetPlan(
      targets: targets,
      totals: const DayTotals(
        calories: 2200,
        proteinG: 120,
        fatG: 70,
        carbsG: 250,
        sodiumMg: 2000,
      ),
      now: DateTime(2026, 1, 15, 18),
      loggedMeals: const {'breakfast', 'lunch'},
    );

    expect(plan.remainingCalories, 0);
    expect(plan.currentCalories, 200);
    expect(plan.currentProteinG, 0);
  });
}
