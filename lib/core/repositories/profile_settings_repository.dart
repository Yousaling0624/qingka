import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db/app_database.dart';
import '../models/models.dart';
import '../providers.dart'
    show clockProvider, databaseProvider, weightPlanServiceProvider;
import '../services/weight_plan_service.dart';

final profileSettingsRepositoryProvider = Provider<ProfileSettingsRepository>((
  ref,
) {
  return ProfileSettingsRepository(
    ref.watch(databaseProvider),
    ref.watch(weightPlanServiceProvider),
    ref.watch(clockProvider),
  );
});

class ProfileSettingsRepository {
  ProfileSettingsRepository(this._db, this.weightPlans, this.clock);

  final AppDatabase _db;
  final WeightPlanService weightPlans;
  final DateTime Function() clock;

  Future<Profile?> getProfile() => _db.getProfile();

  int ageFromBirthYear(int birthYear) => clock().year - birthYear;

  Future<void> saveProfile({
    required String sex,
    required int age,
    required double heightCm,
    required double weightKg,
    required double goalWeightKg,
    required String activityLevel,
    required double weeklyRateKg,
  }) async {
    final now = clock();
    await _db.transaction(() async {
      await _db
          .into(_db.profiles)
          .insertOnConflictUpdate(
            ProfilesCompanion(
              id: const Value(1),
              sex: Value(sex),
              birthYear: Value(now.year - age),
              heightCm: Value(heightCm),
              weightKg: Value(weightKg),
              goalWeightKg: Value(goalWeightKg),
              activityLevel: Value(activityLevel),
              weeklyRateKg: Value(weeklyRateKg),
              updatedAt: Value(now),
            ),
          );
      await weightPlans.syncProfileGoals(
        goalWeightKg: goalWeightKg,
        weeklyRateKg: weeklyRateKg,
        activityLevel: activityLevel,
      );
    });
  }

  Future<void> completeOnboarding({
    required String sex,
    required int age,
    required double heightCm,
    required double weightKg,
    required double goalWeightKg,
    required String activityLevel,
    required double weeklyRateKg,
    required int calories,
    required double proteinG,
    required double fatG,
    required double carbsG,
    required int sodiumMg,
    required double effectiveDeficit,
    required bool fastingEnabled,
    required FastingMealPlan fastingMealPlan,
    required bool demoHealth,
    required bool notificationHealthEnabled,
  }) async {
    final now = clock();
    await _db
        .into(_db.profiles)
        .insertOnConflictUpdate(
          ProfilesCompanion.insert(
            id: const Value(1),
            sex: sex,
            birthYear: now.year - age,
            heightCm: heightCm,
            weightKg: weightKg,
            goalWeightKg: goalWeightKg,
            activityLevel: activityLevel,
            weeklyRateKg: weeklyRateKg,
            onboardingDone: const Value(true),
            updatedAt: Value(now),
          ),
        );
    await _db.addTarget(
      TargetsCompanion.insert(
        calories: calories,
        proteinG: proteinG,
        fatG: fatG,
        carbsG: carbsG,
        sodiumMg: sodiumMg,
        effectiveFrom: Value(now),
        updatedAt: Value(now),
      ),
    );
    await _db.setSettings({
      SettingsKeys.fastingEnabled: fastingEnabled.toString(),
      SettingsKeys.fastingStartHour: '12',
      SettingsKeys.fastingEndHour: '20',
      SettingsKeys.fastingMealPlan: fastingMealPlan.storageValue,
      SettingsKeys.fixedDeficit: effectiveDeficit
          .clamp(0.0, 1000.0)
          .round()
          .toString(),
      SettingsKeys.demoHealth: demoHealth.toString(),
      SettingsKeys.notificationHealthEnabled: notificationHealthEnabled
          .toString(),
      SettingsKeys.notificationsEnabled: 'false',
      SettingsKeys.aiEnabled: 'true',
    });
    await weightPlans.ensureActivePlan(now: now);
  }

  Future<void> saveDailyTargets({
    required int calories,
    required double proteinG,
    required double fatG,
    required double carbsG,
    required int sodiumMg,
    required double deficitKcal,
    required double weeklyRateKg,
  }) async {
    final now = clock();
    await _db.transaction(() async {
      await _db.addTarget(
        TargetsCompanion.insert(
          calories: calories,
          proteinG: proteinG,
          fatG: fatG,
          carbsG: carbsG,
          sodiumMg: sodiumMg,
          manual: const Value(true),
          effectiveFrom: Value(now),
          updatedAt: Value(now),
        ),
      );
      await _db.setSetting(
        SettingsKeys.fixedDeficit,
        deficitKcal.round().toString(),
      );
      await weightPlans.syncTargets(
        calories: calories,
        proteinG: proteinG,
        fatG: fatG,
        carbsG: carbsG,
        sodiumMg: sodiumMg,
        deficitKcal: deficitKcal,
      );
      final profile = await _db.getProfile();
      if (profile != null) {
        await (_db.update(
          _db.profiles,
        )..where((row) => row.id.equals(1))).write(
          ProfilesCompanion(
            weeklyRateKg: Value(weeklyRateKg),
            updatedAt: Value(now),
          ),
        );
        await weightPlans.syncProfileGoals(
          goalWeightKg: profile.goalWeightKg,
          weeklyRateKg: weeklyRateKg,
          activityLevel: profile.activityLevel,
        );
      }
    });
  }
}
