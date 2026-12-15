import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/utils/weight_plan.dart';

import '../../support/fixtures.dart';

void main() {
  test(
    'planDayNumber counts the start day as day 1 and handles month years',
    () {
      expect(planDayNumber(DateTime(2026, 1, 15), DateTime(2026, 1, 15)), 1);
      expect(
        planDayNumber(DateTime(2026, 1, 15), DateTime(2026, 1, 15, 23, 59)),
        1,
      );
      expect(planDayNumber(DateTime(2026, 1, 15), DateTime(2026, 1, 16)), 2);
      expect(planDayNumber(DateTime(2025, 12, 31), DateTime(2026, 1, 2)), 3);
      expect(planDayNumber(DateTime(2026, 2, 1), DateTime(2026, 1, 30)), 1);
    },
  );

  test('planWeightProgress clamps and handles gaining goals', () {
    expect(
      planWeightProgress(
        startWeightKg: 80,
        currentWeightKg: 75,
        goalWeightKg: 70,
      ),
      0.5,
    );
    expect(
      planWeightProgress(
        startWeightKg: 80,
        currentWeightKg: 85,
        goalWeightKg: 70,
      ),
      0,
    );
    expect(
      planWeightProgress(
        startWeightKg: 80,
        currentWeightKg: 65,
        goalWeightKg: 70,
      ),
      1,
    );
    expect(
      planWeightProgress(
        startWeightKg: 60,
        currentWeightKg: 62,
        goalWeightKg: 64,
      ),
      0.5,
    );
  });

  test('estimatePlanTargetDate projects from current weight and rate', () {
    final estimate = estimatePlanTargetDate(
      currentWeightKg: 72,
      goalWeightKg: 70,
      weeklyRateKg: -0.5,
      now: DateTime(2026, 1, 15),
    );
    expect(estimate, DateTime(2026, 2, 12));
    expect(
      estimatePlanTargetDate(
        currentWeightKg: 70.1,
        goalWeightKg: 70,
        weeklyRateKg: -0.5,
        now: DateTime(2026, 1, 15),
      ),
      isNull,
    );
    expect(
      estimatePlanTargetDate(
        currentWeightKg: 75,
        goalWeightKg: 70,
        weeklyRateKg: 0,
        now: DateTime(2026, 1, 15),
      ),
      isNull,
    );
  });

  test('currentPlanWeight ignores logs from before the plan start day', () {
    final plan = makePlan(startAt: DateTime(2026, 1, 15));
    final logs = [
      makeWeightLog(id: 'old', weightKg: 80),
      WeightLog(
        id: 'new',
        weightKg: 74,
        loggedAt: DateTime(2026, 1, 20),
        note: '',
        createdAt: DateTime(2026, 1, 20),
      ),
    ];
    expect(currentPlanWeight(plan: plan, logs: logs), 74);
    expect(currentPlanWeight(plan: plan, logs: const []), 75);
    expect(
      currentPlanWeight(plan: plan, logs: const [], fallbackWeightKg: 74.5),
      74.5,
    );
  });
}
