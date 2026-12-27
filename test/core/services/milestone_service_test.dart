import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/services/milestone_service.dart';
import 'package:qingka/core/services/weight_log_service.dart';

import '../../support/fixtures.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('sync records newly achieved nodes once', () async {
    final logs = [
      makeWeightLog(id: 'a', weightKg: 80),
      WeightLog(
        id: 'b',
        weightKg: 74.5,
        loggedAt: DateTime(2026, 1, 20),
        note: '',
        createdAt: DateTime(2026, 1, 20),
      ),
    ];
    final service = MilestoneService(db);

    final first = await service.syncWeightMilestones(
      goalWeightKg: 70,
      logs: logs,
    );
    expect(first.newlyAchieved.map((row) => row.percent), [25, 50]);
    expect(first.all, hasLength(2));
    expect(first.all.first.achievedWeightKg, 74.5);

    final second = await service.syncWeightMilestones(
      goalWeightKg: 70,
      logs: logs,
    );
    expect(second.newlyAchieved, isEmpty);
    expect(second.all, hasLength(2));
  });

  test('changing the goal resets the weight milestone track', () async {
    final logs = [
      makeWeightLog(id: 'a', weightKg: 80),
      WeightLog(
        id: 'b',
        weightKg: 77.4,
        loggedAt: DateTime(2026, 1, 20),
        note: '',
        createdAt: DateTime(2026, 1, 20),
      ),
    ];
    final service = MilestoneService(db);

    await service.syncWeightMilestones(goalWeightKg: 70, logs: logs);
    final stored = await db.getGoalMilestones();
    expect(stored, isNotEmpty);
    expect(stored.single.percent, 25);

    final result = await service.syncWeightMilestones(
      goalWeightKg: 60,
      logs: logs,
    );
    expect(result.all, isEmpty);
    expect(result.newlyAchieved, isEmpty);
    expect(await db.getGoalMilestones(), isEmpty);
  });

  test(
    'WeightLogService logs weight, updates profile and reports nodes',
    () async {
      final profile = makeProfile(weightKg: 80, goalWeightKg: 70);
      await db.saveProfile(
        ProfilesCompanion.insert(
          sex: profile.sex,
          birthYear: profile.birthYear,
          heightCm: profile.heightCm,
          weightKg: profile.weightKg,
          goalWeightKg: profile.goalWeightKg,
          activityLevel: profile.activityLevel,
          weeklyRateKg: profile.weeklyRateKg,
        ),
      );
      final service = WeightLogService(db);
      final storedProfile = await db.getProfile();

      final first = await service.logWeight(
        weightKg: 80,
        profile: storedProfile,
        at: DateTime(2026, 1, 1),
      );
      expect(first, isEmpty);

      final second = await service.logWeight(
        weightKg: 74,
        profile: storedProfile,
        at: DateTime(2026, 1, 10),
      );
      expect(second.map((row) => row.percent), [25, 50]);
      expect((await db.getProfile())!.weightKg, 74);
      expect(await db.getWeightLogs(), hasLength(2));
    },
  );

  test('WeightLogService stamps loggedAt from the injected clock', () async {
    final fixed = DateTime(2026, 4, 1, 9);
    await db.saveProfile(
      ProfilesCompanion.insert(
        sex: 'male',
        birthYear: 1996,
        heightCm: 175,
        weightKg: 80,
        goalWeightKg: 70,
        activityLevel: 'moderate',
        weeklyRateKg: -0.5,
      ),
    );
    final profile = await db.getProfile();
    await WeightLogService(
      db,
      clock: () => fixed,
    ).logWeight(weightKg: 75, profile: profile);
    expect((await db.getWeightLogs()).single.loggedAt, fixed);
  });
}
