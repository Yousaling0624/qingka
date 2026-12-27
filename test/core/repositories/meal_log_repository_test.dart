import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/food_units.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/repositories/meal_log_repository.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/food_library_service.dart';

import '../../support/fixtures.dart';

void main() {
  late AppDatabase db;
  late DateTime now;
  late MealLogRepository repository;

  setUp(() {
    now = DateTime(2026, 1, 15, 12, 30);
    db = AppDatabase.forTesting(NativeDatabase.memory(), clock: () => now);
    repository = MealLogRepository(db, () => now);
  });

  tearDown(() => db.close());

  test('eatenAtFor uses injected clock and fixed meal hours', () {
    expect(repository.eatenAtFor(DateTime(2026, 1, 15), 'lunch'), now);
    expect(
      repository.eatenAtFor(DateTime(2026, 1, 14), 'breakfast'),
      DateTime(2026, 1, 14, 8),
    );
    expect(
      repository.eatenAtFor(DateTime(2026, 1, 14), 'dinner'),
      DateTime(2026, 1, 14, 18),
    );
    expect(
      repository.eatenAtFor(DateTime(2026, 1, 14), 'snack'),
      DateTime(2026, 1, 14, 15),
    );
  });

  test('logFoodPortion computes nutrition and stamps injected time', () async {
    final food = makeFood(
      id: 'rice',
      name: '米饭',
      caloriesPer100g: 116,
      proteinPer100g: 2.6,
      fatPer100g: 0.3,
      carbsPer100g: 25.9,
      sodiumPer100g: 2,
    );
    final id = await repository.logFoodPortion(
      food: food,
      eatenAt: repository.eatenAtFor(DateTime(2026, 1, 15), 'lunch'),
      mealType: 'lunch',
      grams: 150,
      unit: const FoodUnit(label: '碗', grams: 150),
      unitAmount: 1,
    );

    final entry = (await db.getEntriesBetween(
      DateTime(2026, 1, 15),
      DateTime(2026, 1, 16),
    )).single;
    expect(entry.id, id);
    expect(entry.eatenAt, now);
    expect(entry.foodId, 'rice');
    expect(entry.grams, 150);
    expect(entry.unitLabel, '碗');
    expect(entry.unitGrams, 150);
    expect(entry.unitAmount, 1);
    expect(entry.calories, closeTo(174, 0.001));
    expect(entry.proteinG, closeTo(3.9, 0.001));
    expect(entry.fatG, closeTo(0.45, 0.001));
    expect(entry.carbsG, closeTo(38.85, 0.001));
    expect(entry.sodiumMg, closeTo(3, 0.001));
    expect(entry.createdAt, now);
    expect(entry.updatedAt, now);
  });

  test('repeat and copy preserve snapshots and use injected clock', () async {
    final source = makeMealEntry(
      id: 'source',
      name: '自制沙拉',
      mealType: 'dinner',
      grams: 220,
      unitLabel: '份',
      unitGrams: 110,
      unitAmount: 2,
      calories: 320,
      proteinG: 18,
      fatG: 12,
      carbsG: 35,
      sodiumMg: 410,
      photoPath: '/tmp/salad.jpg',
      aiConfidence: 0.8,
      eatenAt: DateTime(2026, 1, 14, 19, 20),
    );

    final repeatedId = await repository.repeatEntryToday(source);
    final copiedIds = await repository.copyEntriesToDay([
      source,
    ], DateTime(2026, 1, 16));

    final entries = await db.select(db.mealEntries).get();
    final repeated = entries.firstWhere((entry) => entry.id == repeatedId);
    final copied = entries.singleWhere((entry) => entry.id == copiedIds.single);

    expect(repeated.id, isNot('source'));
    expect(repeated.eatenAt, now);
    expect(repeated.mealType, 'dinner');
    expect(repeated.grams, 220);
    expect(repeated.unitLabel, '份');
    expect(repeated.unitGrams, 110);
    expect(repeated.unitAmount, 2);
    expect(repeated.calories, 320);
    expect(repeated.photoPath, '/tmp/salad.jpg');
    expect(repeated.aiConfidence, 0.8);
    expect(repeated.createdAt, now);
    expect(repeated.updatedAt, now);

    expect(copied.eatenAt, DateTime(2026, 1, 16, 19, 20));
    expect(copied.mealType, 'dinner');
    expect(copied.name, '自制沙拉');
    expect(copied.createdAt, now);
  });

  test(
    'updateEntry uses injected time and delete restore keeps the row',
    () async {
      final original = makeMealEntry(
        id: 'entry-1',
        eatenAt: DateTime(2026, 1, 14, 12),
        createdAt: DateTime(2026, 1, 14, 12),
        updatedAt: DateTime(2026, 1, 14, 12),
      );
      await db.addMealEntry(original.toCompanion(false));

      final editedAt = DateTime(2026, 1, 15, 9, 45);
      now = editedAt;
      await repository.updateEntry(
        entryId: 'entry-1',
        grams: 200,
        unitLabel: '碗',
        unitGrams: 100,
        unitAmount: 2,
        calories: 232,
        proteinG: 5.2,
        fatG: 0.6,
        carbsG: 51.8,
        sodiumMg: 4,
      );

      final edited = await db.getEntriesBetween(
        DateTime(2026, 1, 14),
        DateTime(2026, 1, 16),
      );
      expect(edited, hasLength(1));
      final row = edited.single;
      expect(row.grams, 200);
      expect(row.unitLabel, '碗');
      expect(row.unitGrams, 100);
      expect(row.unitAmount, 2);
      expect(row.calories, 232);
      expect(row.createdAt, DateTime(2026, 1, 14, 12));
      expect(row.updatedAt, editedAt);

      await repository.deleteEntry('entry-1');
      expect(await db.select(db.mealEntries).get(), isEmpty);

      await repository.restoreEntry(row);
      final restored = (await db.select(db.mealEntries).get()).single;
      expect(restored.id, 'entry-1');
      expect(restored.grams, 200);
      expect(restored.updatedAt, editedAt);
    },
  );

  test('described and photo batches link foods and snapshot fields', () async {
    await db.addCustomFood(makeFood(id: 'rice', name: '米饭').toCompanion(false));
    final library = FoodLibraryService(db, AiService());

    await repository.recordDescribedItems(
      items: const [
        AiFoodItem(
          name: '米饭',
          grams: 300,
          quantity: 2,
          unit: '碗',
          calories: 348,
          proteinG: 7.8,
          fatG: 0.9,
          carbsG: 77.7,
          sodiumMg: 6,
          confidence: 0.8,
          category: '主食',
        ),
        AiFoodItem(
          name: '番茄炒蛋',
          grams: 200,
          calories: 270,
          proteinG: 12.4,
          fatG: 19.6,
          carbsG: 11.2,
          sodiumMg: 680,
          confidence: 0.7,
        ),
      ],
      eatenAt: DateTime(2026, 1, 15, 18),
      mealType: 'dinner',
      mock: false,
      library: library,
    );
    await repository.recordPhotoItems(
      items: const [
        AiFoodItem(
          name: '未收录菜品',
          grams: 120,
          calories: 210,
          proteinG: 12,
          fatG: 13,
          carbsG: 9,
          sodiumMg: 420,
          confidence: 0.6,
        ),
      ],
      eatenAt: DateTime(2026, 1, 15, 19),
      mealType: 'dinner',
      mock: true,
      library: library,
      fallbackPhotoPath: '/tmp/full.jpg',
    );

    final entries = await db.getEntriesBetween(
      DateTime(2026, 1, 15),
      DateTime(2026, 1, 16),
    );
    expect(entries, hasLength(3));

    final rice = entries.firstWhere((entry) => entry.name == '米饭');
    expect(rice.foodId, 'rice');
    expect(rice.unitLabel, '碗');
    expect(rice.unitGrams, 150);
    expect(rice.unitAmount, 2);
    expect(rice.aiConfidence, 0.8);
    expect(rice.createdAt, now);

    final egg = entries.firstWhere((entry) => entry.name == '番茄炒蛋');
    expect(egg.foodId, isNotNull);
    expect(egg.foodId, isNot('rice'));
    expect(egg.unitLabel, '');
    expect(egg.unitGrams, isNull);
    expect(egg.unitAmount, isNull);
    final savedEgg = await db.getFoodById(egg.foodId!);
    expect(savedEgg?.source, 'ai');

    final mock = entries.firstWhere((entry) => entry.name == '未收录菜品');
    expect(mock.foodId, isNull);
    expect(mock.photoPath, '/tmp/full.jpg');
    expect(mock.aiConfidence, 0.6);
  });
}
