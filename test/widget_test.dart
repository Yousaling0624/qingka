import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/utils/nutrition.dart';

void main() {
  group('NutritionMath', () {
    test('Mifflin-St Jeor BMR', () {
      expect(
        NutritionMath.bmr(
          sex: 'male',
          weightKg: 75,
          heightCm: 175,
          age: 30,
        ),
        closeTo(1698.75, 0.01),
      );
      expect(
        NutritionMath.bmr(
          sex: 'female',
          weightKg: 60,
          heightCm: 165,
          age: 30,
        ),
        closeTo(1320.25, 0.01),
      );
    });

    test('calorie target never goes below the safety floor', () {
      expect(
        NutritionMath.safeCalorieTarget(
          tdee: 2000,
          deficit: 500,
          bmr: 1500,
          sex: 'male',
        ),
        1500,
      );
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

    test('macro split adds up to the calorie target', () {
      final macros = NutritionMath.macrosFor(calories: 1800, weightKg: 75);
      expect(macros.proteinG, closeTo(120, 0.01));
      expect(macros.fatG, closeTo(60, 0.01));
      expect(macros.carbsG, closeTo(195, 0.01));
      expect(
        macros.proteinG * 4 + macros.fatG * 9 + macros.carbsG * 4,
        closeTo(1800, 0.01),
      );
    });
  });

  group('FastingPlan', () {
    const plan = FastingPlan(
      enabled: true,
      startHour: 12,
      endHour: 20,
      protocol: '16:8',
    );

    test('before the eating window', () {
      final status = plan.status(DateTime(2026, 1, 1, 9));
      expect(status.isEatingWindow, isFalse);
      expect(status.label, '断食中');
      expect(status.target, DateTime(2026, 1, 1, 12));
    });

    test('inside the eating window', () {
      final status = plan.status(DateTime(2026, 1, 1, 13));
      expect(status.isEatingWindow, isTrue);
      expect(status.label, '进食窗口');
      expect(status.target, DateTime(2026, 1, 1, 20));
    });

    test('after the eating window targets the next day', () {
      final status = plan.status(DateTime(2026, 1, 1, 21));
      expect(status.isEatingWindow, isFalse);
      expect(status.target, DateTime(2026, 1, 2, 12));
    });
  });
}
