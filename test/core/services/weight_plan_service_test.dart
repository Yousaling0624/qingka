import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/weight_log_service.dart';
import 'package:qingka/core/services/weight_plan_service.dart';
import 'package:qingka/core/utils/nutrition.dart';

void main() {
  late AppDatabase db;
  late WeightPlanService service;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = WeightPlanService(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<Profile> seedProfile({
    double weightKg = 75,
    double goalWeightKg = 65,
    double weeklyRateKg = -0.5,
    String activityLevel = 'moderate',
    String sex = 'male',
    double heightCm = 175,
    int birthYear = 1996,
  }) async {
    await db.saveProfile(
      ProfilesCompanion.insert(
        sex: sex,
        birthYear: birthYear,
        heightCm: heightCm,
        weightKg: weightKg,
        goalWeightKg: goalWeightKg,
        activityLevel: activityLevel,
        weeklyRateKg: weeklyRateKg,
        onboardingDone: const Value(true),
      ),
    );
    return (await db.getProfile())!;
  }

  test(
    'ensureActivePlan backfills from existing profile and target once',
    () async {
      final profile = await seedProfile();
      await db.addTarget(
        TargetsCompanion.insert(
          calories: 1700,
          proteinG: 110,
          fatG: 55,
          carbsG: 190,
          sodiumMg: 2000,
        ),
      );
      await db.setSetting(SettingsKeys.fixedDeficit, '520');

      final created = await service.ensureActivePlan(now: DateTime(2026, 2, 1));
      expect(created, isNotNull);
      expect(created!.isActive, isTrue);
      expect(created.name, '减脂计划 1');
      expect(created.startWeightKg, profile.weightKg);
      expect(created.goalWeightKg, profile.goalWeightKg);
      expect(created.calories, 1700);
      expect(created.dailyDeficit, 520);
      expect(created.startAt, profile.createdAt);

      final again = await service.ensureActivePlan(now: DateTime(2026, 2, 2));
      expect(again!.id, created.id);
      expect(await db.getWeightPlans(), hasLength(1));
    },
  );

  test('ensureActivePlan is a no-op without a profile', () async {
    expect(await service.ensureActivePlan(), isNull);
    expect(await db.getWeightPlans(), isEmpty);
  });

  test('createPlan archives current plan and applies new targets', () async {
    final profile = await seedProfile();
    final first = await service.createPlan(
      name: '第一阶段',
      startWeightKg: 75,
      goalWeightKg: 65,
      weeklyRateKg: -0.5,
      activityLevel: 'moderate',
      startAt: DateTime(2026, 1, 1),
    );
    expect(first.name, '第一阶段');
    final bmr = NutritionMath.bmr(
      sex: profile.sex,
      weightKg: 75,
      heightCm: profile.heightCm,
      age: NutritionMath.ageFromBirthYear(profile.birthYear),
    );
    final tdee = bmr + NutritionMath.estimatedActiveCalories('moderate');
    final expectedCalories = NutritionMath.safeCalorieTarget(
      tdee: tdee,
      deficit: NutritionMath.dailyDeficitFromWeeklyRate(-0.5),
      sex: profile.sex,
    );
    expect(first.calories, expectedCalories);
    expect(first.dailyDeficit, (tdee - expectedCalories).round());

    // Old goal gets an achieved milestone that must be cleared on a new plan.
    await WeightLogService(db)
        .logWeight(weightKg: 70, profile: profile, at: DateTime(2026, 1, 10));
    expect(await db.getGoalMilestones(), isNotEmpty);

    final second = await service.createPlan(
      name: '第二阶段',
      startWeightKg: 70,
      goalWeightKg: 62,
      weeklyRateKg: -0.75,
      activityLevel: 'active',
      startAt: DateTime(2026, 2, 1),
    );

    final plans = await db.getWeightPlans();
    expect(plans, hasLength(2));
    expect(plans.where((plan) => plan.isActive), hasLength(1));
    expect(second.name, '第二阶段');
    expect(second.startWeightKg, 70);
    expect(second.goalWeightKg, 62);
    expect(second.weeklyRateKg, -0.75);
    expect(second.activityLevel, 'active');
    expect(second.calories, lessThan(first.calories));
    expect(
      plans.firstWhere((plan) => !plan.isActive).endedAt,
      DateTime(2026, 2, 1),
    );
    expect(await db.getGoalMilestones(), isEmpty);

    final storedProfile = await db.getProfile();
    expect(storedProfile!.goalWeightKg, 62);
    expect(storedProfile.weeklyRateKg, -0.75);
    expect(storedProfile.activityLevel, 'active');
    expect(storedProfile.weightKg, 70);
    expect((await db.getLatestTarget())!.calories, second.calories);
    expect(
      await db.getSetting(SettingsKeys.fixedDeficit),
      second.dailyDeficit.toString(),
    );
    final logs = await db.getWeightLogs();
    expect(logs.last.weightKg, 70);
    expect(logs.last.loggedAt, DateTime(2026, 2, 1));
  });

  test('createPlan respects the absolute calorie floor', () async {
    final profile = await seedProfile(
      sex: 'female',
      weightKg: 45,
      heightCm: 155,
      birthYear: 1970,
      activityLevel: 'sedentary',
    );
    final plan = await service.createPlan(
      name: '保底',
      startWeightKg: 45,
      goalWeightKg: 40,
      weeklyRateKg: -1.0,
      activityLevel: 'sedentary',
      startAt: DateTime(2026, 1, 1),
    );
    final floor = NutritionMath.calorieFloor(profile.sex).round();
    expect(plan.calories, floor);
    expect(plan.dailyDeficit, greaterThanOrEqualTo(0));
  });

  test('resetActivePlan restarts day count and clears milestones', () async {
    final profile = await seedProfile(weightKg: 80, goalWeightKg: 70);
    final plan = await service.createPlan(
      name: '减脂',
      startWeightKg: 80,
      goalWeightKg: 70,
      weeklyRateKg: -0.5,
      activityLevel: 'moderate',
      startAt: DateTime(2026, 1, 1),
    );
    await WeightLogService(db)
        .logWeight(weightKg: 74, profile: profile, at: DateTime(2026, 1, 20));
    expect(await db.getGoalMilestones(), isNotEmpty);
    final targetCountBefore = (await db.select(db.targets).get()).length;

    final reset = await service.resetActivePlan(at: DateTime(2026, 2, 1, 8));

    expect(reset.id, plan.id);
    expect(reset.startWeightKg, 74);
    expect(reset.startAt, DateTime(2026, 2, 1, 8));
    expect(reset.goalWeightKg, 70);
    expect(reset.weeklyRateKg, -0.5);
    expect(reset.calories, plan.calories);
    expect(await db.getGoalMilestones(), isEmpty);
    // History and targets stay intact.
    expect((await db.select(db.targets).get()).length, targetCountBefore);
    expect((await db.getWeightLogs()).length, 3);
    expect((await db.getProfile())!.weightKg, 74);
    expect((await db.getProfile())!.goalWeightKg, 70);
  });

  test('weight milestones follow the active plan start after reset', () async {
    final profile = await seedProfile(weightKg: 80, goalWeightKg: 70);
    await service.createPlan(
      name: '减脂',
      startWeightKg: 80,
      goalWeightKg: 70,
      weeklyRateKg: -0.5,
      activityLevel: 'moderate',
      startAt: DateTime(2026, 1, 1),
    );
    final weightService = WeightLogService(db);
    final first = await weightService.logWeight(
      weightKg: 74,
      profile: profile,
      at: DateTime(2026, 1, 20),
    );
    expect(first.map((row) => row.percent), [25, 50]);

    await service.resetActivePlan(at: DateTime(2026, 2, 1));
    // New start is 74, goal 70: 73 hits 25%, not the old 50%.
    final afterReset = await weightService.logWeight(
      weightKg: 73,
      profile: profile,
      at: DateTime(2026, 2, 2),
    );
    expect(afterReset.map((row) => row.percent), [25]);
  });

  test(
    'syncProfileGoals and syncTargets update the active plan snapshot',
    () async {
      await seedProfile();
      await service.createPlan(
        name: '减脂',
        startWeightKg: 75,
        goalWeightKg: 65,
        weeklyRateKg: -0.5,
        activityLevel: 'moderate',
        startAt: DateTime(2026, 1, 1),
      );
      await service.syncProfileGoals(
        goalWeightKg: 60,
        weeklyRateKg: -0.25,
        activityLevel: 'light',
      );
      await service.syncTargets(
        calories: 1650,
        proteinG: 100,
        fatG: 50,
        carbsG: 180,
        sodiumMg: 1800,
        deficitKcal: 420,
      );
      final plan = (await db.getActivePlan())!;
      expect(plan.goalWeightKg, 60);
      expect(plan.weeklyRateKg, -0.25);
      expect(plan.activityLevel, 'light');
      expect(plan.calories, 1650);
      expect(plan.proteinG, 100);
      expect(plan.dailyDeficit, 420);
    },
  );

  test('plan timestamps use the injected clock when omitted', () async {
    await seedProfile(weightKg: 80, goalWeightKg: 70);
    final fixed = DateTime(2026, 4, 1, 9);
    final clocked = WeightPlanService(db, clock: () => fixed);

    final plan = await clocked.createPlan(
      startWeightKg: 80,
      goalWeightKg: 70,
      weeklyRateKg: -0.5,
      activityLevel: 'moderate',
    );
    expect(plan.startAt, fixed);
    expect((await db.getWeightLogs()).single.loggedAt, fixed);

    final resetAt = fixed.add(const Duration(days: 3));
    final reset = await WeightPlanService(
      db,
      clock: () => resetAt,
    ).resetActivePlan();
    expect(reset.startAt, resetAt);
    expect((await db.getWeightLogs()).last.loggedAt, resetAt);
  });
}
