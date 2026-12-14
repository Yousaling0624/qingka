import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/home_widget_service.dart';
import 'package:qingka/core/utils/nutrition.dart';

import '../../support/fixtures.dart';

DailyEnergyBudget _budget({double intake = 0}) => DailyEnergyBudget(
  bmr: 1900,
  activeCalories: 400,
  plannedDeficit: 500,
  intake: intake,
  sex: 'male',
);

void main() {
  test('payload shows remaining calories, intake budget and macros', () {
    final totals = DayTotals.fromEntries([
      makeMealEntry(calories: 500, proteinG: 31.4, fatG: 12.6, carbsG: 55.4),
      makeMealEntry(
        id: 'entry-2',
        calories: 300,
        proteinG: 8,
        fatG: 2,
        carbsG: 4,
      ),
    ]);
    final payload = buildHomeWidgetPayload(
      budget: _budget(intake: 800),
      totals: totals,
      now: DateTime(2026, 12, 14, 9, 5),
    );

    // 1900 + 400 - 500 = 1800 budget; 1800 - 800 = 1000 remaining.
    expect(payload.caption, '还可吃');
    expect(payload.over, isFalse);
    expect(payload.remaining, '1000');
    expect(payload.intake, '800');
    expect(payload.budget, '1800');
    expect(payload.macros, '蛋白 39g · 脂肪 15g · 碳水 59g');
    expect(payload.day, '2026-12-14');
    expect(payload.updatedLabel, '09:05');
  });

  test('payload switches to over calories when intake exceeds budget', () {
    final totals = DayTotals.fromEntries([
      makeMealEntry(calories: 2100, proteinG: 100, fatG: 80, carbsG: 200),
    ]);
    final payload = buildHomeWidgetPayload(
      budget: _budget(intake: 2100),
      totals: totals,
      now: DateTime(2026, 12, 14, 21, 30),
    );

    expect(payload.caption, '已超出');
    expect(payload.over, isTrue);
    expect(payload.remaining, '300'); // positive absolute amount over budget
    expect(payload.intake, '2100');
    expect(payload.budget, '1800');
    expect(payload.updatedLabel, '21:30');
  });

  test('payload includes every map field Kotlin reads', () {
    final payload = buildHomeWidgetPayload(
      budget: _budget(),
      totals: const DayTotals(
        calories: 0,
        proteinG: 0,
        fatG: 0,
        carbsG: 0,
        sodiumMg: 0,
      ),
      now: DateTime(2026, 12, 14, 8),
    );
    expect(payload.toMap().keys, {
      'caption',
      'remaining',
      'over',
      'intake',
      'budget',
      'macros',
      'day',
      'updatedLabel',
    });
    expect(payload.remaining, '1800');
    expect(payload.toMap()['over'], isFalse);
  });
}
