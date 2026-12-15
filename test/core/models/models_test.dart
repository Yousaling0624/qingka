import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';

import '../../support/fixtures.dart';

void main() {
  group('FastingPlan', () {
    const plan = FastingPlan(enabled: true, startHour: 12);

    test('builds same-day windows', () {
      final day = DateTime(2026, 1, 1);
      expect(plan.windowStart(day), DateTime(2026, 1, 1, 12));
      expect(plan.windowEnd(day), DateTime(2026, 1, 1, 20));
    });

    test('always keeps an 8-hour eating window', () {
      expect(plan.endHour, 20);
      expect(const FastingPlan(enabled: true, startHour: 20).endHour, 4);
      expect(FastingPlan.fastingHours, 16);
      expect(FastingPlan.eatingHours, 8);
    });

    test('meal plan defaults to three meals and parses stored values', () {
      expect(plan.mealPlan, FastingMealPlan.threeMeals);
      expect(
        FastingMealPlan.fromStorage('two_meals'),
        FastingMealPlan.twoMeals,
      );
      expect(
        FastingMealPlan.fromStorage('unknown'),
        FastingMealPlan.threeMeals,
      );
      expect(FastingMealPlan.fromStorage(null), FastingMealPlan.threeMeals);
    });

    test(
      'builds a window that ends on the next day when crossing midnight',
      () {
        const overnight = FastingPlan(enabled: true, startHour: 20);
        expect(
          overnight.windowEnd(DateTime(2026, 1, 1)),
          DateTime(2026, 1, 2, 4),
        );
      },
    );

    test('overnight eating window stays open after midnight', () {
      const overnight = FastingPlan(enabled: true, startHour: 20);
      final now = DateTime(2026, 1, 2, 2);

      expect(overnight.isEatingWindow(now), isTrue);
      final status = overnight.status(now);
      expect(status.isEatingWindow, isTrue);
      expect(status.label, '进食窗口');
      expect(status.windowStart, DateTime(2026, 1, 1, 20));
      expect(status.windowEnd, DateTime(2026, 1, 2, 4));
      expect(status.target, DateTime(2026, 1, 2, 4));
      expect(status.remaining(now), const Duration(hours: 2));
      expect(status.progress(now), closeTo(0.75, 1e-9));
    });

    test('overnight window closes at its end and reopens in the evening', () {
      const overnight = FastingPlan(enabled: true, startHour: 20);

      expect(overnight.isEatingWindow(DateTime(2026, 1, 2, 4)), isFalse);
      expect(overnight.isEatingWindow(DateTime(2026, 1, 2, 19)), isFalse);
      expect(overnight.isEatingWindow(DateTime(2026, 1, 2, 21)), isTrue);

      final status = overnight.status(DateTime(2026, 1, 2, 5));
      expect(status.isEatingWindow, isFalse);
      expect(status.label, '断食中');
      expect(status.target, DateTime(2026, 1, 2, 20));
    });

    test('status before the eating window targets the start', () {
      final now = DateTime(2026, 1, 1, 9);
      final status = plan.status(now);
      expect(status.isEatingWindow, isFalse);
      expect(status.label, '断食中');
      expect(status.target, DateTime(2026, 1, 1, 12));
      expect(status.remaining(now), const Duration(hours: 3));
      expect(status.progress(now), closeTo(0.8125, 1e-9));
    });

    test('status at the start of the window is eating', () {
      final now = DateTime(2026, 1, 1, 12);
      final status = plan.status(now);
      expect(status.isEatingWindow, isTrue);
      expect(status.label, '进食窗口');
      expect(status.target, DateTime(2026, 1, 1, 20));
      expect(status.remaining(now), const Duration(hours: 8));
      expect(status.progress(now), 0);
    });

    test('status inside the window reports remaining time and progress', () {
      final now = DateTime(2026, 1, 1, 16);
      final status = plan.status(now);
      expect(status.remaining(now), const Duration(hours: 4));
      expect(status.progress(now), closeTo(0.5, 1e-9));
    });

    test('status at the end of the window targets the next day', () {
      final now = DateTime(2026, 1, 1, 20);
      final status = plan.status(now);
      expect(status.isEatingWindow, isFalse);
      expect(status.target, DateTime(2026, 1, 2, 12));
      expect(status.remaining(now), const Duration(hours: 16));
      expect(status.progress(now), 0);
    });

    test('status after the window counts down to the next start', () {
      final now = DateTime(2026, 1, 1, 21);
      final status = plan.status(now);
      expect(status.remaining(now), const Duration(hours: 15));
      expect(status.progress(now), closeTo(0.0625, 1e-9));
    });
  });

  group('AiFoodItem', () {
    const item = AiFoodItem(
      name: '宫保鸡丁',
      grams: 200,
      calories: 400,
      proteinG: 30,
      fatG: 24,
      carbsG: 16,
      sodiumMg: 1400,
      confidence: 0.8,
      gramsMin: 160,
      gramsMax: 260,
      caloriesMin: 320,
      caloriesMax: 480,
      assumptions: ['按餐馆做法估算'],
    );

    test('scaledTo scales nutrition and ranges but keeps metadata', () {
      final scaled = item.scaledTo(300);
      expect(scaled.grams, 300);
      expect(scaled.calories, closeTo(600, 0.01));
      expect(scaled.proteinG, closeTo(45, 0.01));
      expect(scaled.fatG, closeTo(36, 0.01));
      expect(scaled.carbsG, closeTo(24, 0.01));
      expect(scaled.sodiumMg, closeTo(2100, 0.01));
      expect(scaled.confidence, item.confidence);
      expect(scaled.gramsMin, closeTo(240, 0.01));
      expect(scaled.gramsMax, closeTo(390, 0.01));
      expect(scaled.caloriesMin, closeTo(480, 0.01));
      expect(scaled.caloriesMax, closeTo(720, 0.01));
      expect(scaled.assumptions, item.assumptions);
    });

    test('scaledTo zero grams zeros nutrition', () {
      final scaled = item.scaledTo(0);
      expect(scaled.grams, 0);
      expect(scaled.calories, 0);
      expect(scaled.proteinG, 0);
    });

    test('scaledTo keeps nutrition when the original grams are zero', () {
      const zeroGrams = AiFoodItem(
        name: '未知',
        grams: 0,
        calories: 100,
        proteinG: 10,
        fatG: 5,
        carbsG: 2,
        sodiumMg: 50,
      );
      final scaled = zeroGrams.scaledTo(80);
      expect(scaled.grams, 80);
      expect(scaled.calories, 100);
    });
  });

  group('AiFoodResult', () {
    test('sums calories across items', () {
      const result = AiFoodResult(
        items: [
          AiFoodItem(
            name: 'A',
            grams: 100,
            calories: 120,
            proteinG: 1,
            fatG: 1,
            carbsG: 1,
            sodiumMg: 1,
          ),
          AiFoodItem(
            name: 'B',
            grams: 100,
            calories: 80,
            proteinG: 1,
            fatG: 1,
            carbsG: 1,
            sodiumMg: 1,
          ),
        ],
      );
      expect(result.totalCalories, 200);
    });
  });

  group('DayTotals', () {
    test('zero is empty', () {
      const totals = DayTotals.zero;
      expect(totals.calories, 0);
      expect(totals.proteinG, 0);
      expect(totals.fatG, 0);
      expect(totals.carbsG, 0);
      expect(totals.sodiumMg, 0);
    });

    test('fromEntries sums all nutrition fields', () {
      final totals = DayTotals.fromEntries([
        makeMealEntry(
          id: 'a',
          calories: 100,
          proteinG: 10,
          fatG: 2,
          carbsG: 8,
          sodiumMg: 100,
        ),
        makeMealEntry(
          id: 'b',
          calories: 200,
          proteinG: 20,
          fatG: 4,
          carbsG: 16,
          sodiumMg: 200,
        ),
      ]);
      expect(totals.calories, 300);
      expect(totals.proteinG, 30);
      expect(totals.fatG, 6);
      expect(totals.carbsG, 24);
      expect(totals.sodiumMg, 300);
    });

    test('fromEntries returns zero for an empty list', () {
      final totals = DayTotals.fromEntries(const []);
      expect(totals.calories, 0);
    });
  });
}
