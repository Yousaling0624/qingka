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
    });
  });

  group('NutritionMath.safeCalorieTarget', () {
    test('never goes below the sex-specific safety floor', () {
      expect(
        NutritionMath.safeCalorieTarget(
          tdee: 2000,
          deficit: 600,
          bmr: 1400,
          sex: 'male',
        ),
        1500,
      );
      expect(
        NutritionMath.safeCalorieTarget(
          tdee: 2000,
          deficit: 900,
          bmr: 1400,
          sex: 'female',
        ),
        1400,
      );
    });

    test('never goes below BMR when BMR is above the floor', () {
      expect(
        NutritionMath.safeCalorieTarget(
          tdee: 2200,
          deficit: 700,
          bmr: 1800,
          sex: 'male',
        ),
        1800,
      );
    });

    test('uses the calculated target when it is safe', () {
      expect(
        NutritionMath.safeCalorieTarget(
          tdee: 2200,
          deficit: 500,
          bmr: 1400,
          sex: 'female',
        ),
        1700,
      );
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

    test('clamps carbs and fat when protein alone nearly fills calories', () {
      final macros = NutritionMath.macrosFor(calories: 500, weightKg: 75);
      expect(macros.proteinG, closeTo(120, 0.01));
      expect(macros.carbsG, 0);
      expect(macros.fatG, closeTo(20 / 9, 0.01));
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
