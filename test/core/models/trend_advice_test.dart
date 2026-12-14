import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/models/trend_advice.dart';
import 'package:qingka/core/utils/dates.dart';
import 'package:qingka/core/utils/nutrition.dart';

import '../../support/fixtures.dart';

void main() {
  final now = DateTime(2026, 12, 13, 20, 30);

  DaySummary summary({
    required int daysAgo,
    required double intake,
    required double burn,
    double protein = 0,
    double fat = 0,
    double carbs = 0,
    int entryCount = 1,
  }) {
    return DaySummary(
      day: startOfDay(now).subtract(Duration(days: daysAgo)),
      intake: intake,
      burn: burn,
      deficit: burn - intake,
      activeCalories: 0,
      proteinG: protein,
      fatG: fat,
      carbsG: carbs,
      entryCount: entryCount,
    );
  }

  WeightLog weight({
    required String id,
    required double kg,
    required int daysAgo,
  }) {
    final at = now.subtract(Duration(days: daysAgo));
    return WeightLog(
      id: id,
      weightKg: kg,
      loggedAt: at,
      note: '',
      createdAt: at,
    );
  }

  group('TrendSummary.fromData', () {
    test('averages logged days only and computes macro percentages', () {
      final result = TrendSummary.fromData(
        rangeDays: 7,
        summaries: [
          summary(
            daysAgo: 2,
            intake: 1800,
            burn: 2500,
            protein: 100,
            fat: 60,
            carbs: 200,
          ),
          summary(
            daysAgo: 1,
            intake: 1600,
            burn: 2400,
            protein: 80,
            fat: 50,
            carbs: 180,
          ),
          summary(daysAgo: 0, intake: 0, burn: 2200, entryCount: 0),
        ],
        weights: const [],
        profile: makeProfile(),
        plannedDeficit: 500,
        now: now,
      );

      expect(result.loggedDays, 2);
      expect(result.avgIntake, closeTo(1700, 0.001));
      expect(result.avgBurn, closeTo(2450, 0.001));
      expect(result.avgDeficit, closeTo(750, 0.001));
      expect(result.proteinPct, closeTo(180 * 4 / 3230 * 100, 0.001));
      expect(result.fatPct, closeTo(110 * 9 / 3230 * 100, 0.001));
      expect(result.carbsPct, closeTo(380 * 4 / 3230 * 100, 0.001));
      expect(result.hasEnoughData, isFalse);
      expect(result.hasMacroData, isTrue);
      expect(result.loggingRate, closeTo(2 / 7, 0.001));
      expect(result.dayKey, dateKey(now));
    });

    test('has enough data from three logged days', () {
      final result = TrendSummary.fromData(
        rangeDays: 7,
        summaries: [
          for (var i = 0; i < 3; i++)
            summary(daysAgo: i, intake: 1700, burn: 2400),
        ],
        weights: const [],
        profile: makeProfile(),
        plannedDeficit: 500,
        now: now,
      );

      expect(result.loggedDays, 3);
      expect(result.hasEnoughData, isTrue);
    });

    test('computes weight change per week and flags fast loss', () {
      final slow = TrendSummary.fromData(
        rangeDays: 7,
        summaries: [summary(daysAgo: 1, intake: 1700, burn: 2400)],
        weights: [
          weight(id: 'a', kg: 75, daysAgo: 6),
          weight(id: 'b', kg: 74.5, daysAgo: 0),
        ],
        profile: makeProfile(),
        plannedDeficit: 500,
        now: now,
      );
      expect(slow.weightChangeKg, closeTo(-0.5, 0.001));
      expect(slow.weightChangePerWeekKg, closeTo(-0.5 / 6 * 7, 0.001));
      expect(
        slow.weightChangePctPerWeek,
        closeTo(-0.5 / 6 * 7 / 75 * 100, 0.001),
      );
      expect(slow.tooFastWeightLoss, isFalse);

      final fast = TrendSummary.fromData(
        rangeDays: 7,
        summaries: [summary(daysAgo: 1, intake: 1700, burn: 2400)],
        weights: [
          weight(id: 'b', kg: 73.8, daysAgo: 0),
          weight(id: 'a', kg: 75, daysAgo: 7),
        ],
        profile: makeProfile(),
        plannedDeficit: 500,
        now: now,
      );
      expect(fast.weightChangeKg, closeTo(-1.2, 0.001));
      expect(fast.weightChangePctPerWeek, closeTo(-1.2 / 75 * 100, 0.001));
      expect(fast.tooFastWeightLoss, isTrue);
    });

    test('handles a single weight and missing profile safely', () {
      final result = TrendSummary.fromData(
        rangeDays: 14,
        summaries: const [],
        weights: [weight(id: 'a', kg: 70, daysAgo: 1)],
        profile: null,
        plannedDeficit: -100,
        now: now,
      );

      expect(result.loggedDays, 0);
      expect(result.avgIntake, 0);
      expect(result.weightChangeKg, isNull);
      expect(result.weightChangePerWeekKg, isNull);
      expect(result.tooFastWeightLoss, isFalse);
      expect(result.bmr, 0);
      expect(result.safeMinCalories, NutritionMath.calorieFloor('female'));
      expect(result.plannedDeficit, 0);
      expect(result.hasMacroData, isFalse);
    });

    test('safe floor is the sex-specific absolute floor', () {
      final profile = makeProfile(sex: 'male', weightKg: 75, heightCm: 175);
      final result = TrendSummary.fromData(
        rangeDays: 7,
        summaries: const [],
        weights: const [],
        profile: profile,
        plannedDeficit: 500,
        now: now,
      );
      final expectedBmr = NutritionMath.bmr(
        sex: profile.sex,
        weightKg: profile.weightKg,
        heightCm: profile.heightCm,
        age: NutritionMath.ageFromBirthYear(profile.birthYear),
      );

      expect(result.bmr, closeTo(expectedBmr, 0.001));
      expect(
        result.safeMinCalories,
        closeTo(NutritionMath.calorieFloor(profile.sex), 0.001),
      );
      expect(result.safeMinCalories, lessThan(result.bmr));
    });

    test('dataKey is stable until rounded trend data changes', () {
      TrendSummary build({double intake = 1700}) => TrendSummary.fromData(
        rangeDays: 7,
        summaries: [
          for (var i = 0; i < 3; i++)
            summary(daysAgo: i, intake: intake, burn: 2400),
        ],
        weights: const [],
        profile: makeProfile(),
        plannedDeficit: 500,
        now: now,
      );

      expect(build().dataKey, build().dataKey);
      expect(build().dataKey, isNot(build(intake: 1750).dataKey));
    });

    test('dataKey includes the weekly weight percentage', () {
      TrendSummary build(double firstKg) => TrendSummary.fromData(
        rangeDays: 7,
        summaries: [summary(daysAgo: 0, intake: 1700, burn: 2400)],
        weights: [
          weight(id: 'a', kg: firstKg, daysAgo: 7),
          weight(id: 'b', kg: firstKg - 0.5, daysAgo: 0),
        ],
        profile: makeProfile(),
        plannedDeficit: 500,
        now: now,
      );

      final light = build(50);
      final heavy = build(90);
      expect(light.weightChangePerWeekKg, closeTo(-0.5, 0.001));
      expect(heavy.weightChangePerWeekKg, closeTo(-0.5, 0.001));
      expect(light.dataKey, isNot(heavy.dataKey));
    });

    test('AI payload contains aggregates only', () {
      final result = TrendSummary.fromData(
        rangeDays: 7,
        summaries: [
          summary(
            daysAgo: 1,
            intake: 1700,
            burn: 2400,
            protein: 90,
            fat: 55,
            carbs: 190,
          ),
        ],
        weights: [
          weight(id: 'a', kg: 75, daysAgo: 7),
          weight(id: 'b', kg: 74.5, daysAgo: 0),
        ],
        profile: makeProfile(),
        plannedDeficit: 500,
        now: now,
      );
      final payload = result.toAiPayload();

      expect(
        payload.keys,
        containsAll(<String>[
          'range_days',
          'logged_days',
          'avg_intake',
          'avg_burn',
          'avg_deficit',
          'planned_deficit',
          'protein_pct',
          'fat_pct',
          'carbs_pct',
          'weight_change_kg',
          'weight_change_per_week_kg',
          'weight_change_pct_per_week',
          'bmr',
          'safe_min_calories',
          'too_fast',
        ]),
      );
      expect(payload['avg_intake'], 1700);
      expect(payload['weight_change_kg'], -0.5);
      expect(payload['too_fast'], isFalse);
      expect(payload.containsKey('sex'), isFalse);
      expect(payload.containsKey('height_cm'), isFalse);
      expect(payload.containsKey('weight_kg'), isFalse);
      expect(payload.containsKey('birth_year'), isFalse);
    });
  });
}
