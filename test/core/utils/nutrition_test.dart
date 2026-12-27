import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/utils/nutrition.dart';

void main() {
  group('NutritionMath.bmr', () {
    test('uses Mifflin-St Jeor for male and female', () {
      expect(
        NutritionMath.bmr(sex: 'male', weightKg: 75, heightCm: 175, age: 30),
        closeTo(1698.75, 0.01),
      );
      expect(
        NutritionMath.bmr(sex: 'female', weightKg: 60, heightCm: 165, age: 30),
        closeTo(1320.25, 0.01),
      );
    });

    test('age is derived from the current year', () {
      final year = DateTime.now().year;
      expect(NutritionMath.ageFromBirthYear(year - 30), 30);
    });

    test('age can be derived from an injected date', () {
      expect(
        NutritionMath.ageFromBirthYear(1990, now: DateTime(2026, 1, 1)),
        36,
      );
    });
  });

  group('NutritionMath.estimatedActiveCalories', () {
    test('maps activity levels and falls back to moderate', () {
      expect(NutritionMath.estimatedActiveCalories('sedentary'), 200);
      expect(NutritionMath.estimatedActiveCalories('light'), 300);
      expect(NutritionMath.estimatedActiveCalories('moderate'), 450);
      expect(NutritionMath.estimatedActiveCalories('active'), 600);
      expect(NutritionMath.estimatedActiveCalories('unknown'), 300);
    });
  });

  group('NutritionMath.dailyDeficitFromWeeklyRate', () {
    test('converts kg/week to kcal/day and ignores the sign', () {
      expect(
        NutritionMath.dailyDeficitFromWeeklyRate(-0.5),
        closeTo(550, 0.01),
      );
      expect(NutritionMath.dailyDeficitFromWeeklyRate(0.5), closeTo(550, 0.01));
      expect(NutritionMath.dailyDeficitFromWeeklyRate(0), 0);
      expect(
        NutritionMath.weeklyRateFromDailyDeficit(550),
        closeTo(-0.5, 0.0001),
      );
      expect(NutritionMath.weeklyRateFromDailyDeficit(0), 0);
    });
  });

  group('NutritionMath.safeCalorieTarget', () {
    test('never goes below the sex-specific safety floor', () {
      expect(
        NutritionMath.safeCalorieTarget(tdee: 2000, deficit: 600, sex: 'male'),
        1500,
      );
      expect(
        NutritionMath.safeCalorieTarget(
          tdee: 2000,
          deficit: 900,
          sex: 'female',
        ),
        1200,
      );
    });

    test('applies a normal deficit without the old BMR clamp', () {
      expect(
        NutritionMath.safeCalorieTarget(tdee: 2200, deficit: 700, sex: 'male'),
        1500,
      );
      expect(
        NutritionMath.safeCalorieTarget(tdee: 2200, deficit: 300, sex: 'male'),
        1900,
      );
    });

    test('uses the calculated target when it is safe', () {
      expect(
        NutritionMath.safeCalorieTarget(
          tdee: 2200,
          deficit: 500,
          sex: 'female',
        ),
        1700,
      );
    });

    test('allows a target below BMR when the absolute floor holds', () {
      expect(
        NutritionMath.safeCalorieTarget(tdee: 3000, deficit: 700, sex: 'male'),
        2300,
      );
    });
  });

  group('DailyEnergyBudget', () {
    test('zero deficit falls back to burn minus intake', () {
      const budget = DailyEnergyBudget(
        bmr: 1500,
        activeCalories: 300,
        plannedDeficit: 0,
        intake: 1600,
        sex: 'male',
      );

      expect(budget.burn, 1800);
      expect(budget.calorieBudget, 1800);
      expect(budget.remainingCalories, 200);
      expect(budget.isOver, isFalse);
      expect(budget.actualDeficit, 200);
    });

    test('normal deficit reduces the remaining budget below BMR', () {
      const budget = DailyEnergyBudget(
        bmr: 1800,
        activeCalories: 400,
        plannedDeficit: 500,
        intake: 1000,
        sex: 'male',
      );

      expect(budget.calorieBudget, 1700);
      expect(budget.remainingCalories, 700);
      expect(budget.actualDeficit, 1200);
      expect(budget.floorApplied, isFalse);
    });

    test('intake over the planned budget reports the overshoot', () {
      const budget = DailyEnergyBudget(
        bmr: 1800,
        activeCalories: 400,
        plannedDeficit: 500,
        intake: 2000,
        sex: 'male',
      );

      expect(budget.calorieBudget, 1700);
      expect(budget.remainingCalories, -300);
      expect(budget.isOver, isTrue);
      expect(budget.overCalories, 300);
    });

    test('zero activity still applies the plan up to the absolute floor', () {
      const budget = DailyEnergyBudget(
        bmr: 2049,
        activeCalories: 0,
        plannedDeficit: 500,
        intake: 1456,
        sex: 'male',
      );

      expect(budget.burn, 2049);
      expect(budget.calorieBudget, 1549);
      expect(budget.remainingCalories, 93);
      expect(budget.floorApplied, isFalse);

      const belowFloor = DailyEnergyBudget(
        bmr: 1000,
        activeCalories: 0,
        plannedDeficit: 500,
        intake: 0,
        sex: 'female',
      );
      expect(belowFloor.calorieBudget, 1200);
    });

    test('calorieBudget does not apply the floor when there is no plan', () {
      expect(
        NutritionMath.calorieBudget(tdee: 1000, deficit: 0, sex: 'female'),
        1000,
      );
    });
  });

  group('NutritionMath.scaleMacros', () {
    test('keeps the macro ratio on the new calorie budget', () {
      const stored = MacroTargets(
        calories: 2295,
        proteinG: 165,
        fatG: 75,
        carbsG: 240,
        sodiumMg: 2000,
      );
      final scaled = NutritionMath.scaleMacros(stored, 1887);
      expect(scaled.calories, 1887);
      expect(scaled.proteinG, closeTo(165 * 1887 / 2295, 0.01));
      expect(scaled.fatG, closeTo(75 * 1887 / 2295, 0.01));
      expect(scaled.carbsG, closeTo(240 * 1887 / 2295, 0.01));
      expect(scaled.sodiumMg, 2000);
      expect(
        scaled.proteinG * 4 + scaled.fatG * 9 + scaled.carbsG * 4,
        closeTo(1887, 0.01),
      );
    });

    test('returns the same split when calories already match', () {
      const stored = MacroTargets(
        calories: 1800,
        proteinG: 120,
        fatG: 60,
        carbsG: 195,
        sodiumMg: 2000,
      );
      expect(NutritionMath.scaleMacros(stored, 1800), same(stored));
    });
  });

  group('NutritionMath.macrosFor', () {
    test('splits calories into protein, fat and carbs', () {
      final macros = NutritionMath.macrosFor(calories: 1800, weightKg: 75);
      expect(macros.proteinG, closeTo(120, 0.01));
      expect(macros.fatG, closeTo(60, 0.01));
      expect(macros.carbsG, closeTo(195, 0.01));
      expect(macros.sodiumMg, 2000);
      expect(
        macros.proteinG * 4 + macros.fatG * 9 + macros.carbsG * 4,
        closeTo(1800, 0.01),
      );
    });

    test('rebalances fat and protein to keep a carb floor at low calories', () {
      final macros = NutritionMath.macrosFor(calories: 1500, weightKg: 110);
      expect(macros.proteinG, closeTo(132, 0.01));
      expect(macros.fatG, closeTo(66, 0.01));
      expect(macros.carbsG, closeTo(94.5, 0.01));
      expect(macros.carbsG, greaterThanOrEqualTo(80));
      expect(
        macros.proteinG * 4 + macros.fatG * 9 + macros.carbsG * 4,
        closeTo(1500, 0.01),
      );
    });

    test('keeps the traditional split when carbs have room', () {
      final macros = NutritionMath.macrosFor(calories: 1949, weightKg: 110);
      expect(macros.proteinG, closeTo(176, 0.01));
      expect(macros.fatG, closeTo(88, 0.01));
      expect(macros.carbsG, closeTo(113.25, 0.01));
    });

    test('never returns negative macros for impossible targets', () {
      final macros = NutritionMath.macrosFor(calories: 500, weightKg: 75);
      expect(macros.proteinG, greaterThanOrEqualTo(0));
      expect(macros.fatG, greaterThanOrEqualTo(0));
      expect(macros.carbsG, greaterThanOrEqualTo(0));
      expect(
        macros.proteinG * 4 + macros.fatG * 9 + macros.carbsG * 4,
        closeTo(500, 0.01),
      );
    });
  });

  group('helpers', () {
    test('deficit is burn minus intake', () {
      expect(NutritionMath.deficit(burn: 2200, intake: 1800), 400);
    });

    test('average handles empty, single and multiple values', () {
      expect(NutritionMath.average(const []), 0);
      expect(NutritionMath.average(const [5]), 5);
      expect(NutritionMath.average(const [1, 2, 3]), 2);
    });

    test('clamp keeps values inside the range', () {
      expect(NutritionMath.clamp(5, 0, 10), 5);
      expect(NutritionMath.clamp(-1, 0, 10), 0);
      expect(NutritionMath.clamp(11, 0, 10), 10);
    });
  });
}
