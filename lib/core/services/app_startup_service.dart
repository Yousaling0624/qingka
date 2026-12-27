import '../db/app_database.dart';
import '../models/models.dart';
import '../utils/nutrition.dart';
import 'milestone_service.dart';
import 'weight_plan_service.dart';

/// Runs idempotent data reconciliation after the database is opened.
class AppStartupService {
  AppStartupService(this.db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final DateTime Function() _clock;

  Future<void> run() async {
    await db.seedIfNeeded();

    final profile = await db.getProfile();
    if (profile == null) return;

    final existingWeights = await db.getWeightLogs();
    if (existingWeights.isNotEmpty) {
      await MilestoneService(db, clock: _clock).syncWeightMilestones(
        goalWeightKg: profile.goalWeightKg,
        logs: existingWeights,
      );
    }

    final latest = await db.getLatestTarget();
    if (latest != null) {
      final macroCalories = latest.proteinG * 4 + latest.fatG * 9;
      final pathological =
          latest.carbsG < 50 && macroCalories >= latest.calories - 40;
      final legacyAuto =
          (latest.proteinG - 1.6 * profile.weightKg).abs() <= 1.5 &&
          (latest.fatG - 0.8 * profile.weightKg).abs() <= 1.5;
      if (pathological && (!latest.manual || legacyAuto)) {
        final formulaBmr = NutritionMath.bmr(
          sex: profile.sex,
          weightKg: profile.weightKg,
          heightCm: profile.heightCm,
          age: NutritionMath.ageFromBirthYear(profile.birthYear, now: _clock()),
        );
        final repairedCalories = latest.calories < formulaBmr
            ? formulaBmr.round()
            : latest.calories;
        final macros = NutritionMath.macrosFor(
          calories: repairedCalories,
          weightKg: profile.weightKg,
        );
        if (macros.carbsG >= 50) {
          await db.addTarget(
            TargetsCompanion.insert(
              calories: repairedCalories,
              proteinG: macros.proteinG,
              fatG: macros.fatG,
              carbsG: macros.carbsG,
              sodiumMg: latest.sodiumMg,
            ),
          );
        }
      }
    }

    final stored = await db.getSetting(SettingsKeys.fixedDeficit);
    if (stored == null || stored.trim().isEmpty) {
      final deficit = NutritionMath.dailyDeficitFromWeeklyRate(
        profile.weeklyRateKg,
      );
      if (deficit > 0) {
        await db.setSetting(
          SettingsKeys.fixedDeficit,
          deficit.round().toString(),
        );
      }
    }

    await WeightPlanService(db, clock: _clock).ensureActivePlan();
  }
}
