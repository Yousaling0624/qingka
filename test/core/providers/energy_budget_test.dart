import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/utils/dates.dart';
import 'package:qingka/core/utils/nutrition.dart';

import '../../support/fixtures.dart';

class _FixedSelectedDayNotifier extends SelectedDayNotifier {
  _FixedSelectedDayNotifier(this.day);

  final DateTime day;

  @override
  DateTime build() => day;
}

Future<void> _seedProfile(AppDatabase db) => db.saveProfile(
  ProfilesCompanion.insert(
    sex: 'male',
    birthYear: 1996,
    heightCm: 175,
    weightKg: 75,
    goalWeightKg: 65,
    activityLevel: 'moderate',
    weeklyRateKg: -0.5,
    onboardingDone: const Value(true),
  ),
);

void main() {
  late DateTime today;
  late DateTime yesterday;

  setUp(() {
    today = startOfDay(DateTime.now());
    yesterday = DateTime(today.year, today.month, today.day - 1);
  });

  Future<ProviderContainer> containerWith({
    required AppDatabase db,
    required DateTime selectedDay,
    HealthSummary todayHealth = const HealthSummary(
      activeCalories: 0,
      steps: 0,
      source: 'Health Connect',
    ),
    double sevenDayAverage = 300,
    double plannedDeficit = 550,
    List<MealEntry> entries = const <MealEntry>[],
    DateTime? now,
  }) async {
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        if (now != null) clockProvider.overrideWithValue(() => now),
        profileProvider.overrideWith((ref) => Stream.value(makeProfile())),
        selectedDayProvider.overrideWith(
          () => _FixedSelectedDayNotifier(selectedDay),
        ),
        todayHealthProvider.overrideWith((ref) async => todayHealth),
        sevenDayAverageProvider.overrideWith((ref) async => sevenDayAverage),
        plannedDeficitProvider.overrideWithValue(plannedDeficit),
        todayEntriesProvider.overrideWith((ref) => Stream.value(entries)),
      ],
    );
    final subscriptions = <ProviderSubscription<dynamic>>[
      container.listen(profileProvider, (_, _) {}),
      container.listen(todayHealthProvider, (_, _) {}),
      container.listen(sevenDayAverageProvider, (_, _) {}),
      container.listen(todayEntriesProvider, (_, _) {}),
      if (!isSameDay(selectedDay, today))
        container.listen(selectedDayHealthSampleProvider, (_, _) {}),
    ];
    addTearDown(() {
      for (final subscription in subscriptions) {
        subscription.close();
      }
    });
    await container.read(profileProvider.future);
    await container.read(todayHealthProvider.future);
    await container.read(sevenDayAverageProvider.future);
    await container.read(todayEntriesProvider.future);
    if (!isSameDay(selectedDay, today)) {
      await container.read(selectedDayHealthSampleProvider.future);
    }
    return container;
  }

  test('past day uses the health sample stored for that day', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await db.upsertHealthSample(
      HealthSamplesCompanion.insert(
        day: yesterday,
        source: 'health_connect',
        activeCalories: const Value(1050),
        totalCalories: const Value(1050),
      ),
    );

    final container = await containerWith(
      db: db,
      selectedDay: yesterday,
      entries: [makeMealEntry(calories: 2048.5, eatenAt: yesterday)],
    );
    addTearDown(container.dispose);

    final budget = container.read(dailyEnergyBudgetProvider)!;
    final expectedBmr = NutritionMath.bmr(
      sex: 'male',
      weightKg: 75,
      heightCm: 175,
      age: NutritionMath.ageFromBirthYear(1996),
    );
    expect(budget.activeCalories, 1050);
    expect(budget.bmr, closeTo(expectedBmr, 0.01));
    expect(budget.calorieBudget, closeTo(expectedBmr + 1050 - 550, 0.01));
    expect(budget.isOver, isFalse);
    expect(budget.remainingCalories, greaterThan(0));
  });

  test(
    'past day without a sample falls back to the completed-day average',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final container = await containerWith(
        db: db,
        selectedDay: yesterday,
        sevenDayAverage: 320,
      );
      addTearDown(container.dispose);

      final budget = container.read(dailyEnergyBudgetProvider)!;
      expect(budget.activeCalories, 320);
    },
  );

  test('today uses the seven-day average activity and measured BMR', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await db.upsertHealthSample(
      HealthSamplesCompanion.insert(
        day: today,
        source: 'health_connect',
        activeCalories: const Value(999),
        totalCalories: const Value(999),
      ),
    );

    final container = await containerWith(
      db: db,
      selectedDay: today,
      sevenDayAverage: 320,
      todayHealth: const HealthSummary(
        activeCalories: 1,
        steps: 20,
        source: 'Health Connect',
        basalGranted: true,
        basalCalories: 2365,
      ),
    );
    addTearDown(container.dispose);

    final budget = container.read(dailyEnergyBudgetProvider)!;
    // Today's partial 1 kcal must not drive the target.
    expect(budget.activeCalories, 320);
    expect(budget.bmr, 2365);
    expect(budget.calorieBudget, closeTo(2365 + 320 - 550, 0.01));
  });

  test(
    'first day without an average falls back to the activity estimate',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final container = await containerWith(
        db: db,
        selectedDay: today,
        sevenDayAverage: 0,
        todayHealth: const HealthSummary(
          activeCalories: 1,
          steps: 20,
          source: 'Health Connect',
        ),
      );
      addTearDown(container.dispose);

      final budget = container.read(dailyEnergyBudgetProvider)!;
      // makeProfile() is moderately active, so the fallback is 450 kcal.
      expect(budget.activeCalories, 450);
    },
  );

  test(
    'today trend uses the same planned activity as the home budget',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await _seedProfile(db);
      final fixedNow = DateTime(today.year, today.month, today.day, 12);

      final container = await containerWith(
        db: db,
        selectedDay: today,
        now: fixedNow,
        sevenDayAverage: 320,
        todayHealth: const HealthSummary(
          activeCalories: 1,
          steps: 20,
          source: 'Health Connect',
          basalGranted: true,
          basalCalories: 2365,
        ),
      );
      addTearDown(container.dispose);

      final summaries = await container.read(daySummariesProvider.future);
      final todaySummary = summaries.firstWhere(
        (summary) => isSameDay(summary.day, today),
      );

      expect(todaySummary.activeCalories, 320);
      expect(todaySummary.burn, closeTo(2365 + 320, 0.01));
    },
  );

  test('legacy demo health samples do not enter trend history', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await _seedProfile(db);
    await db.upsertHealthSample(
      HealthSamplesCompanion.insert(
        day: yesterday,
        source: HealthSampleSource.demo,
        activeCalories: const Value(999),
        totalCalories: const Value(999),
        steps: const Value(15000),
      ),
    );
    final fixedNow = DateTime(today.year, today.month, today.day, 12);

    final container = await containerWith(
      db: db,
      selectedDay: today,
      now: fixedNow,
      sevenDayAverage: 320,
    );
    addTearDown(container.dispose);

    final summaries = await container.read(daySummariesProvider.future);
    final yesterdaySummary = summaries.firstWhere(
      (summary) => isSameDay(summary.day, yesterday),
    );

    expect(yesterdaySummary.activeCalories, 320);
  });
}
