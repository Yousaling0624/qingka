import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';

void main() {
  late AppDatabase db;

  tearDown(() async {
    await db.close();
  });

  test('setting writes carry injected updatedAt timestamps', () async {
    var now = DateTime(2026, 1, 10, 8);
    db = AppDatabase.forTesting(NativeDatabase.memory(), clock: () => now);

    await db.setSetting('preferences.avoid', '香菜');
    var row = await (db.select(
      db.appSettings,
    )..where((setting) => setting.key.equals('preferences.avoid'))).getSingle();
    expect(row.updatedAt, now);

    now = DateTime(2026, 1, 10, 9);
    await db.setSettings({'preferences.avoid': '花生'});
    row = await (db.select(
      db.appSettings,
    )..where((setting) => setting.key.equals('preferences.avoid'))).getSingle();
    expect(row.value, '花生');
    expect(row.updatedAt, now);
  });

  test('v5 settings table upgrades with a nullable timestamp column', () async {
    final executor = NativeDatabase.memory(
      setup: (raw) {
        raw.execute(
          'CREATE TABLE app_settings ('
          'key TEXT NOT NULL PRIMARY KEY, value TEXT NOT NULL)',
        );
        raw.execute('PRAGMA user_version = 5');
      },
    );
    db = AppDatabase.forTesting(executor);

    expect(await db.select(db.appSettings).get(), isEmpty);
    await db.setSetting('preferences.avoid', '香菜');
    final row = await (db.select(
      db.appSettings,
    )..where((setting) => setting.key.equals('preferences.avoid'))).getSingle();

    expect(row.value, '香菜');
    expect(row.updatedAt, isNotNull);
  });

  test('write paths stamp timestamps from the injected clock', () async {
    var now = DateTime(2026, 3, 1, 8);
    db = AppDatabase.forTesting(NativeDatabase.memory(), clock: () => now);

    await db.saveProfile(
      ProfilesCompanion.insert(
        sex: 'male',
        birthYear: 1996,
        heightCm: 175,
        weightKg: 75,
        goalWeightKg: 65,
        activityLevel: 'moderate',
        weeklyRateKg: -0.5,
      ),
    );
    expect((await db.getProfile())!.updatedAt, now);

    await db.addMealEntries([
      MealEntriesCompanion.insert(
        id: 'entry-1',
        eatenAt: DateTime(2026, 3, 1, 8),
        mealType: 'breakfast',
        name: '燕麦',
        grams: 100,
        calories: 380,
        proteinG: 12,
        fatG: 6,
        carbsG: 65,
        sodiumMg: 5,
      ),
    ]);
    now = now.add(const Duration(hours: 1));
    await db.updateMealEntry(
      'entry-1',
      const MealEntriesCompanion(name: Value('燕麦粥')),
    );
    expect((await db.select(db.mealEntries).getSingle()).updatedAt, now);

    await db.insertWeightPlan(
      WeightPlansCompanion.insert(
        id: 'plan-1',
        name: '减脂计划 1',
        startWeightKg: 75,
        goalWeightKg: 65,
        weeklyRateKg: -0.5,
        activityLevel: 'moderate',
        calories: 1800,
        proteinG: 120,
        fatG: 60,
        carbsG: 195,
        sodiumMg: 2000,
        dailyDeficit: 500,
        startAt: now,
        isActive: const Value(true),
      ),
    );
    now = now.add(const Duration(hours: 1));
    await db.updateWeightPlan(
      'plan-1',
      const WeightPlansCompanion(dailyDeficit: Value(520)),
    );
    var plan = (await db.getWeightPlans()).single;
    expect(plan.updatedAt, now);
    expect(plan.dailyDeficit, 520);

    now = now.add(const Duration(hours: 1));
    final endedAt = DateTime(2026, 3, 2, 9);
    await db.deactivateActivePlans(endedAt);
    plan = (await db.getWeightPlans()).single;
    expect(plan.endedAt, endedAt);
    expect(plan.updatedAt, now);

    await db.startFasting(
      FastingSessionsCompanion.insert(
        id: 'fast-1',
        startAt: now.subtract(const Duration(hours: 16)),
      ),
    );
    now = now.add(const Duration(hours: 1));
    await db.endFasting('fast-1');
    expect((await db.select(db.fastingSessions).getSingle()).endAt, now);
  });

  test(
    'stabilizes bundled ids while preserving custom rows and history',
    () async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      final stableId = AppDatabase.seededFoodId('米饭');
      final eggStableId = AppDatabase.seededFoodId('鸡蛋');
      await db.batch((batch) {
        batch.insertAll(db.foods, [
          FoodsCompanion.insert(
            id: 'seeded-old',
            name: '米饭',
            category: '主食',
            caloriesPer100g: 100,
            proteinPer100g: 2,
            fatPer100g: 0.3,
            carbsPer100g: 25,
            sodiumPer100g: 2,
            source: const Value('curated'),
            updatedAt: Value(DateTime(2026, 1, 1)),
          ),
          FoodsCompanion.insert(
            id: 'seeded-newer',
            name: '米饭',
            category: '主食',
            caloriesPer100g: 120,
            proteinPer100g: 2.6,
            fatPer100g: 0.3,
            carbsPer100g: 25.9,
            sodiumPer100g: 2,
            source: const Value('curated'),
            updatedAt: Value(DateTime(2026, 1, 2)),
          ),
          FoodsCompanion.insert(
            id: 'custom-rice',
            name: '米饭',
            category: '主食',
            caloriesPer100g: 180,
            proteinPer100g: 4,
            fatPer100g: 2,
            carbsPer100g: 35,
            sodiumPer100g: 200,
            source: const Value('custom'),
            isCustom: const Value(true),
          ),
          FoodsCompanion.insert(
            id: 'egg-old-target',
            name: '鸡蛋',
            category: '肉蛋',
            caloriesPer100g: 140,
            proteinPer100g: 13,
            fatPer100g: 8,
            carbsPer100g: 2,
            sodiumPer100g: 130,
            source: const Value('curated'),
            updatedAt: Value(DateTime(2026, 1, 1)),
          ),
          FoodsCompanion.insert(
            id: 'egg-old-random',
            name: '鸡蛋',
            category: '肉蛋',
            caloriesPer100g: 160,
            proteinPer100g: 14,
            fatPer100g: 10,
            carbsPer100g: 3,
            sodiumPer100g: 140,
            source: const Value('curated'),
            updatedAt: Value(DateTime(2026, 1, 5)),
          ),
        ]);
        batch.insertAll(db.mealEntries, [
          _entry('e-old', 'seeded-old'),
          _entry('e-newer', 'seeded-newer'),
          _entry('e-custom', 'custom-rice'),
          _entry('e-egg', 'egg-old-random'),
        ]);
      });

      await db.stabilizeBundledFoodIds();

      final foods = await db.select(db.foods).get();
      expect(foods.where((food) => food.id == stableId), hasLength(1));
      expect(
        foods.firstWhere((food) => food.id == stableId).caloriesPer100g,
        120,
      );
      expect(foods.any((food) => food.id == 'custom-rice'), isTrue);
      expect(foods.any((food) => food.id == 'seeded-old'), isFalse);
      expect(foods.any((food) => food.id == 'seeded-newer'), isFalse);
      expect(foods.where((food) => food.name == '鸡蛋'), hasLength(1));
      expect(
        foods.firstWhere((food) => food.id == eggStableId).caloriesPer100g,
        160,
      );
      expect(foods.any((food) => food.id == 'egg-old-random'), isFalse);

      final entries = await db.select(db.mealEntries).get();
      expect(
        entries.firstWhere((entry) => entry.id == 'e-old').foodId,
        stableId,
      );
      expect(
        entries.firstWhere((entry) => entry.id == 'e-newer').foodId,
        stableId,
      );
      expect(
        entries.firstWhere((entry) => entry.id == 'e-custom').foodId,
        'custom-rice',
      );
      expect(
        entries.firstWhere((entry) => entry.id == 'e-egg').foodId,
        eggStableId,
      );
    },
  );
}

MealEntriesCompanion _entry(String id, String foodId) {
  return MealEntriesCompanion.insert(
    id: id,
    eatenAt: DateTime(2026, 1, 15, 12),
    mealType: 'lunch',
    foodId: Value(foodId),
    name: '米饭',
    grams: 150,
    calories: 174,
    proteinG: 3.9,
    fatG: 0.45,
    carbsG: 38.85,
    sodiumMg: 3,
  );
}
