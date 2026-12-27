import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/providers.dart';

import '../../support/fixtures.dart';

void main() {
  test('logStreakProvider derives today from clockProvider', () async {
    final fixed = DateTime(2026, 5, 10, 12);
    final entries = [
      makeMealEntry(id: 'entry-today', eatenAt: DateTime(2026, 5, 10, 8)),
      makeMealEntry(id: 'entry-yesterday', eatenAt: DateTime(2026, 5, 9, 8)),
    ];
    final container = ProviderContainer(
      overrides: [
        clockProvider.overrideWithValue(() => fixed),
        allMealEntriesProvider.overrideWith((ref) => Stream.value(entries)),
        weightLogsProvider.overrideWith((ref) => Stream.value(const [])),
      ],
    );
    final subscriptions = <ProviderSubscription<dynamic>>[
      container.listen(allMealEntriesProvider, (_, _) {}),
      container.listen(weightLogsProvider, (_, _) {}),
    ];
    addTearDown(() {
      for (final subscription in subscriptions) {
        subscription.close();
      }
      container.dispose();
    });
    await container.read(allMealEntriesProvider.future);
    await container.read(weightLogsProvider.future);

    final streak = container.read(logStreakProvider);
    expect(streak.current, 2);
    expect(streak.todayLogged, isTrue);
  });

  test(
    'weightGoalProgressProvider excludes logs after clockProvider time',
    () async {
      final fixed = DateTime(2026, 5, 10, 12);
      final logs = [
        WeightLog(
          id: 'weight-past',
          weightKg: 80,
          loggedAt: DateTime(2026, 5, 1),
          note: '',
          createdAt: DateTime(2026, 5, 1),
        ),
        WeightLog(
          id: 'weight-future',
          weightKg: 70,
          loggedAt: DateTime(2026, 5, 20),
          note: '',
          createdAt: DateTime(2026, 5, 20),
        ),
      ];
      final container = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(() => fixed),
          profileProvider.overrideWith(
            (ref) => Stream.value(makeProfile(weightKg: 80, goalWeightKg: 70)),
          ),
          activePlanProvider.overrideWith((ref) => Stream.value(null)),
          weightLogsProvider.overrideWith((ref) => Stream.value(logs)),
          goalMilestonesProvider.overrideWith((ref) => Stream.value(const [])),
        ],
      );
      final subscriptions = <ProviderSubscription<dynamic>>[
        container.listen(profileProvider, (_, _) {}),
        container.listen(activePlanProvider, (_, _) {}),
        container.listen(weightLogsProvider, (_, _) {}),
        container.listen(goalMilestonesProvider, (_, _) {}),
      ];
      addTearDown(() {
        for (final subscription in subscriptions) {
          subscription.close();
        }
        container.dispose();
      });
      await container.read(profileProvider.future);
      await container.read(activePlanProvider.future);
      await container.read(weightLogsProvider.future);
      await container.read(goalMilestonesProvider.future);

      final progress = container.read(weightGoalProgressProvider);
      expect(progress.currentWeightKg, 80);
    },
  );
}
