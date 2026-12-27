import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/repositories/profile_settings_repository.dart';
import 'package:qingka/core/services/weight_plan_service.dart';

import '../../support/fixtures.dart';

void main() {
  late AppDatabase db;
  late DateTime now;
  late ProfileSettingsRepository repository;

  setUp(() {
    now = DateTime(2026, 1, 15, 12, 30);
    db = AppDatabase.forTesting(NativeDatabase.memory(), clock: () => now);
    repository = ProfileSettingsRepository(
      db,
      WeightPlanService(db),
      () => now,
    );
  });

  tearDown(() => db.close());

  Future<void> completeOnboarding() {
    return repository.completeOnboarding(
      sex: 'male',
      age: 30,
      heightCm: 175,
      weightKg: 75,
      goalWeightKg: 65,
      activityLevel: 'moderate',
      weeklyRateKg: -0.5,
      calories: 1800,
      proteinG: 120,
      fatG: 60,
      carbsG: 195,
      sodiumMg: 2000,
      effectiveDeficit: 625.4,
      fastingEnabled: true,
      fastingMealPlan: FastingMealPlan.twoMeals,
      demoHealth: false,
      notificationHealthEnabled: true,
    );
  }

  test(
    'completeOnboarding writes profile, target, settings and plan',
    () async {
      await completeOnboarding();

      final profile = (await db.getProfile())!;
      expect(profile.birthYear, 1996);
      expect(profile.onboardingDone, isTrue);
      expect(profile.updatedAt, now);

      final target = (await db.getLatestTarget())!;
      expect(target.calories, 1800);
      expect(target.proteinG, 120);
      expect(target.fatG, 60);
      expect(target.carbsG, 195);
      expect(target.sodiumMg, 2000);
      expect(target.effectiveFrom, now);
      expect(target.updatedAt, now);

      expect(await db.getSetting(SettingsKeys.fastingEnabled), 'true');
      expect(await db.getSetting(SettingsKeys.fastingStartHour), '12');
      expect(await db.getSetting(SettingsKeys.fastingEndHour), '20');
      expect(
        await db.getSetting(SettingsKeys.fastingMealPlan),
        FastingMealPlan.twoMeals.storageValue,
      );
      expect(await db.getSetting(SettingsKeys.fixedDeficit), '625');
      expect(await db.getSetting(SettingsKeys.demoHealth), 'false');
      expect(
        await db.getSetting(SettingsKeys.notificationHealthEnabled),
        'true',
      );
      expect(await db.getSetting(SettingsKeys.notificationsEnabled), 'false');
      expect(await db.getSetting(SettingsKeys.aiEnabled), 'true');

      final activePlan = await db.getActivePlan();
      expect(activePlan, isNotNull);
      expect(activePlan!.goalWeightKg, 65);
      expect(activePlan.weeklyRateKg, closeTo(-0.5, 0.001));
      expect(activePlan.calories, 1800);
    },
  );

  test(
    'saveProfile computes birth year from clock and preserves onboarding',
    () async {
      await db
          .into(db.profiles)
          .insert(
            makeProfile(
              onboardingDone: true,
              createdAt: DateTime(2025, 6, 1),
            ).toCompanion(false),
          );
      await db.insertWeightPlan(
        makePlan(
          id: 'plan-1',
          goalWeightKg: 65,
          weeklyRateKg: -0.5,
          activityLevel: 'moderate',
        ).toCompanion(false),
      );

      now = DateTime(2026, 2, 1, 9);
      await repository.saveProfile(
        sex: 'female',
        age: 31,
        heightCm: 165,
        weightKg: 60,
        goalWeightKg: 55,
        activityLevel: 'light',
        weeklyRateKg: -0.75,
      );

      final profile = (await db.getProfile())!;
      expect(profile.birthYear, 1995);
      expect(profile.sex, 'female');
      expect(profile.weightKg, 60);
      expect(profile.goalWeightKg, 55);
      expect(profile.activityLevel, 'light');
      expect(profile.weeklyRateKg, closeTo(-0.75, 0.001));
      expect(profile.onboardingDone, isTrue);
      expect(profile.createdAt, DateTime(2025, 6, 1));
      expect(profile.updatedAt, now);

      final activePlan = (await db.getActivePlan())!;
      expect(activePlan.goalWeightKg, 55);
      expect(activePlan.weeklyRateKg, closeTo(-0.75, 0.001));
      expect(activePlan.activityLevel, 'light');
    },
  );

  test(
    'saveDailyTargets syncs target, profile and active plan atomically',
    () async {
      await completeOnboarding();
      now = DateTime(2026, 1, 20, 10, 15);

      await repository.saveDailyTargets(
        calories: 1900,
        proteinG: 130,
        fatG: 55,
        carbsG: 220,
        sodiumMg: 1800,
        deficitKcal: 650,
        weeklyRateKg: -0.8,
      );

      final target = (await db.getLatestTarget())!;
      expect(target.manual, isTrue);
      expect(target.calories, 1900);
      expect(target.proteinG, 130);
      expect(target.fatG, 55);
      expect(target.carbsG, 220);
      expect(target.sodiumMg, 1800);
      expect(target.updatedAt, now);
      expect(await db.getSetting(SettingsKeys.fixedDeficit), '650');

      final profile = (await db.getProfile())!;
      expect(profile.weeklyRateKg, closeTo(-0.8, 0.001));
      expect(profile.updatedAt, now);

      final activePlan = (await db.getActivePlan())!;
      expect(activePlan.calories, 1900);
      expect(activePlan.proteinG, 130);
      expect(activePlan.dailyDeficit, 650);
      expect(activePlan.weeklyRateKg, closeTo(-0.8, 0.001));
      expect(activePlan.goalWeightKg, 65);
    },
  );
}
