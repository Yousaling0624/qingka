import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/models/period_report.dart';

DaySummary daySummary(
  DateTime day, {
  required double intake,
  required double burn,
  double proteinG = 0,
  Map<String, double> caloriesByMeal = const {},
}) {
  return DaySummary(
    day: day,
    intake: intake,
    burn: burn,
    deficit: burn - intake,
    activeCalories: 300,
    proteinG: proteinG,
    entryCount: 3,
    caloriesByMeal: caloriesByMeal,
  );
}

WeightLog weight(DateTime loggedAt, double weightKg) {
  return WeightLog(
    id: 'w-${loggedAt.millisecondsSinceEpoch}',
    weightKg: weightKg,
    loggedAt: loggedAt,
    note: '',
    createdAt: loggedAt,
  );
}

void main() {
  group('PeriodReport', () {
    test('aggregates a calendar week around the selected day', () {
      final now = DateTime(2026, 12, 16, 10);
      final summaries = [
        // Previous Sunday: outside the Monday-start week.
        daySummary(
          DateTime(2026, 12, 13),
          intake: 3000,
          burn: 2000,
          proteinG: 10,
          caloriesByMeal: const {'dinner': 2500},
        ),
        daySummary(
          DateTime(2026, 12, 14),
          intake: 1700,
          burn: 2400,
          proteinG: 130,
          caloriesByMeal: const {'breakfast': 300, 'lunch': 500, 'dinner': 900},
        ),
        daySummary(
          DateTime(2026, 12, 15),
          intake: 1900,
          burn: 2400,
          proteinG: 110,
          caloriesByMeal: const {
            'breakfast': 400,
            'lunch': 500,
            'dinner': 1000,
          },
        ),
        daySummary(
          DateTime(2026, 12, 16),
          intake: 1600,
          burn: 2400,
          proteinG: 140,
          caloriesByMeal: const {'breakfast': 500, 'lunch': 500, 'dinner': 600},
        ),
      ];
      final weights = [
        weight(DateTime(2026, 12, 10), 72.0),
        weight(DateTime(2026, 12, 14), 71.5),
        weight(DateTime(2026, 12, 16), 71.4),
      ];

      final report = PeriodReport.fromData(
        period: ReportPeriod.week,
        now: now,
        summaries: summaries,
        weights: weights,
        calorieTarget: 1800,
        proteinTargetG: 120,
        plannedDeficit: 500,
        safeMinCalories: 1500,
      );

      expect(report.start, DateTime(2026, 12, 14));
      expect(report.end, DateTime(2026, 12, 16));
      expect(report.elapsedDays, 3);
      expect(report.loggedDays, 3);
      expect(report.avgIntake, closeTo(1733.33, 0.01));
      expect(report.avgDeficit, closeTo(666.67, 0.01));
      expect(report.proteinMetDays, 2);
      expect(report.weightChangeKg, closeTo(-0.1, 0.0001));
      expect(report.weightDays, 2);
      expect(report.tooFastWeightLoss, isFalse);

      final over = report.overLimitMeal!;
      expect(over.mealType, 'dinner');
      expect(over.overLimitDays, 3);
      expect(over.avgExcess, closeTo((360 + 460 + 60) / 3, 0.01));
      expect(over.budgetCalories, 540);
      expect(report.hasMealData, isTrue);

      expect(report.conclusion, contains('本周记录了 3/3 天'));
      expect(report.conclusion, contains('蛋白质达标 2/3 天'));
      expect(report.conclusion, contains('晚餐最容易超标（3 天）'));
      expect(
        report.suggestions.any((text) => text.contains('控制在 540 kcal 以内')),
        isTrue,
      );
      expect(
        report.suggestions.any((text) => text.contains('蛋白质达标 2/3 天')),
        isTrue,
      );
    });

    test('aggregates a calendar month and uses a pre-period weight', () {
      final now = DateTime(2026, 12, 16, 10);
      final summaries = [
        daySummary(
          DateTime(2026, 11, 30),
          intake: 3000,
          burn: 2000,
          proteinG: 0,
          caloriesByMeal: const {'breakfast': 2000},
        ),
        daySummary(
          DateTime(2026, 12, 1),
          intake: 1600,
          burn: 2400,
          proteinG: 90,
          caloriesByMeal: const {'lunch': 700, 'dinner': 400},
        ),
        daySummary(
          DateTime(2026, 12, 2),
          intake: 1800,
          burn: 2400,
          proteinG: 120,
          caloriesByMeal: const {'lunch': 800, 'dinner': 400},
        ),
        daySummary(
          DateTime(2026, 12, 16),
          intake: 1500,
          burn: 2400,
          proteinG: 105,
          caloriesByMeal: const {'lunch': 600, 'dinner': 400},
        ),
      ];
      final weights = [
        weight(DateTime(2026, 11, 28), 80.0),
        weight(DateTime(2026, 12, 15), 79.6),
      ];

      final report = PeriodReport.fromData(
        period: ReportPeriod.month,
        now: now,
        summaries: summaries,
        weights: weights,
        calorieTarget: 1800,
        proteinTargetG: 100,
        plannedDeficit: 500,
        safeMinCalories: 1500,
      );

      expect(report.start, DateTime(2026, 12, 1));
      expect(report.elapsedDays, 16);
      expect(report.loggedDays, 3);
      expect(report.avgDeficit, closeTo(766.67, 0.01));
      expect(report.proteinMetDays, 2);
      expect(report.weightChangeKg, closeTo(-0.4, 0.0001));
      expect(report.weightDays, 17);
      expect(report.overLimitMeal!.mealType, 'lunch');
      expect(report.overLimitMeal!.overLimitDays, 2);
      expect(report.conclusion, contains('本月记录了 3/16 天'));
      expect(
        report.suggestions.any((text) => text.contains('本月最容易超标的是午餐')),
        isTrue,
      );
      expect(
        report.suggestions.any((text) => text.contains('还有 13 天没有记录')),
        isTrue,
      );
    });

    test('asks for more records instead of concluding with too few days', () {
      final now = DateTime(2026, 12, 16, 10);
      final oneDay = PeriodReport.fromData(
        period: ReportPeriod.week,
        now: now,
        summaries: [
          daySummary(
            DateTime(2026, 12, 16),
            intake: 1800,
            burn: 2400,
            proteinG: 90,
          ),
        ],
        weights: const [],
        calorieTarget: 1800,
        proteinTargetG: 120,
        plannedDeficit: 500,
        safeMinCalories: 1500,
      );

      expect(oneDay.hasEnoughData, isFalse);
      expect(oneDay.suggestions, hasLength(1));
      expect(oneDay.suggestions.single, contains('先连续记录 3 天'));
      expect(oneDay.conclusion, contains('记录了 1/3 天'));

      final empty = PeriodReport.fromData(
        period: ReportPeriod.week,
        now: now,
        summaries: const [],
        weights: const [],
        calorieTarget: 1800,
        proteinTargetG: 120,
        plannedDeficit: 500,
        safeMinCalories: 1500,
      );

      expect(empty.loggedDays, 0);
      expect(empty.avgDeficit, isNull);
      expect(empty.conclusion, '本周还没有饮食记录，先记录一餐，总结会自动生成。');
      expect(empty.suggestions.single, contains('先记录一餐'));
    });

    test('negative deficit suggestion points at the over-limit meal once', () {
      final now = DateTime(2026, 12, 16, 10);
      final summaries = [
        for (var i = 14; i <= 16; i++)
          daySummary(
            DateTime(2026, 12, i),
            intake: 2600,
            burn: 2400,
            proteinG: 100,
            caloriesByMeal: const {
              'breakfast': 300,
              'lunch': 600,
              'dinner': 1300,
            },
          ),
      ];

      final report = PeriodReport.fromData(
        period: ReportPeriod.week,
        now: now,
        summaries: summaries,
        weights: const [],
        calorieTarget: 1800,
        proteinTargetG: 120,
        plannedDeficit: 500,
        safeMinCalories: 1500,
      );

      expect(report.avgDeficit, closeTo(-200, 0.01));
      final overSuggestions = report.suggestions
          .where((text) => text.contains('晚餐最容易超标'))
          .toList();
      expect(overSuggestions, hasLength(1));
      expect(overSuggestions.single, contains('平均摄入比消耗高 200 kcal'));
      expect(overSuggestions.single, contains('先把这一餐主食减 1/3'));
      expect(
        report.suggestions.any((text) => text.contains('蛋白质达标 0/3 天')),
        isTrue,
      );
    });

    test('safety rules flag low intake and fast weight loss', () {
      final now = DateTime(2026, 12, 16, 10);
      final summaries = [
        for (var i = 14; i <= 16; i++)
          daySummary(
            DateTime(2026, 12, i),
            intake: 1100,
            burn: 2200,
            proteinG: 70,
            caloriesByMeal: const {
              'breakfast': 200,
              'lunch': 450,
              'dinner': 450,
            },
          ),
      ];
      final weights = [
        weight(DateTime(2026, 12, 14), 80.0),
        weight(DateTime(2026, 12, 16), 78.0),
      ];

      final report = PeriodReport.fromData(
        period: ReportPeriod.week,
        now: now,
        summaries: summaries,
        weights: weights,
        calorieTarget: 1800,
        proteinTargetG: 120,
        plannedDeficit: 500,
        safeMinCalories: 1500,
      );

      expect(report.tooFastWeightLoss, isTrue);
      expect(report.overLimitMeal, isNull);
      expect(report.suggestions.first, contains('低于安全下限'));
      expect(report.suggestions.any((text) => text.contains('偏快')), isTrue);
      expect(report.conclusion, contains('各餐基本在目标分配内'));
    });

    test('reports a balanced period without inventing an over-limit meal', () {
      final now = DateTime(2026, 12, 16, 10);
      final summaries = [
        for (var i = 14; i <= 16; i++)
          daySummary(
            DateTime(2026, 12, i),
            intake: 1700,
            burn: 2200,
            proteinG: 130,
            caloriesByMeal: const {
              'breakfast': 400,
              'lunch': 600,
              'dinner': 500,
              'snack': 150,
            },
          ),
      ];

      final report = PeriodReport.fromData(
        period: ReportPeriod.week,
        now: now,
        summaries: summaries,
        weights: [weight(DateTime(2026, 12, 14), 70)],
        calorieTarget: 1800,
        proteinTargetG: 120,
        plannedDeficit: 500,
        safeMinCalories: 1500,
      );

      expect(report.overLimitMeal, isNull);
      expect(report.proteinMetDays, 3);
      expect(report.weightChangeKg, isNull);
      expect(report.conclusion, contains('各餐基本在目标分配内'));
      expect(report.suggestions, hasLength(1));
      expect(report.suggestions.single, contains('称重'));
    });
  });
}
