import 'package:drift/drift.dart' show Value;
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';
import '../models/models.dart';
import '../utils/dates.dart';
import '../utils/nutrition.dart';

/// Owns the weight-loss plan lifecycle: backfilling an active plan for older
/// installs, starting a new plan, and resetting the current plan.
///
/// A plan snapshots the targets that were active when it started, while the
/// profile keeps the current goal/rate/activity mirrored so existing budget,
/// AI and trend code continues to read the active plan's numbers.
class WeightPlanService {
  WeightPlanService(this.db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final DateTime Function() _clock;

  /// Creates an active plan from the existing profile/target for installs
  /// that predate multi-plan support. No-op when an active plan exists or the
  /// user has not completed onboarding yet.
  Future<WeightPlan?> ensureActivePlan({DateTime? now}) async {
    final existing = await db.getActivePlan();
    if (existing != null) return existing;
    final profile = await db.getProfile();
    if (profile == null) return null;

    final plans = await db.getWeightPlans();
    final target = await db.getLatestTarget();
    final bmr = NutritionMath.bmr(
      sex: profile.sex,
      weightKg: profile.weightKg,
      heightCm: profile.heightCm,
      age: NutritionMath.ageFromBirthYear(profile.birthYear, now: _clock()),
    );
    final active = NutritionMath.estimatedActiveCalories(profile.activityLevel);
    final requestedDeficit = NutritionMath.dailyDeficitFromWeeklyRate(
      profile.weeklyRateKg,
    );
    final calories =
        target?.calories ??
        NutritionMath.safeCalorieTarget(
          tdee: bmr + active,
          deficit: requestedDeficit,
          sex: profile.sex,
        );
    final computedMacros = NutritionMath.macrosFor(
      calories: calories,
      weightKg: profile.weightKg,
    );
    final storedDeficit = double.tryParse(
      (await db.getSetting(SettingsKeys.fixedDeficit))?.trim() ?? '',
    );
    final deficit = storedDeficit != null && storedDeficit.isFinite
        ? storedDeficit.clamp(0.0, 1000.0).toDouble()
        : ((bmr + active - calories).clamp(0.0, 1000.0)).toDouble();

    final id = const Uuid().v4();
    await db.insertWeightPlan(
      WeightPlansCompanion.insert(
        id: id,
        name: '减脂计划 ${plans.length + 1}',
        startWeightKg: profile.weightKg,
        goalWeightKg: profile.goalWeightKg,
        weeklyRateKg: profile.weeklyRateKg,
        activityLevel: profile.activityLevel,
        calories: calories,
        proteinG: target?.proteinG ?? computedMacros.proteinG,
        fatG: target?.fatG ?? computedMacros.fatG,
        carbsG: target?.carbsG ?? computedMacros.carbsG,
        sodiumMg: target?.sodiumMg ?? computedMacros.sodiumMg,
        dailyDeficit: deficit.round(),
        startAt: profile.createdAt,
        isActive: const Value(true),
      ),
    );
    return db.getActivePlan();
  }

  /// Returns the next default plan name based on how many plans exist.
  Future<String> nextDefaultName() async {
    final plans = await db.getWeightPlans();
    return '减脂计划 ${plans.length + 1}';
  }

  /// Starts a new active plan, archiving the current one.
  ///
  /// Calculates calorie/macro targets locally from the profile, start weight,
  /// activity level and weekly rate (with the absolute safety floor), writes a
  /// new target row and resets goal milestones so progress starts fresh.
  Future<WeightPlan> createPlan({
    String? name,
    required double startWeightKg,
    required double goalWeightKg,
    required double weeklyRateKg,
    required String activityLevel,
    DateTime? startAt,
    double? deficitKcal,
  }) async {
    final profile = await db.getProfile();
    if (profile == null) {
      throw StateError('还没有个人资料，无法创建计划');
    }
    final now = startAt ?? _clock();
    final safeRate = weeklyRateKg > 0 ? -weeklyRateKg : weeklyRateKg;
    final bmr = NutritionMath.bmr(
      sex: profile.sex,
      weightKg: startWeightKg,
      heightCm: profile.heightCm,
      age: NutritionMath.ageFromBirthYear(profile.birthYear, now: _clock()),
    );
    final active = NutritionMath.estimatedActiveCalories(activityLevel);
    final requestedDeficit =
        (deficitKcal ?? NutritionMath.dailyDeficitFromWeeklyRate(safeRate))
            .clamp(0.0, 1000.0)
            .toDouble();
    final calories = NutritionMath.safeCalorieTarget(
      tdee: bmr + active,
      deficit: requestedDeficit,
      sex: profile.sex,
    );
    final effectiveDeficit = ((bmr + active) - calories)
        .clamp(0.0, 1000.0)
        .toDouble();
    final macros = NutritionMath.macrosFor(
      calories: calories,
      weightKg: startWeightKg,
    );

    final plans = await db.getWeightPlans();
    final trimmedName = name?.trim() ?? '';
    final planName = trimmedName.isEmpty
        ? '减脂计划 ${plans.length + 1}'
        : trimmedName;
    final id = const Uuid().v4();

    await db.transaction(() async {
      await db.deactivateActivePlans(now);
      await db.insertWeightPlan(
        WeightPlansCompanion.insert(
          id: id,
          name: planName,
          startWeightKg: startWeightKg,
          goalWeightKg: goalWeightKg,
          weeklyRateKg: safeRate,
          activityLevel: activityLevel,
          calories: calories,
          proteinG: macros.proteinG,
          fatG: macros.fatG,
          carbsG: macros.carbsG,
          sodiumMg: macros.sodiumMg,
          dailyDeficit: effectiveDeficit.round(),
          startAt: now,
          isActive: const Value(true),
        ),
      );
      await db.updateProfilePlan(
        weightKg: startWeightKg,
        goalWeightKg: goalWeightKg,
        weeklyRateKg: safeRate,
        activityLevel: activityLevel,
      );
      await db.addTarget(
        TargetsCompanion.insert(
          calories: calories,
          proteinG: macros.proteinG,
          fatG: macros.fatG,
          carbsG: macros.carbsG,
          sodiumMg: macros.sodiumMg,
        ),
      );
      await db.setSetting(
        SettingsKeys.fixedDeficit,
        effectiveDeficit.round().toString(),
      );
      await db.deleteGoalMilestonesOfKind('weight');
      await _ensureStartWeightLog(startWeightKg, now, note: '计划开始');
    });
    return (await db.getActivePlan())!;
  }

  /// Restarts the active plan from today using the current weight.
  ///
  /// Keeps the goal, weekly rate, target snapshot and all food/weight history.
  /// Day counting and goal milestones restart, so the same goal run does not
  /// inherit milestones from the previous attempt.
  Future<WeightPlan> resetActivePlan({
    double? startWeightKg,
    DateTime? at,
  }) async {
    final active = await db.getActivePlan();
    if (active == null) {
      throw StateError('还没有进行中的计划');
    }
    final now = at ?? _clock();
    final logs = await db.getWeightLogs();
    final profile = await db.getProfile();
    final current =
        startWeightKg ??
        (logs.isNotEmpty ? logs.last.weightKg : null) ??
        profile?.weightKg ??
        active.startWeightKg;

    await db.transaction(() async {
      await db.updateWeightPlan(
        active.id,
        WeightPlansCompanion(
          startWeightKg: Value(current),
          startAt: Value(now),
        ),
      );
      if (profile != null) {
        await db.updateProfilePlan(
          weightKg: current,
          goalWeightKg: active.goalWeightKg,
          weeklyRateKg: active.weeklyRateKg,
          activityLevel: active.activityLevel,
        );
      }
      await db.deleteGoalMilestonesOfKind('weight');
      await _ensureStartWeightLog(current, now, note: '计划重置');
    });
    return (await db.getActivePlan())!;
  }

  /// Mirrors edits from the profile page onto the active plan.
  Future<void> syncProfileGoals({
    required double goalWeightKg,
    required double weeklyRateKg,
    required String activityLevel,
  }) async {
    final active = await db.getActivePlan();
    if (active == null) return;
    await db.updateActiveWeightPlan(
      WeightPlansCompanion(
        goalWeightKg: Value(goalWeightKg),
        weeklyRateKg: Value(weeklyRateKg > 0 ? -weeklyRateKg : weeklyRateKg),
        activityLevel: Value(activityLevel),
      ),
    );
  }

  /// Mirrors saved daily targets/deficit onto the active plan snapshot.
  Future<void> syncTargets({
    required int calories,
    required double proteinG,
    required double fatG,
    required double carbsG,
    required int sodiumMg,
    required double deficitKcal,
  }) async {
    final active = await db.getActivePlan();
    if (active == null) return;
    await db.updateActiveWeightPlan(
      WeightPlansCompanion(
        calories: Value(calories),
        proteinG: Value(proteinG),
        fatG: Value(fatG),
        carbsG: Value(carbsG),
        sodiumMg: Value(sodiumMg),
        dailyDeficit: Value(deficitKcal.round()),
      ),
    );
  }

  /// Adds a starting-weight log when there is no matching recent weight, so
  /// weight trends and milestones have an anchor for the new plan.
  Future<void> _ensureStartWeightLog(
    double weightKg,
    DateTime at, {
    required String note,
  }) async {
    final logs = await db.getWeightLogs();
    final latest = logs.isEmpty ? null : logs.last;
    // Same-day identical entry already anchors this plan; otherwise add one
    // so the new plan's start day has a weight log in trends/milestones.
    if (latest != null &&
        isSameDay(latest.loggedAt, at) &&
        (latest.weightKg - weightKg).abs() <= 0.05) {
      return;
    }
    await db.addWeightLog(
      WeightLogsCompanion.insert(
        id: const Uuid().v4(),
        weightKg: weightKg,
        loggedAt: at,
        note: Value(note),
      ),
    );
  }
}
